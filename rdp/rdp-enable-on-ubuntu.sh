#!/usr/bin/env bash
# enable-rdp.sh — idempotent setup of remote desktop (xrdp + a lightweight desktop) on Ubuntu.
#
# Safe to run repeatedly: every step checks the current state and only changes what
# differs from the desired one. Written for Ubuntu 24.04 / 26.04. GNOME 50 (26.04) has
# no Xorg session, so xrdp gets XFCE or MATE instead.
#
# Settings precedence: CLI flags > RDP_* environment variables > built-in defaults.

set -Eeuo pipefail

SCRIPT_NAME=${0##*/}
ORIG_ARGS=("$@")

# ---------- settings (defaults can come from environment variables) ----------
PORT=${RDP_PORT:-3389}
LISTEN=${RDP_LISTEN:-all}               # all | localhost | an IPv4 address of this host
DESKTOP=${RDP_DESKTOP:-xfce}            # xfce | mate
FIREWALL=${RDP_FIREWALL:-auto}          # auto | none
CONSOLE_BOOT=${RDP_CONSOLE_BOOT:-yes}   # yes = boot to console (multi-user.target)
DRY_RUN=${RDP_DRY_RUN:-no}
IFS=', ' read -r -a USERS <<<"${RDP_USERS:-}"
IFS=', ' read -r -a ALLOW_FROM <<<"${RDP_ALLOW_FROM:-}"

XRDP_INI=/etc/xrdp/xrdp.ini
APT_OPTS=(-q -o DPkg::Lock::Timeout=300)
CHANGES=0
RESTART_XRDP=no
APT_UPDATED=no
STAMP=""
TMP_DIR=""
LISTEN_SPEC=""
SESSION_CMD=""
DESKTOP_PKGS=()

# ---------- output helpers ----------
if [[ -t 1 ]]; then
  C_G=$'\e[1;32m' C_Y=$'\e[1;33m' C_R=$'\e[1;31m' C_0=$'\e[0m'
else
  C_G="" C_Y="" C_R="" C_0=""
fi
log()     { printf '%s==>%s %s\n' "$C_G" "$C_0" "$*"; }
info()    { printf '    %s\n' "$*"; }
warn()    { printf '%s[!]%s %s\n' "$C_Y" "$C_0" "$*" >&2; }
die()     { printf '%s[x]%s %s\n' "$C_R" "$C_0" "$*" >&2; exit 1; }
changed() { CHANGES=$((CHANGES + 1)); }

# Report only from the main shell (with set -E the trap also fires inside $(...)).
trap 'if ((BASH_SUBSHELL == 0)); then die "Unexpected error (line $LINENO): $BASH_COMMAND"; fi' ERR

# Run a command, or in dry-run mode just print it.
run() {
  if [[ $DRY_RUN == yes ]]; then
    info "[dry-run] $*"
  else
    "$@"
  fi
}

usage() {
  cat <<EOF
Usage: sudo ./$SCRIPT_NAME [options]

Installs and configures xrdp with a lightweight desktop so you can connect over RDP.
The system keeps booting to the console. Safe to run repeatedly.

Options (in parentheses: environment variable, current default):
  -u, --user NAME        who may log in over RDP; repeat or comma-separate
                         (RDP_USERS, default: the user who invoked sudo)
  -p, --port PORT        RDP port (RDP_PORT, ${PORT})
  -l, --listen ADDR      all | localhost | an IPv4 address of this host
                         (RDP_LISTEN, ${LISTEN}; localhost = reachable only via SSH tunnel)
  -d, --desktop NAME     xfce | mate (RDP_DESKTOP, ${DESKTOP})
  -a, --allow-from CIDR  network to allow in ufw; repeat or comma-separate
                         (RDP_ALLOW_FROM, default: subnet of the default-route interface)
  -f, --firewall MODE    auto = add a rule if ufw is active; none = leave firewall alone
                         (RDP_FIREWALL, ${FIREWALL})
      --keep-boot-target don't touch the systemd default target
                         (RDP_CONSOLE_BOOT=no; default sets multi-user.target)
  -n, --dry-run          show what would change, change nothing (RDP_DRY_RUN=yes)
  -h, --help             this help

Examples:
  sudo ./$SCRIPT_NAME
  sudo ./$SCRIPT_NAME -u john,anna -p 3390
  sudo ./$SCRIPT_NAME --listen localhost
  sudo ./$SCRIPT_NAME --allow-from 10.0.0.0/24 --allow-from 100.64.0.0/10
  sudo RDP_DESKTOP=mate ./$SCRIPT_NAME --dry-run
EOF
}

need_value() {
  if [[ $# -lt 2 || -z $2 ]]; then
    die "Option $1 requires a value"
  fi
}

parse_args() {
  local users=() allow=() tmp=()
  while (($#)); do
    case $1 in
      --*=*) set -- "${1%%=*}" "${1#*=}" "${@:2}"; continue ;;
      -u|--user)
        need_value "$@"; IFS=', ' read -r -a tmp <<<"$2"; users+=("${tmp[@]}"); shift 2 ;;
      -a|--allow-from)
        need_value "$@"; IFS=', ' read -r -a tmp <<<"$2"; allow+=("${tmp[@]}"); shift 2 ;;
      -p|--port)         need_value "$@"; PORT=$2; shift 2 ;;
      -l|--listen)       need_value "$@"; LISTEN=$2; shift 2 ;;
      -d|--desktop)      need_value "$@"; DESKTOP=$2; shift 2 ;;
      -f|--firewall)     need_value "$@"; FIREWALL=$2; shift 2 ;;
      --keep-boot-target) CONSOLE_BOOT=no; shift ;;
      -n|--dry-run)      DRY_RUN=yes; shift ;;
      -h|--help)         usage; exit 0 ;;
      *)                 die "Unknown option: $1 (see --help)" ;;
    esac
  done
  if ((${#users[@]})); then USERS=("${users[@]}"); fi
  if ((${#allow[@]})); then ALLOW_FROM=("${allow[@]}"); fi
}

ensure_root() {
  if ((EUID == 0)); then
    return 0
  fi
  [[ -f $0 ]] || die "Run it with sudo."
  exec sudo --preserve-env=RDP_PORT,RDP_LISTEN,RDP_DESKTOP,RDP_FIREWALL,RDP_CONSOLE_BOOT,RDP_DRY_RUN,RDP_USERS,RDP_ALLOW_FROM \
    -- bash "$0" "${ORIG_ARGS[@]}"
}

check_os() {
  command -v apt-get >/dev/null 2>&1 || die "apt-get not found. This script targets Ubuntu."
  command -v systemctl >/dev/null 2>&1 || die "systemd not found."
  local id="" pretty=""
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    id=$(. /etc/os-release && printf '%s' "${ID:-}")
    # shellcheck disable=SC1091
    pretty=$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-}")
  fi
  log "System: ${pretty:-unknown}"
  if [[ $id != ubuntu ]]; then
    warn "Not Ubuntu. Carrying on, no guarantees."
  fi
}

local_ipv4s() {
  ip -4 -o addr show scope global 2>/dev/null |
    awk '$2 !~ /^(docker|br-|veth|virbr)/ { split($4, a, "/"); print a[1] }'
}

validate() {
  if ! [[ $PORT =~ ^[0-9]+$ ]] || ((PORT < 1 || PORT > 65535)); then
    die "Invalid port: $PORT"
  fi

  case $LISTEN in
    all) LISTEN_SPEC=$PORT ;;
    localhost|127.0.0.1) LISTEN=localhost; LISTEN_SPEC="tcp://127.0.0.1:$PORT" ;;
    *)
      [[ $LISTEN =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] ||
        die "--listen accepts: all, localhost or an IPv4 address (got: $LISTEN)"
      LISTEN_SPEC="tcp://$LISTEN:$PORT"
      if ! grep -qxF -- "$LISTEN" <<<"$(ip -4 -o addr show | awk '{ split($4, a, "/"); print a[1] }')"; then
        warn "Address $LISTEN is not on any interface right now. xrdp will only start once it appears."
      fi
      ;;
  esac

  case $DESKTOP in
    xfce) DESKTOP_PKGS=(xfce4 xfce4-terminal dbus-x11); SESSION_CMD=xfce4-session ;;
    mate) DESKTOP_PKGS=(mate-desktop-environment-core mate-terminal dbus-x11); SESSION_CMD=mate-session ;;
    *)    die "--desktop accepts: xfce or mate (got: $DESKTOP)" ;;
  esac

  case $FIREWALL in auto|none) ;; *) die "--firewall accepts: auto or none (got: $FIREWALL)" ;; esac
  case $CONSOLE_BOOT in yes|no) ;; *) die "RDP_CONSOLE_BOOT: yes or no (got: $CONSOLE_BOOT)" ;; esac
  case $DRY_RUN in yes|no) ;; *) die "RDP_DRY_RUN: yes or no (got: $DRY_RUN)" ;; esac

  if ((${#USERS[@]} == 0)); then
    [[ -n ${SUDO_USER:-} && $SUDO_USER != root ]] || die "Specify a user: --user NAME"
    USERS=("$SUDO_USER")
  fi
  local u c
  for u in "${USERS[@]}"; do
    id -u -- "$u" >/dev/null 2>&1 || die "No such user: $u"
  done
  for c in "${ALLOW_FROM[@]}"; do
    [[ $c =~ ^[0-9a-fA-F:.]+(/[0-9]{1,3})?$ ]] || die "Invalid network in --allow-from: $c"
  done

  # Port already taken by something other than xrdp (e.g. gnome-remote-desktop)?
  local listeners
  listeners=$(ss -Hltnp "sport = :$PORT" 2>/dev/null || true)
  if [[ -n $listeners && $listeners != *'"xrdp"'* ]]; then
    die "Port $PORT is taken by another process:"$'\n'"$listeners"$'\n'"Pick another one: --port"
  fi
}

# ---------- steps ----------

pkg_installed() {
  local s
  s=$(dpkg-query -W -f='${Status}' "$1" 2>/dev/null) || return 1
  [[ $s == "install ok installed" ]]
}

# apt_install full|minimal pkg...   (minimal = no Recommends, i.e. no display manager)
apt_install() {
  local mode=$1 p
  shift
  local missing=()
  for p in "$@"; do
    pkg_installed "$p" || missing+=("$p")
  done
  if ((${#missing[@]} == 0)); then
    info "OK, installed: $*"
    return 0
  fi
  info "installing: ${missing[*]}"
  if [[ $APT_UPDATED == no ]]; then
    run apt-get "${APT_OPTS[@]}" update
    APT_UPDATED=yes
  fi
  local opts=("${APT_OPTS[@]}" -y)
  if [[ $mode == minimal ]]; then
    opts+=(--no-install-recommends)
  fi
  run env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l apt-get "${opts[@]}" install "${missing[@]}"
  changed
}

ensure_packages() {
  log "Packages (xrdp + $DESKTOP)"
  apt_install full xrdp xorgxrdp
  apt_install minimal "${DESKTOP_PKGS[@]}"
}

ensure_ssl_cert() {
  log "xrdp access to the TLS key (ssl-cert group)"
  if ! id xrdp >/dev/null 2>&1; then
    info "xrdp user does not exist yet (created on install), skipping"
    return 0
  fi
  if ! getent group ssl-cert >/dev/null; then
    warn "No ssl-cert group, skipping"
    return 0
  fi
  if [[ " $(id -nG xrdp) " == *" ssl-cert "* ]]; then
    info "OK, xrdp is in the ssl-cert group"
  else
    run usermod -aG ssl-cert xrdp
    RESTART_XRDP=yes
    changed
  fi
}

configure_listen() {
  log "xrdp listener: port=$LISTEN_SPEC"
  if [[ ! -f $XRDP_INI ]]; then
    if [[ $DRY_RUN == yes ]]; then
      info "[dry-run] will set port=$LISTEN_SPEC in $XRDP_INI after install"
      return 0
    fi
    die "$XRDP_INI not found. Did xrdp install correctly?"
  fi

  local new_ini=$TMP_DIR/xrdp.ini
  # Touch only the first port= in [Globals] (other sections have their own port=).
  awk -v want="port=$LISTEN_SPEC" '
    function flush() { if (sect == "[Globals]" && !done) { print want; done = 1 } }
    /^[[:space:]]*\[/ { flush(); sect = $1 }
    sect == "[Globals]" && /^[[:space:]]*port[[:space:]]*=/ {
      if (!done) { print want; done = 1 }
      next
    }
    { print }
    END { flush() }
  ' "$XRDP_INI" >"$new_ini"

  if cmp -s "$XRDP_INI" "$new_ini"; then
    info "OK, unchanged"
  elif [[ $DRY_RUN == yes ]]; then
    info "[dry-run] change in $XRDP_INI:"
    diff -u "$XRDP_INI" "$new_ini" | sed 's/^/      /' || true
    changed
  else
    cp -a -- "$XRDP_INI" "$XRDP_INI.bak.$STAMP"
    cat "$new_ini" >"$XRDP_INI"
    info "written (backup: $XRDP_INI.bak.$STAMP)"
    RESTART_XRDP=yes
    changed
  fi
}

ensure_xsession() {
  log "Session $SESSION_CMD for: ${USERS[*]}"
  local u home group file
  for u in "${USERS[@]}"; do
    home=$(getent passwd "$u" | cut -d: -f6)
    group=$(id -gn -- "$u")
    file=$home/.xsession
    if [[ ! -d $home ]]; then
      warn "$u: home directory missing ($home), skipping"
      continue
    fi
    if [[ -f $file && $(<"$file") == "$SESSION_CMD" ]]; then
      info "OK, $file"
      continue
    fi
    if [[ -e $file || -L $file ]]; then
      run cp -a -- "$file" "$file.bak.$STAMP"
    fi
    if [[ $DRY_RUN == yes ]]; then
      info "[dry-run] will write '$SESSION_CMD' to $file"
    else
      rm -f -- "$file"
      printf '%s\n' "$SESSION_CMD" >"$file"
      chown -- "$u:$group" "$file"
      chmod 0644 "$file"
      info "written: $file"
    fi
    changed
  done
}

ensure_service() {
  log "xrdp service"
  if ! systemctl cat xrdp.service >/dev/null 2>&1; then
    if [[ $DRY_RUN == yes ]]; then
      info "[dry-run] systemctl enable --now xrdp"
      return 0
    fi
    die "xrdp.service not found."
  fi
  if systemctl is-enabled --quiet xrdp; then
    info "OK, enabled at boot"
  else
    run systemctl enable xrdp
    changed
  fi
  if [[ $RESTART_XRDP == yes ]]; then
    info "restarting, configuration changed"
    run systemctl restart xrdp
  elif systemctl is-active --quiet xrdp; then
    info "OK, running"
  else
    run systemctl start xrdp
    changed
  fi
}

verify_listening() {
  if [[ $DRY_RUN == yes ]]; then
    return 0
  fi
  local out _
  for _ in {1..20}; do
    out=$(ss -Hltn "sport = :$PORT" 2>/dev/null || true)
    if [[ -n $out ]]; then
      info "listening on: $(awk '{ print $4 }' <<<"$out" | paste -sd' ')"
      return 0
    fi
    sleep 0.5
  done
  die "xrdp is not listening on port $PORT. See: journalctl -u xrdp -u xrdp-sesman -n 50"
}

ensure_boot_target() {
  log "Boot target"
  local cur
  cur=$(systemctl get-default)
  if [[ $CONSOLE_BOOT == no ]]; then
    info "leaving as is: $cur"
  elif [[ $cur == multi-user.target ]]; then
    info "OK, multi-user.target (boots to console)"
  else
    info "was: $cur"
    run systemctl set-default multi-user.target
    changed
  fi
}

# Subnet of the interface carrying the default route, e.g. 192.168.1.0/24.
detect_lan_cidr() {
  local dev
  dev=$(ip -4 route show default 2>/dev/null |
    awk '!found { for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); found = 1 } }')
  [[ -n $dev ]] || return 1
  ip -4 route show dev "$dev" proto kernel scope link 2>/dev/null | awk 'NR == 1 { print $1 }'
}

ensure_firewall() {
  log "Firewall"
  if [[ $FIREWALL == none ]]; then
    info "skipping (--firewall none)"
    return 0
  fi
  if [[ $LISTEN == localhost ]]; then
    info "xrdp listens on localhost only, no rule needed"
    return 0
  fi
  if ! command -v ufw >/dev/null 2>&1 || [[ $(ufw status 2>/dev/null) != "Status: active"* ]]; then
    info "ufw inactive, leaving it alone"
    return 0
  fi

  local sources=("${ALLOW_FROM[@]}") cidr status
  if ((${#sources[@]} == 0)); then
    cidr=$(detect_lan_cidr) || true
    if [[ -z $cidr ]]; then
      warn "Could not detect the LAN subnet. Pass --allow-from CIDR."
      return 0
    fi
    info "detected LAN subnet: $cidr"
    sources=("$cidr")
  fi

  status=$(ufw status)
  for cidr in "${sources[@]}"; do
    if grep -Eq "^${PORT}/tcp[[:space:]]+ALLOW([[:space:]]+IN)?[[:space:]]+${cidr//./\\.}([[:space:]]|$)" <<<"$status"; then
      info "OK, rule $cidr -> $PORT/tcp already present"
    else
      run ufw allow from "$cidr" to any port "$PORT" proto tcp comment xrdp
      changed
    fi
  done
}

summary() {
  echo
  if [[ $DRY_RUN == yes ]]; then
    log "Dry-run: changes pending: $CHANGES"
    return 0
  fi
  if ((CHANGES == 0)); then
    log "Nothing to change, everything was already in place."
  else
    log "Done, changes made: $CHANGES."
  fi

  local user=${USERS[0]} a addrs=()
  if [[ $LISTEN == localhost ]]; then
    info "xrdp listens locally only. From another machine:"
    info "  ssh -N -L 13389:localhost:$PORT $user@$(hostname)"
    info "  remmina -c rdp://$user@localhost:13389"
    return 0
  fi
  if [[ $LISTEN == all ]]; then
    mapfile -t addrs < <(local_ipv4s)
  else
    addrs=("$LISTEN")
  fi
  info "Connect with Remmina (RDP); pick the Xorg session on the xrdp login screen:"
  for a in "${addrs[@]}"; do
    info "  remmina -c rdp://$user@$a:$PORT"
  done
}

main() {
  parse_args "$@"
  ensure_root
  STAMP=$(date +%Y%m%d-%H%M%S)
  TMP_DIR=$(mktemp -d)
  trap 'rm -rf -- "$TMP_DIR"' EXIT

  check_os
  validate
  if [[ $DRY_RUN == yes ]]; then
    warn "Dry-run mode: nothing will be changed."
  fi

  ensure_packages
  ensure_ssl_cert
  configure_listen
  ensure_xsession
  ensure_service
  verify_listening
  ensure_boot_target
  ensure_firewall
  summary
}

main "$@"