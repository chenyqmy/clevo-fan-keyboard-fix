#!/bin/bash
# install-fan.sh - install the Clevo/Hasee userspace fan-control daemon.
#
# What it does:
#   1. builds clevo_fan_ctl (needs gcc)
#   2. checks that /dev/tuxedo_io exists (tuxedo_io kernel module,
#      provided by the tuxedo-keyboard driver - see keyboard/install-keyboard.sh)
#   3. installs the daemon + systemd service, enables boot-time start
#
# Run:  sudo bash install-fan.sh        (from this folder, or via ../install.sh)

set -e
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"

if [ "$(id -u)" -ne 0 ]; then
    echo "please run with sudo:  sudo bash $0" >&2
    exit 1
fi

# --- helper: install a package with whatever package manager exists ----------
pkg_install() {
    if command -v apt-get >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y "$@"
    elif command -v pacman >/dev/null 2>&1; then
        pacman -S --needed --noconfirm "$@"
    else
        echo "NOTE: unknown package manager, please install manually: $*" >&2
    fi
}

echo "== 1/4 building clevo_fan_ctl =="
command -v gcc >/dev/null 2>&1 || pkg_install gcc
gcc -Wall -O2 -o "$SRC_DIR/clevo_fan_ctl" "$SRC_DIR/clevo_fan_ctl.c"

echo "== 2/4 checking /dev/tuxedo_io =="
if [ ! -e /dev/tuxedo_io ]; then
    modprobe tuxedo_io 2>/dev/null || true
fi
if [ ! -e /dev/tuxedo_io ]; then
    cat >&2 <<'EOF'
ERROR: /dev/tuxedo_io not found.

The fan daemon talks to the embedded controller through the tuxedo_io kernel
module, which comes with the tuxedo-keyboard driver in this repo. Install it
first, then retry:

    sudo bash ../keyboard/install-keyboard.sh
EOF
    exit 1
fi

echo "== 3/4 installing files =="
# optional, for `sensors`; package name differs across distros
if command -v apt-get >/dev/null 2>&1; then
    pkg_install lm-sensors || true
else
    pkg_install lm_sensors || true
fi
install -m 0755 "$SRC_DIR/clevo_fan_ctl"        /usr/local/bin/clevo_fan_ctl
install -m 0755 "$SRC_DIR/clevo_fan_control.py" /usr/local/bin/clevo_fan_control.py
install -m 0644 "$SRC_DIR/clevo-fancontrol.service" /etc/systemd/system/clevo-fancontrol.service
# keep tuxedo_io loaded at boot (same conf file the keyboard installer uses)
mkdir -p /etc/modules-load.d
grep -qx tuxedo_io /etc/modules-load.d/tuxedo.conf 2>/dev/null || echo tuxedo_io >> /etc/modules-load.d/tuxedo.conf

echo "== 4/4 enabling service =="
systemctl daemon-reload
systemctl enable --now clevo-fancontrol.service
sleep 5
systemctl --no-pager status clevo-fancontrol.service | head -n 12 || true
echo
echo "Done. Useful commands:"
echo "  logs:                        journalctl -u clevo-fancontrol -f"
echo "  fan duty / EC temps:         sudo clevo_fan_ctl info"
echo "  stop (restores EC auto):     sudo systemctl stop clevo-fancontrol"
echo "  tune fan curve:              edit /usr/local/bin/clevo_fan_control.py (CURVE), then"
echo "                               sudo systemctl restart clevo-fancontrol"
