#!/usr/bin/env bash
# DRAFT, not run yet. Ivanti Secure Access 22.8R6 (VPN "site vpn") on a Fedora 43+ host via a ROOTFUL
# Ubuntu 22.04 distrobox. Same approach as vpn-ivanti-fedora.sh (22.8R4), meant to test whether the newer
# client fixes the Connecting/Connected flapping ("fatal error from IVE: 12"). If it does, this replaces
# vpn-ivanti-fedora.sh; don't maintain both.
#
# Ubuntu 22.04, not 24.04: 24.04 no longer ships libwebkit2gtk-4.0-37, and Ivanti's package_installer.sh then
# pulls 2018 builds from Ubuntu 18.04. 22.04 has it in jammy-updates/security.
#
# Only one Pulse daemon may run at a time (both own net.psecure.pulse on the host DBus and manage tun0/routes).
# The script refuses to start while another one is running. Switching drops the current VPN:
#   sudo podman stop pulse42                  # Fedora/R4 off
#   bash vpn-ivanti-ubuntu.sh pulsesecure_22.8.R6_amd64_ubuntu.zip    # .zip from this dir or the .deb inside it
#   "Ivanti VPN (site, R6)" in the Apps menu, or: pulsevpn-r6 &
# Back to Fedora/R4:
#   sudo podman stop pulse-r6; pulsevpn &
#
# Uninstall:
#   distrobox rm --root --force pulse-r6
#   rm ~/.local/bin/pulsevpn-r6 ~/.local/share/applications/ivanti-vpn-r6.desktop
#   (/etc/dbus-1/system.d/net.psecure.pulse.conf and the icon are shared with vpn-ivanti-fedora.sh)
set -euo pipefail

NAME="${PULSE_CONTAINER:-pulse-r6}"
IMAGE="docker.io/library/ubuntu:22.04"
HOSTBUS="unix:path=/run/host/run/dbus/system_bus_socket"   # host system DBus as seen from the container
POLICY=/etc/dbus-1/system.d/net.psecure.pulse.conf
CEF_LIB=/opt/pulsesecure/lib/cefRuntime/Release/libcef.so
LAUNCHER="$HOME/.local/bin/pulsevpn-r6"
VPN_NAME="site vpn"
VPN_URL="XXXX"

log()   { printf '\n==> %s\n' "$*"; }
die()   { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
in_ct() { sudo podman exec -e DEBIAN_FRONTEND=noninteractive "$NAME" "$@"; }   # run in the container as root
bus_owner_pid() { busctl --system status net.psecure.pulse 2>/dev/null | sed -n 's/^PID=//p' || true; }   # empty when nobody owns it

[ "$(id -u)" -ne 0 ] || die "run as a regular user, not via sudo"
DEB="${1:-}"

# A second daemon in the same network namespace could tear down the active tunnel, so check before
# anything gets installed or started.
pid="$(bus_owner_pid)"
if [ -n "$pid" ] && ! { sudo podman container exists "$NAME" \
        && grep -q "$(sudo podman inspect -f '{{.Id}}' "$NAME")" "/proc/$pid/cgroup" 2>/dev/null; }; then
    die "another Pulse daemon is running (PID $pid, probably pulse42). Stop it first, this drops the current VPN: sudo podman stop pulse42"
fi

log "1/8 Host: distrobox + podman + unzip"
rpm -q distrobox podman unzip >/dev/null 2>&1 || sudo dnf install -y distrobox podman unzip

log "2/8 Container $NAME ($IMAGE, rootful, systemd as init)"
if ! sudo podman container exists "$NAME"; then
    distrobox create --root --init --yes --name "$NAME" --image "$IMAGE" \
        --additional-packages "systemd libpam-systemd"
fi
distrobox enter --root "$NAME" -- true      # first start = initialization, takes a few minutes

log "3/8 Dependencies in the container"
# acl       - the deb postinst calls setfacl
# curl      - setup_cef.sh downloads CEF with curl (or wget)
# bzip2     - CEF comes as .tar.bz2
# dmidecode - with R4 the daemon hung on Connect without it -> no login/token window
in_ct apt-get update -qq
in_ct apt-get install -y -q acl curl bzip2 dmidecode

log "4/8 Pulse client 22.8R6 (deb)"
if [ "$(in_ct dpkg-query -W -f='${Status}' pulsesecure 2>/dev/null || true)" = "install ok installed" ]; then
    echo "pulsesecure already installed"
else
    [ -n "$DEB" ] || die "pass the path to pulsesecure_22.8.R6_amd64_ubuntu.zip (or the .deb inside it) as an argument"
    [ -f "$DEB" ] || die "file not found: $DEB"
    DEB="$(realpath "$DEB")"
    if [[ "$DEB" == *.zip ]]; then
        tmp="$(mktemp -d /tmp/pulse-deb.XXXXXX)"; trap 'rm -rf "$tmp"' EXIT   # host /tmp is mounted in the container
        unzip -q -o "$DEB" -d "$tmp"
        debs=("$tmp"/*.deb); [ -f "${debs[0]}" ] || die "no .deb inside $DEB"
        DEB="${debs[0]}"
    fi
    case "$DEB" in
        "$HOME"/*|/tmp/*) ;;
        *) die "the deb must be under \$HOME or /tmp (the only paths the container can see)" ;;
    esac
    in_ct apt-get install -y "$DEB"         # pulls libwebkit2gtk-4.0-37, gtkmm etc.; postinst starts pulsesecure.service
fi

log "5/8 Embedded CEF browser (login page and token)"
if in_ct test -f "$CEF_LIB"; then
    echo "CEF already installed"
else
    in_ct /opt/pulsesecure/bin/setup_cef.sh install
    in_ct test -f "$CEF_LIB" || die "CEF installation failed (log: /var/log/pulsesecure/logging/cefinstaller.log in the container)"
fi

log "6/8 Pulse daemon on the HOST system DBus (so it sets the VPN DNS in the host's systemd-resolved)"
# Same reason as in vpn-ivanti-fedora.sh: resolved doesn't run in the container and /etc/resolv.conf is
# read-only, which ends with error 1205 "Failed to setup virtual adapter".
in_ct cat /usr/share/dbus-1/system.d/net.psecure.pulse.conf | sudo tee "$POLICY" >/dev/null
sudo busctl call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus ReloadConfig
in_ct bash -c "mkdir -p /etc/systemd/system/pulsesecure.service.d \
  && printf '[Service]\nEnvironment=DBUS_SYSTEM_BUS_ADDRESS=%s\n' '$HOSTBUS' \
     > /etc/systemd/system/pulsesecure.service.d/hostbus.conf \
  && systemctl daemon-reload"

pid="$(bus_owner_pid)"
if [ -n "$pid" ]; then
    echo "daemon from $NAME is already running on the host DBus, no restart needed"
else
    # 'systemctl stop' can hang on stuck processes, so hard-kill first
    in_ct pkill -9 -x pulsesecure || true
    sleep 2
    in_ct systemctl restart pulsesecure
    for _ in $(seq 30); do pid="$(bus_owner_pid)"; [ -n "$pid" ] && break; sleep 1; done
    [ -n "$pid" ] || die "daemon did not appear on the host DBus; check: sudo podman exec $NAME journalctl -u pulsesecure"
fi

log "7/8 Launcher: $LAUNCHER"
mkdir -p "$HOME/.local/bin"
cat > "$LAUNCHER" <<EOF
#!/bin/sh
# Ivanti Secure Access 22.8R6 UI from the rootful distrobox "$NAME" (Ubuntu 22.04).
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
chmod +x "$LAUNCHER"

log "8/8 App menu entry \"Ivanti VPN (site, R6)\""
# Without a terminal sudo can't ask for a password, so the menu entry only works with sudo NOPASSWD.
mkdir -p "$HOME/.local/share/icons" "$HOME/.local/share/applications"
in_ct cat /opt/pulsesecure/resource/IvantiClient.png > "$HOME/.local/share/icons/ivanti-vpn.png"
cat > "$HOME/.local/share/applications/ivanti-vpn-r6.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Ivanti VPN (site, R6)
Comment=Ivanti Secure Access 22.8R6 from the $NAME distrobox
Exec=$LAUNCHER
Icon=$HOME/.local/share/icons/ivanti-vpn.png
Terminal=false
Categories=Network;
StartupWMClass=pulseUI
EOF
update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true

cat <<EOF

Done.
  Start:        "Ivanti VPN (site, R6)" in the Apps menu, or: pulsevpn-r6 &
  First time:   in the window "+" -> Name: $VPN_NAME, URL: $VPN_URL -> Add -> Connect
  If it hangs:  sudo podman exec $NAME pkill -9 -x pulsesecure; pulsevpn-r6 &
  Logs:         sudo podman exec $NAME tail -f /var/log/pulsesecure/logging/PulseClient.log
  Flapping?     sudo podman exec $NAME grep -c "fatal error from IVE: 12" /var/log/pulsesecure/logging/PulseClient.log
  Back to R4:   sudo podman stop $NAME; pulsevpn &
EOF
