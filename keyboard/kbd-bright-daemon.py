#!/usr/bin/env python3
"""
kbd-bright-daemon - make the Clevo/Hasee Fn brightness keys work.

The clevo_acpi / tuxedo_keyboard driver only *reports* the Fn brightness keys
as standard KEY_KBDILLUMUP / KEY_KBDILLUMDOWN / KEY_KBDILLUMTOGGLE input
events. Desktops such as GNOME and KDE handle them themselves through UPower
(on-screen indicator, settings slider); this daemon is for desktops that do
not. Do not run it on top of a desktop that already handles the keys: every
key press would then step the brightness twice.

This daemon listens on the "TUXEDO Keyboard" input device and adjusts
/sys/class/leds/rgb:kbd_backlight/brightness directly, so the Fn brightness
keys behave as expected.

No external Python modules required (uses the stdlib only).
Run as root (e.g. via systemd), because the LED and event node are root-only.

SPDX-License-Identifier: GPL-3.0-or-later
"""
import glob
import os
import struct
import sys

LED = os.environ.get("KBD_LED", "/sys/class/leds/rgb:kbd_backlight/brightness")
STEP = int(os.environ.get("KBD_STEP", "32"))
DEV_NAME = os.environ.get("KBD_DEV_NAME", "TUXEDO Keyboard")

EV_KEY = 0x01
KEY_KBDILLUMTOGGLE = 0xE4  # 228
KEY_KBDILLUMDOWN = 0xE5    # 229
KEY_KBDILLUMUP = 0xE6      # 230

# struct input_event { struct timeval time; __u16 type; __u16 code; __s32 value; }
EVENT_FMT = "@llHHI"
EVENT_SIZE = struct.calcsize(EVENT_FMT)


def find_event_device():
    """Find /dev/input/eventN whose device name is DEV_NAME."""
    for name_path in sorted(glob.glob("/sys/class/input/event*/device/name")):
        try:
            with open(name_path) as f:
                if f.read().strip() == DEV_NAME:
                    # .../eventN/device/name -> eventN
                    ev = name_path.split("/")[4]
                    return "/dev/input/" + ev
        except OSError:
            continue
    return None


def read_brightness(default=0):
    try:
        with open(LED) as f:
            return int(f.read().strip())
    except OSError:
        return default


def write_brightness(value):
    value = max(0, min(255, int(value)))
    try:
        with open(LED, "w") as f:
            f.write(str(value))
        sys.stderr.write("kbd-bright-daemon: brightness = %d\n" % value)
        sys.stderr.flush()
    except OSError as e:
        sys.stderr.write("kbd-bright-daemon: cannot write %s: %s\n" % (LED, e))
        sys.stderr.flush()


def main():
    dev = find_event_device()
    if not dev:
        sys.stderr.write("kbd-bright-daemon: '%s' input device not found\n" % DEV_NAME)
        return 1

    sys.stderr.write("kbd-bright-daemon: listening on %s, LED=%s, step=%d\n"
                     % (dev, LED, STEP))
    sys.stderr.flush()

    last_on = read_brightness() or 255
    with open(dev, "rb") as fd:
        while True:
            data = fd.read(EVENT_SIZE)
            if len(data) < EVENT_SIZE:
                sys.stderr.write("kbd-bright-daemon: event device closed, exiting\n")
                return 0
            _sec, _usec, etype, code, value = struct.unpack(EVENT_FMT, data)
            if etype != EV_KEY or value != 1:  # act on key press only
                continue
            cur = read_brightness()
            if code == KEY_KBDILLUMUP:
                last_on = max(1, cur)
                write_brightness(cur + STEP)
            elif code == KEY_KBDILLUMDOWN:
                write_brightness(cur - STEP)
                if cur - STEP > 0:
                    last_on = cur - STEP
            elif code == KEY_KBDILLUMTOGGLE:
                if cur > 0:
                    last_on = cur
                    write_brightness(0)
                else:
                    write_brightness(last_on or 255)


if __name__ == "__main__":
    sys.exit(main())
