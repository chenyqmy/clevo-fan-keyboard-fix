#!/bin/bash
# install-keyboard.sh - install the tuxedo-keyboard (Clevo) driver so Linux can
# control the RGB keyboard backlight of Hasee/Clevo laptops, plus a small
# daemon that makes the Fn brightness keys work.
#
# What it does:
#   1. checks Secure Boot first (unsigned modules will not load)
#   2. installs build prerequisites (dkms, gcc, make, kernel headers)
#   3. builds the driver in a scratch copy - your clone is never written to -
#      and registers it with DKMS (auto-rebuild on kernel upgrades)
#   4. loads the modules now and verifies that they are really up
#   5. installs the `kbdcolor` helper and the Fn-brightness-key daemon
#
# The driver source is used exactly as shipped in this repo, unmodified. Its
# stock DMI/CPU whitelist already accepts the Hasee NH5x (board vendor
# "Notebook"; verified on a Z7-CT7NT), so no patching is needed. If modprobe
# reports "No such device" on another machine, see docs/INSTALL.md.
#
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Run:  sudo bash install-keyboard.sh   (from this folder, or via ../install.sh)

set -e
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
DRV="$SRC_DIR/tuxedo-keyboard"
DRIVER_NAME="$(sed -n 's/^PACKAGE_NAME=//p' "$DRV/dkms.conf")"
DRIVER_VER="$(sed -n 's/^PACKAGE_VERSION=//p' "$DRV/dkms.conf")"
KVER="$(uname -r)"

if [ "$(id -u)" -ne 0 ]; then
    echo "please run with sudo:  sudo bash $0" >&2
    exit 1
fi

loaded() { lsmod | awk -v m="$1" '$1 == m { found = 1 } END { exit !found }'; }

pkg_install() {
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update || true
        DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y "$@"
    elif command -v pacman >/dev/null 2>&1; then
        pacman -S --needed --noconfirm "$@"
    else
        echo "ERROR: no supported package manager found." >&2
        echo "       install these packages yourself and re-run: $*" >&2
        return 1
    fi
}

print_load_hints() {
    echo "  hints:" >&2
    echo "    - Secure Boot enabled? unsigned modules are rejected (mokutil --sb-state)" >&2
    echo "    - 'No such device'? this machine is not on the driver's DMI/CPU whitelist -" >&2
    echo "      see the troubleshooting section of docs/INSTALL.md" >&2
    echo "    - kernel messages: journalctl -k -b | grep -iE 'tuxedo|clevo'" >&2
    journalctl -k -b --no-pager 2>/dev/null | grep -iE 'tuxedo|clevo' | tail -n 8 | sed 's/^/      /' >&2
}

echo "== 1/6 checking Secure Boot =="
if command -v mokutil >/dev/null 2>&1 && mokutil --sb-state 2>/dev/null | grep -q "SecureBoot enabled"; then
    echo "WARNING: Secure Boot is ENABLED. The unsigned modules built here will NOT load."
    echo "         Either disable Secure Boot in the BIOS setup, or sign the modules"
    echo "         yourself (dkms + MOK). See docs/INSTALL.md."
    printf 'Continue anyway? [y/N] '
    read -r ans || ans=""
    [ "$ans" = "y" ] || [ "$ans" = "Y" ] || { echo "aborted."; exit 1; }
fi

echo "== 2/6 installing build prerequisites =="
if command -v apt-get >/dev/null 2>&1; then
    pkg_install dkms build-essential "linux-headers-$KVER"
elif command -v dnf >/dev/null 2>&1; then
    pkg_install dkms gcc make kernel-headers "kernel-devel-$KVER"
elif command -v pacman >/dev/null 2>&1; then
    pkg_install dkms base-devel linux-headers
else
    echo "ERROR: unsupported distribution. Install dkms, gcc, make and the kernel headers" >&2
    echo "       for the running kernel ($KVER) yourself, then re-run." >&2
    exit 1
fi
command -v dkms >/dev/null 2>&1 || { echo "ERROR: dkms is not installed." >&2; exit 1; }
[ -f "/lib/modules/$KVER/build/Makefile" ] || {
    echo "ERROR: no build directory for the running kernel: /lib/modules/$KVER/build" >&2
    echo "       install the kernel headers for $KVER (the RUNNING kernel) and re-run." >&2
    exit 1
}

echo "== 3/6 building the driver in a scratch copy =="
BUILD="$(mktemp -d "${TMPDIR:-/var/tmp}/tuxedo-keyboard-build.XXXXXX")"
BUILD_LOG="$BUILD.log"
trap 'rm -rf "$BUILD" "$BUILD_LOG"' EXIT
cp -a "$DRV/." "$BUILD/"
# Build once here first: a broken build is caught before an existing install is touched.
( cd "$BUILD" || exit 1; make clean >/dev/null 2>&1 || true; make -j"$(nproc)" ) >"$BUILD_LOG" 2>&1 || {
    echo "ERROR: the driver failed to build. Last lines of the build log:" >&2
    tail -n 30 "$BUILD_LOG" >&2
    exit 1
}
echo "  build OK: $(find "$BUILD/src" -name '*.ko' | wc -l) modules"
( cd "$BUILD" && make clean >/dev/null )   # ship a clean source tree to DKMS; DKMS rebuilds

echo "== 4/6 registering with DKMS =="
WAS_LOADED=0; loaded tuxedo_keyboard && WAS_LOADED=1
# kernels (other than the running one) that already carry this module: rebuild for them too
OTHER_KERNELS="$(dkms status -m "$DRIVER_NAME" -v "$DRIVER_VER" 2>/dev/null \
    | sed -nE 's/^.* ([^,]+), [^,]+: installed$/\1/p' | { grep -vx "$KVER" || true; })"
dkms remove -m "$DRIVER_NAME" -v "$DRIVER_VER" --all >/dev/null 2>&1 || true   # idempotent
rm -rf "/var/lib/dkms/$DRIVER_NAME/$DRIVER_VER" "/usr/src/$DRIVER_NAME-$DRIVER_VER"
cp -a "$BUILD" "/usr/src/$DRIVER_NAME-$DRIVER_VER"
chmod 0755 "/usr/src/$DRIVER_NAME-$DRIVER_VER"
chmod -R u+rwX,go+rX "/usr/src/$DRIVER_NAME-$DRIVER_VER"
dkms add -m "$DRIVER_NAME" -v "$DRIVER_VER" >/dev/null
dkms build -m "$DRIVER_NAME" -v "$DRIVER_VER" >/dev/null 2>&1 || {
    echo "ERROR: DKMS could not build the driver. Last lines of its build log:" >&2
    tail -n 30 "/var/log/dkms/$DRIVER_NAME/$DRIVER_VER/build.log" >&2 2>/dev/null
    exit 1
}
dkms install -m "$DRIVER_NAME" -v "$DRIVER_VER" >/dev/null
for k in $OTHER_KERNELS; do
    dkms install -m "$DRIVER_NAME" -v "$DRIVER_VER" -k "$k" >/dev/null 2>&1 \
        || echo "  NOTE: could not rebuild for kernel $k (DKMS retries when that kernel is used)"
done
dkms status -m "$DRIVER_NAME" -v "$DRIVER_VER" 2>/dev/null | sed 's/^/  /'

echo "== 5/6 loading the modules =="
mkdir -p /etc/modules-load.d
for m in tuxedo_keyboard clevo_acpi; do
    grep -qx "$m" /etc/modules-load.d/tuxedo.conf 2>/dev/null || echo "$m" >> /etc/modules-load.d/tuxedo.conf
done
NEED_REBOOT=0
if [ "$WAS_LOADED" = 1 ]; then
    # a previous build is still in the kernel: unload it so the rebuilt modules take effect now.
    # rmmod, not modprobe -r: the latter needs the module file on disk and fails with
    # "Module not found" once dkms remove has deleted it. Dependents go first.
    systemctl is-active --quiet kbd-bright.service && systemctl stop kbd-bright.service
    for m in clevo_acpi clevo_wmi uniwill_wmi tuxedo_io tuxedo_keyboard; do rmmod "$m" 2>/dev/null || true; done
    loaded tuxedo_keyboard && NEED_REBOOT=1
fi
for m in tuxedo_keyboard clevo_acpi; do
    if ! out="$(modprobe "$m" 2>&1)"; then
        echo "ERROR: module $m did not load: $out" >&2
        print_load_hints
        exit 1
    fi
done
for m in tuxedo_keyboard clevo_acpi; do
    loaded "$m" || { echo "ERROR: module $m is not loaded" >&2; print_load_hints; exit 1; }
done
echo "  modules loaded: tuxedo_keyboard clevo_acpi"
if ls /sys/class/leds/ | grep -q kbd_backlight; then
    echo "  LED interface: $(ls /sys/class/leds/ | grep kbd_backlight | tr '\n' ' ')"
else
    echo "  WARNING: no kbd_backlight LED under /sys/class/leds/."
    echo "           The driver loaded but found no keyboard backlight;"
    echo "           run: journalctl -k -b | grep -i backlight"
fi

echo "== 6/6 installing kbdcolor + Fn brightness-key daemon =="
install -m 0755 "$SRC_DIR/kbdcolor"              /usr/local/bin/kbdcolor
install -m 0755 "$SRC_DIR/kbd-bright-daemon.py"  /usr/local/bin/kbd-bright-daemon.py
install -m 0644 "$SRC_DIR/kbd-bright.service"    /etc/systemd/system/kbd-bright.service
systemctl daemon-reload
systemctl enable kbd-bright.service >/dev/null 2>&1
# restart (not just enable --now): a daemon from a previous install must pick up the new files
systemctl restart kbd-bright.service 2>&1 || echo "  WARNING: could not (re)start kbd-bright.service"
sleep 1
if systemctl is-active --quiet kbd-bright.service; then
    echo "  kbd-bright.service: active"
else
    echo "  WARNING: kbd-bright.service is not active (journalctl -u kbd-bright -n 20)"
fi

echo
echo "Done. Try it:   sudo kbdcolor ff8800      # orange"
if [ "$NEED_REBOOT" = 1 ]; then
    echo "NOTE: the previously loaded modules could not be unloaded;"
    echo "      reboot to activate the rebuilt ones."
fi
echo "Docs:           docs/INSTALL.md in the repo"
