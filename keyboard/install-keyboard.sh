#!/bin/bash
# install-keyboard.sh - install the tuxedo-keyboard (Clevo) driver so Linux can
# control the RGB keyboard backlight of Hasee/Clevo laptops, plus a small
# daemon that makes the Fn brightness keys work.
#
# What it does:
#   1. installs build prerequisites (dkms, gcc, kernel headers)
#   2. warns if Secure Boot is enabled (unsigned modules will not load)
#   3. patches the driver's DMI whitelist to match THIS machine automatically
#      (stock driver only whitelists a few vendor strings like "Notebook";
#      Hasee machines report sys_vendor="HASEE Computer")
#   4. builds the modules and installs them via DKMS (auto-rebuild on kernel
#      upgrades), sets up boot-time loading of tuxedo_keyboard + clevo_acpi
#   5. installs the `kbdcolor` helper and the Fn-brightness-key daemon
#
# Run:  sudo bash install-keyboard.sh   (from this folder, or via ../install.sh)

set -e
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
DRV="$SRC_DIR/tuxedo-keyboard"
DRIVER_NAME="$(sed -n 's/^PACKAGE_NAME=//p' "$DRV/dkms.conf")"
DRIVER_VER="$(sed -n 's/^PACKAGE_VERSION=//p' "$DRV/dkms.conf")"

if [ "$(id -u)" -ne 0 ]; then
    echo "please run with sudo:  sudo bash $0" >&2
    exit 1
fi

pkg_install() {
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update || true
        DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y "$@"
    elif command -v pacman >/dev/null 2>&1; then
        pacman -S --needed --noconfirm "$@"
    else
        echo "NOTE: unknown package manager, please install manually: $*" >&2
    fi
}

echo "== 1/6 installing build prerequisites =="
if command -v apt-get >/dev/null 2>&1; then
    pkg_install dkms build-essential "linux-headers-$(uname -r)"
elif command -v dnf >/dev/null 2>&1; then
    pkg_install dkms gcc make kernel-headers "kernel-devel-$(uname -r)"
elif command -v pacman >/dev/null 2>&1; then
    pkg_install dkms base-devel linux-headers
elif command -v zypper >/dev/null 2>&1; then
    pkg_install dkms gcc make kernel-devel kernel-default-devel
fi

echo "== 2/6 checking Secure Boot =="
if command -v mokutil >/dev/null 2>&1 && mokutil --sb-state 2>/dev/null | grep -q "SecureBoot enabled"; then
    echo "WARNING: Secure Boot is ENABLED. The unsigned modules built here will NOT load."
    echo "         Either disable Secure Boot in the BIOS setup, or sign the modules"
    echo "         yourself (dkms + MOK). See docs/INSTALL.md."
    printf 'Continue anyway? [y/N] '
    read -r ans || ans=""
    [ "$ans" = "y" ] || [ "$ans" = "Y" ] || { echo "aborted."; exit 1; }
fi

echo "== 3/6 patching driver DMI whitelist for this machine =="
# note: values from /sys/class/dmi/id can be space-padded - trim before embedding
trim() { sed 's/[[:space:]]*$//'; }
SYS_VENDOR="$(trim < /sys/class/dmi/id/sys_vendor)"
BOARD_VENDOR="$(trim < /sys/class/dmi/id/board_vendor)"
CHASSIS_VENDOR="$(trim < /sys/class/dmi/id/chassis_vendor)"
echo "  sys_vendor     = $SYS_VENDOR"
echo "  board_vendor   = $BOARD_VENDOR"
echo "  chassis_vendor = $CHASSIS_VENDOR"
sed -i "s/DMI_MATCH(DMI_SYS_VENDOR, \"[^\"]*\")/DMI_MATCH(DMI_SYS_VENDOR, \"$SYS_VENDOR\")/"     "$DRV/src/tuxedo_keyboard.c"
sed -i "s/DMI_MATCH(DMI_BOARD_VENDOR, \"[^\"]*\")/DMI_MATCH(DMI_BOARD_VENDOR, \"$BOARD_VENDOR\")/"   "$DRV/src/tuxedo_keyboard.c"
sed -i "s/DMI_MATCH(DMI_CHASSIS_VENDOR, \"[^\"]*\")/DMI_MATCH(DMI_CHASSIS_VENDOR, \"$CHASSIS_VENDOR\")/" "$DRV/src/tuxedo_keyboard.c"

echo "== 4/6 building and installing via DKMS =="
cd "$DRV"
make clean >/dev/null 2>&1 || true
make -j"$(nproc)"
make clean >/dev/null   # ship a clean source copy into /usr/src; DKMS rebuilds
# idempotent: drop any previous install of the same version first
dkms remove -m "$DRIVER_NAME" -v "$DRIVER_VER" --all >/dev/null 2>&1 || true
make dkmsinstall

echo "== 5/6 boot-time module loading =="
mkdir -p /etc/modules-load.d
grep -qx tuxedo_keyboard /etc/modules-load.d/tuxedo.conf 2>/dev/null || echo tuxedo_keyboard >> /etc/modules-load.d/tuxedo.conf
grep -qx clevo_acpi      /etc/modules-load.d/tuxedo.conf 2>/dev/null || echo clevo_acpi      >> /etc/modules-load.d/tuxedo.conf
modprobe tuxedo_keyboard 2>/dev/null || true
modprobe clevo_acpi 2>/dev/null || true

echo "== 6/6 installing kbdcolor + Fn brightness-key daemon =="
install -m 0755 "$SRC_DIR/kbdcolor"            /usr/local/bin/kbdcolor
install -m 0755 "$SRC_DIR/kbd-bright-daemon.py" /usr/local/bin/kbd-bright-daemon.py
install -m 0644 "$SRC_DIR/kbd-bright.service"   /etc/systemd/system/kbd-bright.service
systemctl daemon-reload
systemctl enable --now kbd-bright.service

echo
echo "== verify =="
lsmod | grep -E 'clevo_acpi|tuxedo_keyboard' || echo "  (modules not loaded yet - check Secure Boot)"
ls /sys/class/leds/ | grep -i kbd_backlight || echo "  (no kbd_backlight LED yet)"
echo
echo "Done. Try it:   sudo kbdcolor ff8800      # orange"
echo "Docs:           docs/INSTALL.md in the repo"
