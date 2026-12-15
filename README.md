# clevo-fan-keyboard-fix

**English | [简体中文](README.zh-CN.md)**

Linux fixes for Hasee / Clevo gaming laptops (NH5x barebones):

1. **Fan control** — a userspace daemon that actually spins the fans up (the
   stock EC auto curve never does until it's almost too late), with fail-safe
   full speed and a clean hand-back to the EC on exit.
2. **RGB keyboard backlight** — makes the backlight controllable at all
   (via the `clevo_acpi` driver bound to ACPI device `CLV0001`), plus a small
   daemon so the **Fn brightness keys** work.

---

## The problems

On a **Hasee Z7-CT7NT** (Clevo NH5x barebone, i7-9750H + GTX 1660 Ti) running
Ubuntu, two things are broken out of the box:

| Problem | Symptom | Root cause |
|---|---|---|
| Fans never spin up | Both fans sit at minimum duty (30%) even at 83 °C CPU / 76 °C GPU; no fan RPM appears anywhere in the system (no hwmon fan sensor), so every fan tool is useless | This generation's Clevo BIOS ships a very lazy EC auto fan curve and never reports fan speed to the OS. The hardware and the control path are fine |
| RGB keyboard uncontrollable | No keyboard backlight interface at all; after installing a driver, the Fn brightness keys still do nothing | ACPI device `CLV0001` has no driver bound (the stock driver's DMI whitelist doesn't match Hasee's vendor strings); the new `rgb:kbd_backlight` LED name isn't handled by GNOME/UPower, so Fn brightness events go nowhere |

Measured effect of the fan daemon (same machine): idle CPU drops from
63–65 °C to 46–49 °C; under full CPU load the temperature plateaus at a
stable 71 °C instead of climbing towards 89 °C.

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
installer patches the driver's DMI whitelist from your machine's live DMI
strings automatically.

## Distro support

The code itself (kernel module, daemons, tools) is distro-independent Linux —
the driver built fine on this machine's 2026-era 7.0 kernel, and the
userspace parts only need Python 3 + systemd. What varies between distros is
packaging, which the installers handle:

| Status | Distributions |
|---|---|
| ✅ Verified | Ubuntu 26.04 (Debian family should behave the same) |
| 🟡 Scripted, not verified | Fedora, Arch, openSUSE — the installers have apt/dnf/pacman/zypper branches |
| ❌ Not covered by the scripts | Non-systemd distros (services need systemd); NixOS/Gentoo need manual setup (build the driver with `make`, `sudo make dkmsinstall` or plain `make install`, then run the daemons your own way) |

Requirements everywhere: dkms, gcc/make, kernel headers for the running
kernel, and Secure Boot off (or self-signed modules).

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
  systemd services. Effective immediately, **no reboot needed**.
- Detailed install, tuning, uninstall and troubleshooting: **[docs/INSTALL.md](docs/INSTALL.md)**
  (in Chinese; the command blocks are language-independent).

## Usage

```bash
# Keyboard backlight (single-zone RGB, applies instantly)
sudo kbdcolor ff8800          # orange
sudo kbdcolor 00a0ff          # blue
sudo kbdcolor off             # off
sudo kbdcolor bright 128      # brightness 0-255

# Fn keys
#   Fn + color-cycle key   → next color (handled in-kernel, works out of the box)
#   Fn + brightness +/-/off → handled by the kbd-bright-daemon service

# Fans: taken over automatically after install, zero maintenance
systemctl status clevo-fancontrol      # status
journalctl -u clevo-fancontrol -f      # live temperature/duty log
sudo clevo_fan_ctl info                # read EC temps and fan duty manually
```

## Repo layout

```
├── install.sh                    # one-shot installer (keyboard / fan / all)
├── keyboard/
│   ├── install-keyboard.sh       # driver build + automatic DMI patch + DKMS + Fn-key daemon
│   ├── tuxedo-keyboard/          # upstream driver source v3.2.10, unmodified (GPL-3.0)
│   ├── kbdcolor                  # color-set helper (handles the brightness-defaults-to-0 trap)
│   ├── kbd-bright-daemon.py      # Fn brightness-key daemon
│   └── kbd-bright.service
├── fan/
│   ├── install-fan.sh            # fan daemon one-shot installer
│   ├── clevo_fan_control.py      # the daemon (fan curve lives here)
│   ├── clevo_fan_ctl.c           # standalone EC ioctl tool (no DKMS header paths)
│   └── clevo-fancontrol.service
└── docs/
    ├── INSTALL.md                # detailed guide: install / tuning / uninstall / troubleshooting
    ├── fan-fix-notes.md          # full fan troubleshooting write-up (root cause, EC reference)
    └── keyboard-notes.md         # full keyboard write-up (ACPI opcode reference, pitfalls)
```

## How it works

**Fan** — a root systemd daemon reads CPU/GPU temperatures every 5 s through
the `tuxedo_io` driver (EC FANINFO registers + `coretemp` package temp) and
sets both fan duties along a linear temperature→duty curve: ramps up
immediately, ramps down slowly (no noise hunting), forces full speed after
repeated errors, and returns the fans to EC automatic control when the
service stops. The curve is one `CURVE` list at the top of
`fan/clevo_fan_control.py` — edit it and restart the service to tune.

**Keyboard** — the RGB backlight is driven by ACPI device `CLV0001` via
`_DSM` calls. This repo vendors the upstream `tuxedo-keyboard` 3.2.10 source
**unmodified**; at install time the DMI whitelist in `tuxedo_keyboard.c` is
patched with your machine's live vendor strings, which is what makes it work
on reseller machines (stock whitelist only matches a few strings like
`Notebook`, while Hasee reports `HASEE Computer`). `kbd-bright-daemon.py`
listens on the driver's input device and turns the Fn brightness keys into
LED brightness writes.

## Known limitations

- Secure Boot must be off, or you sign the modules yourself.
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
# Fan
sudo systemctl disable --now clevo-fancontrol
sudo rm -f /etc/systemd/system/clevo-fancontrol.service /usr/local/bin/clevo_fan_control.py /usr/local/bin/clevo_fan_ctl
sudo systemctl daemon-reload

# Keyboard (reboot afterwards)
sudo systemctl disable --now kbd-bright.service
sudo rm -f /usr/local/bin/kbd-bright-daemon.py /usr/local/bin/kbdcolor /etc/systemd/system/kbd-bright.service
cd keyboard/tuxedo-keyboard && sudo make dkmsremove
sudo rm -f /etc/modules-load.d/tuxedo.conf
```

## Credits & license

- Keyboard driver vendored from
  [wessel-novacustom/clevo-keyboard](https://github.com/wessel-novacustom/clevo-keyboard)
  (TUXEDO Computers' `tuxedo-keyboard`, reseller-friendly fork), included
  unmodified under its GPL-3.0 license; only the DMI whitelist is patched, at
  install time, from your machine's own values.
- Fan control talks to the EC through the same driver's `/dev/tuxedo_io`
  interface.
- Everything in this repo is released under **GPL-3.0** (see [LICENSE](LICENSE)).
