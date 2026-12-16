# clevo-fan-keyboard-fix

**English | [简体中文](README.zh-CN.md)**

Linux fixes for Hasee / Clevo gaming laptops (NH5x barebones):

1. **Fan control** — a userspace daemon that actually spins the fans up (the
   stock EC auto curve never does until it's almost too late), with fail-safe
   full speed and a clean hand-back to the EC on exit.
2. **RGB keyboard backlight** — makes the backlight controllable at all
   (via the `clevo_acpi` driver bound to ACPI device `CLV0001`). The **Fn
   brightness keys** then work out of the box on GNOME; a small optional daemon
   covers desktops that lack that support.

---

## The problems

On a **Hasee Z7-CT7NT** (Clevo NH5x barebone, i7-9750H + GTX 1660 Ti) running
Ubuntu, two things are broken out of the box:

| Problem | Symptom | Root cause |
|---|---|---|
| Fans never spin up | Both fans sit at minimum duty (30%) even at 83 °C CPU / 76 °C GPU; no fan RPM appears anywhere in the system (no hwmon fan sensor), so every fan tool is useless | This generation's Clevo BIOS ships a very lazy EC auto fan curve and never reports fan speed to the OS. The hardware and the control path are fine |
| RGB keyboard uncontrollable | No keyboard backlight interface at all; after installing a driver, the Fn brightness keys still do nothing | Ubuntu ships no driver for ACPI device `CLV0001`, so nothing can talk to the backlight. And when the driver is loaded after boot the Fn brightness keys look dead: UPower, which GNOME uses for keyboard brightness, only picks up the LED when it starts |

Measured effect of the fan daemon (same machine): idle CPU drops from
63–65 °C to 46–49 °C; under full CPU load the temperature plateaus at a
stable 71 °C instead of climbing towards 89 °C.

Re-verified on 2026-12-16 with the original curve: a 12-thread load starting
from a 63 °C baseline is held at 75–78 °C (duty 135→190 within 5 s), and the
duty steps back down by at most 20 per tick once the load ends. The shipped
curve was later relaxed by ~5 °C below 80 °C to reduce light-load noise; the
85 °C+ safety ramp is unchanged.

## Tested hardware

| Item | Value |
|---|---|
| Laptop | Hasee Z7-CT7NT (Clevo NH5x_7xRCx barebone, Insyde BIOS 1.07.08) |
| CPU / GPU | Intel i7-9750H / NVIDIA GTX 1660 Ti Mobile |
| OS | Ubuntu 26.04 LTS (kernel 7.0.0-48-generic), Secure Boot **off** |
| ACPI device | `CLV0001` (`_DSM`, UUID `93f224e4-fbdc-4bbf-add6-db71bdc0afad`) |

Sibling Hasee models sharing the same mold (**Z7-CT7NA, Z7-CT5NA, Z7-CT7VT,
Z7M-CT7NA** — DMI board name `NH5x_7xRCx`) should work as-is. Other Clevo
barebone resellers (Insyde BIOS, `CLV0001` present) are worth a try: the
upstream driver is installed unmodified, and its stock whitelist accepts this
machine class (see "How it works" below for why, and the troubleshooting notes
for the rare case where `modprobe` says "No such device").

## Quick start

```bash
git clone https://github.com/chenyqmy/clevo-fan-keyboard-fix.git
cd clevo-fan-keyboard-fix
sudo bash install.sh          # everything (keyboard + fan)
# or one part only:  sudo bash install.sh keyboard    /    sudo bash install.sh fan
```

- Secure Boot must be **off** (the kernel modules are unsigned).
- The installer pulls dependencies (dkms, kernel headers, gcc), builds the
  driver as a DKMS module (auto-rebuilds on kernel upgrades) and starts two
  systemd services. The build happens in a scratch copy: your clone is never
  modified. It verifies that the modules really loaded before reporting success.
- Effective immediately, **no reboot needed**. Re-running the installer is
  safe (e.g. after `git pull`): it rebuilds, reloads the modules only if they
  changed, and restarts the services.
- On GNOME the **Fn brightness keys work right away**: the installer restarts
  UPower so that the desktop notices the new keyboard backlight (on-screen
  indicator, quick-settings slider). The optional Fn-key daemon is left
  disabled there.
- Detailed install, tuning, uninstall and troubleshooting: **[docs/INSTALL.md](docs/INSTALL.md)**
  (in Chinese; the command blocks are language-independent).

## Usage

```bash
# Keyboard backlight (single-zone RGB, applies instantly)
sudo kbdcolor ff8800          # orange
sudo kbdcolor 00a0ff          # blue
sudo kbdcolor off             # off (colour kept, Fn keys switch it back on)
sudo kbdcolor bright 128      # brightness 0-255

# Fn keys
#   Fn + color-cycle key   → next color (handled in-kernel, works out of the box)
#   Fn + brightness +/-/off → handled by the desktop (GNOME: with an on-screen indicator);
#                             other desktops: the kbd-bright-daemon service

# Fans: taken over automatically after install, zero maintenance
systemctl status clevo-fancontrol      # status
journalctl -u clevo-fancontrol -f      # live temperature/duty log
sudo clevo_fan_ctl info                # read EC temps and fan duty manually
sudo clevo_fan_ctl set 255             # emergency: all fans full speed (stop the service first)
sudo clevo_fan_ctl auto                # hand all fans back to the EC (what stopping the service does)
```

## Repo layout

```
├── install.sh                    # one-shot installer (keyboard / fan / all)
├── keyboard/
│   ├── install-keyboard.sh       # driver build in a scratch copy + DKMS + load check + Fn-key daemon
│   ├── tuxedo-keyboard/          # upstream driver source v3.2.10, unmodified, installed as-is (GPL-3.0)
│   ├── kbdcolor                  # color-set helper (handles the brightness-defaults-to-0 trap)
│   ├── kbd-bright-daemon.py      # optional Fn brightness-key daemon (for desktops without built-in support)
│   └── kbd-bright.service
├── fan/
│   ├── install-fan.sh            # fan daemon one-shot installer
│   ├── clevo_fan_control.py      # the daemon (fan curve lives here)
│   ├── clevo_fan_ctl.c           # standalone EC ioctl tool (no DKMS header paths)
│   └── clevo-fancontrol.service
└── docs/
    ├── INSTALL.md                # detailed guide: install / tuning / uninstall / troubleshooting (in Chinese)
    └── reference.md              # distilled technical reference: EC interface, ACPI opcode table, known pitfalls
```

## How it works

**Fan** — a root systemd daemon reads CPU/GPU temperatures every 5 s through
the `tuxedo_io` driver (EC FANINFO registers + `coretemp` package temp) and
sets both fan duties along a linear temperature→duty curve: ramps up
immediately, ramps down slowly (no noise hunting), forces full speed after
repeated errors, and returns the fans to EC automatic control when the
service stops. It takes over on its first tick and re-applies the duty every
60 s, and the unit has an `ExecStopPost` safety net that hands the fans back
to the EC even if the daemon is killed. The curve is one `CURVE` list at the
top of `fan/clevo_fan_control.py` — edit it and restart the service to tune.

**Keyboard** — the RGB backlight is driven by ACPI device `CLV0001` via
`_DSM` calls. This repo vendors the upstream `tuxedo-keyboard` 3.2.10 source
**unmodified** and installs it as-is. No patching is needed: the driver's
stock load check passes on this machine, because its whitelist entries are
OR-ed and `DMI_BOARD_VENDOR = "Notebook"` matches the Clevo barebone, and
because the driver also skips the DMI check for a long list of CPU models
(verified on the Z7-CT7NT by loading the unpatched build). The
`tuxedo_keyboard` module creates the LED and the input device; `clevo_acpi`,
bound to `CLV0001`, is the transport to the EC. The driver reports the Fn
brightness keys as standard input events, and GNOME handles them through UPower
(on-screen indicator, quick-settings slider). `kbd-bright-daemon.py` does the
same job for desktops without such support. The installer enables it only
there, because running both makes every key press step the brightness twice.

## How this was verified

Everything below was exercised on the reference machine (Z7-CT7NT, kernel
7.0.0-48) on 2026-12-16, after removing the previous install:

- **Fresh install**: `sudo bash install.sh` from a clean state — driver built
  from the unmodified source, modules loaded, LED present, both services
  active, clone untouched (no modified or root-owned files).
- **Reinstall** over a running install: modules unloaded and reloaded,
  services restarted, no duplicated configuration.
- **Fan**: with the original curve, a 12-thread load is held at 75–78 °C
  (duty 135→190 within 5 s), duty steps down by at most 20 per tick after the
  load ends; `systemctl stop`
  and `kill -9` both return the fans to the EC, and the daemon takes over
  again on its first tick when it comes back.
- **Keyboard**: `kbdcolor` colour / `off` / brightness round trip on the real
  LED, and the installed Fn-key daemon driven with synthetic key events:
  brightness up/down/toggle, clamping at 255, auto-repeat ignored, colour kept.
- **Desktop integration**: with the driver loaded, UPower exposes the keyboard
  backlight (`org.freedesktop.UPower.KbdBacklight`) and GNOME handles the Fn
  keys itself. Reloading the driver leaves UPower with a stale handle (its
  writes fail and the on-screen indicator disappears), which is why the
  installer restarts UPower and skips the reload when the rebuilt modules are
  identical to the running ones.
- **Boot sequence** (simulated without rebooting): with all modules unloaded,
  `systemd-modules-load` plus udev brought back exactly the module set seen at
  a real boot, and both services took over again.
- **Uninstall**: the documented steps leave nothing behind.

Not tested: other distributions, Secure Boot enabled (module signing), other
Clevo models.

## Known limitations

- Secure Boot must be off, or you sign the modules yourself.
- Do not enable the Fn-key daemon on a desktop that already handles those keys
  (GNOME does; KDE is assumed to): every key press would then step the
  brightness twice.
- This BIOS never reports fan RPM through any interface — fan state can only
  be judged from duty cycle + temperatures + sound. Firmware design, not a bug.
- Custom static colors don't persist: the driver resets to white on load.
  Set a boot-time color with a small oneshot service — see docs/INSTALL.md §4.4.
- `color=WHITE` modprobe options from older tutorials are silently ignored by
  this driver version (only `kbd_backlight_mode` is supported).
- Old machines running hot may also need new thermal paste / dust cleaning —
  software can only make the fans do their job, it can't fix a dried-out
  thermal interface.

## Uninstall

```bash
# Fan (stopping the service hands the fans back to the EC)
sudo systemctl disable --now clevo-fancontrol
sudo rm -f /etc/systemd/system/clevo-fancontrol.service /usr/local/bin/clevo_fan_control.py /usr/local/bin/clevo_fan_ctl

# Keyboard (reboot afterwards, or rmmod as described in docs/INSTALL.md)
sudo systemctl disable --now kbd-bright.service
sudo rm -f /usr/local/bin/kbd-bright-daemon.py /usr/local/bin/kbdcolor \
           /etc/systemd/system/kbd-bright.service /etc/systemd/system/kbd-color.service \
           /etc/modprobe.d/tuxedo_keyboard.conf
cd keyboard/tuxedo-keyboard && sudo make dkmsremove
sudo rm -f /etc/modules-load.d/tuxedo.conf
sudo systemctl daemon-reload
```

## Credits & license

- Keyboard driver vendored from
  [wessel-novacustom/clevo-keyboard](https://github.com/wessel-novacustom/clevo-keyboard)
  (TUXEDO Computers' `tuxedo-keyboard`, reseller-friendly fork), upstream
  commit `a74104c01459`, included unmodified under its GPL-3.0 license.
  `kbdcolor` is adapted from the same project's helper script.
- Fan control talks to the EC through the same driver's `/dev/tuxedo_io`
  interface.
- Everything in this repo is released under **GPL-3.0-or-later**
  (see [LICENSE](LICENSE)).
