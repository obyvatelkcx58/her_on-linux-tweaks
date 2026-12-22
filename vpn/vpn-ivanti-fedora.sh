#!/usr/bin/env bash
# Ivanti Secure Access / Pulse Secure 22.8 (VPN "site vpn") on a Fedora 43+ host.
#
# The 22.8 client only supports Fedora 42, so it runs in a ROOTFUL Fedora 42 distrobox with systemd.
# The container uses the host network, so the tunnel (tun0), routes and DNS end up on the host.
# Toolbox won't do: it runs without real root and can't bring the tunnel up on the host.
#
# Usage (as a regular user, NOT via sudo; the script calls sudo itself), from this folder:
#   bash vpn-ivanti-fedora.sh pulsesecure_22.8.R4_amd64_fedora42.zip    # .zip from this dir or the .rpm inside it
# Then:
#   "Ivanti VPN (site)" in the Apps menu, or: pulsevpn &   -> Connect -> login, password, token
#
# Safe to run repeatedly: steps that are already done are skipped.
#
# Uninstall:
#   distrobox rm --root --force pulse42
#   sudo rm /etc/dbus-1/system.d/net.psecure.pulse.conf
#   rm ~/.local/bin/pulsevpn ~/.local/share/applications/ivanti-vpn.desktop ~/.local/share/icons/ivanti-vpn.png
set -euo pipefail

NAME="${PULSE_CONTAINER:-pulse42}"
IMAGE="registry.fedoraproject.org/fedora:42"
HOSTBUS="unix:path=/run/host/run/dbus/system_bus_socket"   # host system DBus as seen from the container
POLICY=/etc/dbus-1/system.d/net.psecure.pulse.conf
CEF_LIB=/opt/pulsesecure/lib/cefRuntime/Release/libcef.so
VPN_NAME="site vpn"
VPN_URL="XXXXXX"

log()   { printf '\n==> %s\n' "$*"; }
die()   { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
in_ct() { sudo podman exec "$NAME" "$@"; }        # run a command in the container as root
bus_owner_pid() { busctl --system status net.psecure.pulse 2>/dev/null | sed -n 's/^PID=//p' || true; }   # empty when nobody owns it

[ "$(id -u)" -ne 0 ] || die "run as a regular user, not via sudo"
RPM="${1:-}"

log "1/8 Host: distrobox + podman + unzip"
rpm -q distrobox podman unzip >/dev/null 2>&1 || sudo dnf install -y distrobox podman unzip

log "2/8 Container $NAME ($IMAGE, rootful, systemd as init)"
if ! sudo podman container exists "$NAME"; then
    distrobox create --root --init --yes --name "$NAME" --image "$IMAGE" \
        --additional-packages "systemd"
fi
distrobox enter --root "$NAME" -- true      # first start = initialization, takes a few minutes

log "3/8 Dependencies in the container"
# webkit2gtk4.0   - pulseUI GUI
# acl             - the RPM install script calls setfacl
# perl-Digest-SHA - provides 'shasum'; without it setup_cef.sh can't verify CEF -> blank login screen
# dmidecode       - without it the daemon hung on Connect -> no login/token window
in_ct dnf install -y -q webkit2gtk4.0 acl perl-Digest-SHA dmidecode

log "4/8 Pulse client (RPM)"
if in_ct rpm -q pulsesecure >/dev/null 2>&1; then
    echo "pulsesecure already installed"
else
    [ -n "$RPM" ] || die "pass the path to pulsesecure_22.8.R4_amd64_fedora42.zip (or the ps-pulse-linux-*.rpm inside it) as an argument"
    [ -f "$RPM" ] || die "file not found: $RPM"
    RPM="$(realpath "$RPM")"
    if [[ "$RPM" == *.zip ]]; then
        tmp="$(mktemp -d /tmp/pulse-rpm.XXXXXX)"; trap 'rm -rf "$tmp"' EXIT   # host /tmp is mounted in the container
        unzip -q -o "$RPM" -d "$tmp"
        rpms=("$tmp"/*.rpm); [ -f "${rpms[0]}" ] || die "no .rpm inside $RPM"
        RPM="${rpms[0]}"
    fi
    case "$RPM" in
        "$HOME"/*|/tmp/*) ;;
        *) die "the RPM must be under \$HOME or /tmp (the only paths the container can see)" ;;
    esac
    in_ct dnf install -y "$RPM"             # postinstall enables and starts pulsesecure.service by itself
fi

log "5/8 Embedded CEF browser (login page and token)"
if in_ct test -f "$CEF_LIB"; then
    echo "CEF already installed"
else
    in_ct /opt/pulsesecure/bin/setup_cef.sh install
    in_ct test -f "$CEF_LIB" || die "CEF installation failed (log: /var/log/pulsesecure/logging/cefinstaller.log in the container)"
fi

log "6/8 Pulse daemon on the HOST system DBus (so it sets the VPN DNS in the host's systemd-resolved)"
# Pulse sets DNS via systemd-resolved over DBus. resolved doesn't run in the container and /etc/resolv.conf
# is read-only, so it ended with error 1205 "Failed to setup virtual adapter".
in_ct cat /usr/share/dbus-1/system.d/net.psecure.pulse.conf | sudo tee "$POLICY" >/dev/null
sudo busctl call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus ReloadConfig
in_ct bash -c "mkdir -p /etc/systemd/system/pulsesecure.service.d \
  && printf '[Service]\nEnvironment=DBUS_SYSTEM_BUS_ADDRESS=%s\n' '$HOSTBUS' \
     > /etc/systemd/system/pulsesecure.service.d/hostbus.conf \
  && systemctl daemon-reload"

CID="$(sudo podman inspect -f '{{.Id}}' "$NAME")"
pid="$(bus_owner_pid)"
if [ -n "$pid" ] && grep -q "$CID" "/proc/$pid/cgroup" 2>/dev/null; then
    echo "daemon from $NAME is already running on the host DBus, no restart needed"
elif [ -n "$pid" ]; then
    die "net.psecure.pulse on the host DBus is held by another process (PID $pid), probably another Pulse container. Stop it first."
else
    # 'systemctl stop' can hang on stuck processes, so hard-kill first
    in_ct pkill -9 -x pulsesecure || true
    sleep 2
    in_ct systemctl restart pulsesecure
    for _ in $(seq 30); do pid="$(bus_owner_pid)"; [ -n "$pid" ] && break; sleep 1; done
    [ -n "$pid" ] || die "daemon did not appear on the host DBus; check: sudo podman exec $NAME journalctl -u pulsesecure"
fi

log "7/8 Launcher: ~/.local/bin/pulsevpn"
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/pulsevpn" <<EOF
#!/bin/sh
# Ivanti/Pulse Secure UI from the rootful distrobox "$NAME" (Fedora 42).
# - Daemon and UI use the HOST system DBus so Pulse can set the VPN DNS in the host's systemd-resolved.
# - XAUTHORITY must be passed explicitly: distrobox enter --root drops it -> "Invalid MIT-MAGIC-COOKIE-1 key".
#   Path goes via /run/host because the Xwayland auth file gets a new name on every login.
XA="\${XAUTHORITY:-\$(ls -t /run/user/"\$(id -u)"/.mutter-Xwaylandauth.* 2>/dev/null | head -n1)}"
exec distrobox enter --root $NAME -- env \\
    XAUTHORITY="/run/host\$XA" \\
    DBUS_SYSTEM_BUS_ADDRESS=$HOSTBUS \\
    GDK_BACKEND=x11 \\
    /opt/pulsesecure/bin/pulseUI "\$@"
EOF
chmod +x "$HOME/.local/bin/pulsevpn"

log "8/8 App menu entry \"Ivanti VPN (site)\""
# Without a terminal sudo can't ask for a password, so the menu entry only works with sudo NOPASSWD.
mkdir -p "$HOME/.local/share/icons" "$HOME/.local/share/applications"
in_ct cat /opt/pulsesecure/resource/IvantiClient.png > "$HOME/.local/share/icons/ivanti-vpn.png"
cat > "$HOME/.local/share/applications/ivanti-vpn.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Ivanti VPN
Comment=Ivanti/Pulse Secure from the $NAME distrobox
Exec=$HOME/.local/bin/pulsevpn
Icon=$HOME/.local/share/icons/ivanti-vpn.png
Terminal=false
Categories=Network;
StartupWMClass=pulseUI
EOF
update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true

cat <<EOF

Done.
  Start:        "Ivanti VPN (site)" in the Apps menu, or: pulsevpn &
  First time:   in the window "+" -> Name: $VPN_NAME, URL: $VPN_URL -> Add -> Connect
  If it hangs:  sudo podman exec $NAME pkill -9 -x pulsesecure; pulsevpn &
  Logs:         sudo podman exec $NAME tail -f /var/log/pulsesecure/logging/PulseClient.log
EOF
