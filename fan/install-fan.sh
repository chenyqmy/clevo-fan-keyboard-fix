#!/bin/bash
# install-fan.sh - install the Clevo/Hasee userspace fan-control daemon.
#
# What it does:
#   1. builds clevo_fan_ctl in a scratch dir (needs gcc) - your clone is never
#      written to - and syntax-checks the daemon
#   2. checks that /dev/tuxedo_io exists (tuxedo_io kernel module,
#      provided by the tuxedo-keyboard driver - see keyboard/install-keyboard.sh)
#   3. installs the daemon + systemd service, enables and (re)starts it
#
# SPDX-License-Identifier: GPL-3.0-or-later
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
        return 1
    fi
}

BUILD="$(mktemp -d "${TMPDIR:-/var/tmp}/clevo-fan-build.XXXXXX")"
trap 'rm -rf "$BUILD"' EXIT

echo "== 1/4 building clevo_fan_ctl =="
command -v gcc >/dev/null 2>&1 || pkg_install gcc
gcc -Wall -O2 -o "$BUILD/clevo_fan_ctl" "$SRC_DIR/clevo_fan_ctl.c"
command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 is required but not installed." >&2; exit 1; }
python3 -c 'import ast, sys; ast.parse(open(sys.argv[1]).read(), sys.argv[1])' "$SRC_DIR/clevo_fan_control.py"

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
pkg_install lm-sensors || true   # optional, for `sensors`
install -m 0755 "$BUILD/clevo_fan_ctl"           /usr/local/bin/clevo_fan_ctl
install -m 0755 "$SRC_DIR/clevo_fan_control.py"  /usr/local/bin/clevo_fan_control.py
install -m 0644 "$SRC_DIR/clevo-fancontrol.service" /etc/systemd/system/clevo-fancontrol.service
# keep tuxedo_io loaded at boot (same conf file the keyboard installer uses)
mkdir -p /etc/modules-load.d
grep -qx tuxedo_io /etc/modules-load.d/tuxedo.conf 2>/dev/null || echo tuxedo_io >> /etc/modules-load.d/tuxedo.conf

echo "== 4/4 enabling and (re)starting the service =="
# restart (not just enable --now): a daemon from a previous install must pick up the new files
systemctl daemon-reload
systemctl enable clevo-fancontrol.service >/dev/null 2>&1
systemctl restart clevo-fancontrol.service 2>&1 || true
sleep 6
if systemctl is-active --quiet clevo-fancontrol.service; then
    echo "  clevo-fancontrol.service: active, latest log lines:"
    journalctl -u clevo-fancontrol --no-pager -n 3 -o cat | sed 's/^/    /'
else
    echo "ERROR: clevo-fancontrol.service is not running:" >&2
    journalctl -u clevo-fancontrol --no-pager -n 20 -o cat >&2
    exit 1
fi
echo
echo "Done. Useful commands:"
echo "  logs:                        journalctl -u clevo-fancontrol -f"
echo "  fan duty / EC temps:         sudo clevo_fan_ctl info"
echo "  stop (restores EC auto):     sudo systemctl stop clevo-fancontrol"
echo "  tune fan curve:              edit /usr/local/bin/clevo_fan_control.py (CURVE), then"
echo "                               sudo systemctl restart clevo-fancontrol"
