#!/bin/bash
# install.sh - one-shot installer for both fixes (keyboard backlight + fan).
#
# usage:
#   sudo bash install.sh            # everything: keyboard first, then fan
#   sudo bash install.sh keyboard   # keyboard driver + Fn-key daemon only
#   sudo bash install.sh fan        # fan daemon only (needs keyboard part)

set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
COMPONENT="${1:-all}"

if [ "$(id -u)" -ne 0 ]; then
    exec sudo bash "$0" "$@"
fi

case "$COMPONENT" in
    keyboard)
        bash "$DIR/keyboard/install-keyboard.sh"
        ;;
    fan)
        bash "$DIR/fan/install-fan.sh"
        ;;
    all)
        bash "$DIR/keyboard/install-keyboard.sh"
        echo
        echo "############################################################"
        echo "#  keyboard part done. now installing the fan daemon...    #"
        echo "############################################################"
        bash "$DIR/fan/install-fan.sh"
        ;;
    *)
        echo "usage: sudo bash install.sh [all|keyboard|fan]" >&2
        exit 1
        ;;
esac

echo
echo "All done. No reboot needed (modules were loaded and services started)."
echo "See docs/INSTALL.md for usage, tuning and troubleshooting."
