# clevo-fan-keyboard-fix

Linux fixes for Hasee / Clevo gaming laptops (NH5x barebones):

1. **Fan control** — a userspace daemon that actually spins the fans up (the
   stock EC auto curve never does until it's almost too late), with fail-safe
   full speed and clean hand-back to the EC on exit.
2. **RGB keyboard backlight** — makes the backlight controllable at all
   (via the `clevo_acpi` driver bound to ACPI device `CLV0001`), plus a small
   daemon so the **Fn brightness keys** work.

英文说明在下方 / English quick-start further down.

---

## 中文说明

### 背景

在 **神舟战神 Z7-CT7NT**（蓝天 Clevo NH5x 准系统，i7-9750H + GTX 1660 Ti）上安装
Ubuntu 后遇到两个问题：

| 问题 | 症状 | 根因 |
|---|---|---|
| 风扇不转 | CPU 83°C / GPU 76°C 时双风扇仍停留在最低占空比 30%；系统里完全看不到风扇转速（无 hwmon fan 传感器），各种风扇工具全部失效 | 这代 Clevo BIOS 的 EC 自动风扇曲线过于迟钝，且不向系统上报转速。风扇硬件和链路本身是好的 |
| RGB 键盘灯失控 | 系统里没有任何键盘背光接口；装上驱动后 Fn 亮度键又没反应 | ACPI 设备 `CLV0001` 没有驱动绑定（驱动白名单不认 Hasee 的 DMI 字符串）；`rgb:kbd_backlight` 是新式 LED 命名，GNOME/UPower 不处理它的亮度键事件 |

风扇守护进程的实测效果（同一台机器）：空载 CPU 从 63–65°C 降到 46–49°C；
纯 CPU 满载从"持续爬升逼近 89°C"变为"71°C 平台稳住"。

### 已验证机型

| 项目 | 内容 |
|---|---|
| 整机 | 神舟战神 Z7-CT7NT（Clevo NH5x_7xRCx 准系统，Insyde BIOS 1.07.08） |
| CPU / GPU | Intel i7-9750H / NVIDIA GTX 1660 Ti Mobile |
| 系统 | Ubuntu 26.04 LTS（内核 7.0.0-48-generic），Secure Boot 关闭 |
| ACPI 设备 | `CLV0001`（`_DSM` UUID `93f224e4-fbdc-4bbf-add6-db71bdc0afad`） |

同模具的神舟机型（**Z7-CT7NA、Z7-CT5NA、Z7-CT7VT、Z7M-CT7NA** 等，DMI 板号同为
`NH5x_7xRCx`）理论上直接适用。其他 Clevo 准系统贴牌机（Insyde BIOS、存在
`CLV0001` 设备）也可尝试——安装脚本会按你本机实际 DMI 自动修改驱动白名单。

### 快速安装

```bash
git clone https://github.com/chenyqmy/clevo-fan-keyboard-fix.git
cd clevo-fan-keyboard-fix
sudo bash install.sh        # 全部安装（键盘 + 风扇）
# 也可只装一部分：sudo bash install.sh keyboard   或   sudo bash install.sh fan
```

- 需要 Secure Boot **关闭**（内核模块未签名）。
- 安装脚本会自动装依赖（dkms、内核头文件、gcc），构建驱动并设为 DKMS（升内核自动重编），
  然后启动两个 systemd 服务。装完即生效，无需重启。
- 详细说明、调参、卸载、排错见 **[docs/INSTALL.md](docs/INSTALL.md)**。

### 装完怎么用

```bash
# 键盘灯（单区 RGB，颜色即时生效）
sudo kbdcolor ff8800          # 橙色
sudo kbdcolor 00a0ff          # 蓝色
sudo kbdcolor off             # 关灯
sudo kbdcolor bright 128      # 亮度 0-255

# Fn 快捷键
#   Fn + 颜色循环键      → 换色（驱动直接处理，开箱即用）
#   Fn + 亮度 +/-/开关   → kbd-bright-daemon 服务处理

# 风扇：装完自动接管，无感运行
systemctl status clevo-fancontrol      # 看状态
journalctl -u clevo-fancontrol -f      # 实时温度/占空比日志
sudo clevo_fan_ctl info                # 手动查看 EC 温度与风扇占空比
```

### 目录结构

```
├── install.sh                    # 一键安装入口（keyboard / fan / all）
├── keyboard/
│   ├── install-keyboard.sh       # 驱动构建 + DMI 自动补丁 + DKMS + Fn 亮度守护进程
│   ├── tuxedo-keyboard/          # 上游原版驱动源码 v3.2.10（GPL-3.0）
│   ├── kbdcolor                  # 改色小工具（自动先开亮度）
│   ├── kbd-bright-daemon.py      # Fn 亮度键守护进程
│   └── kbd-bright.service
├── fan/
│   ├── install-fan.sh            # 风扇守护进程一键安装
│   ├── clevo_fan_control.py      # 守护进程本体（风扇曲线在这里调）
│   ├── clevo_fan_ctl.c           # 底层 EC ioctl 小工具（自包含，可独立编译）
│   └── clevo-fancontrol.service
└── docs/
    ├── INSTALL.md                # 详细使用说明（安装/调参/卸载/排错）
    ├── fan-fix-notes.md          # 风扇问题原始排查记录（根因分析、EC 接口速查）
    └── keyboard-notes.md         # 键盘背光原始排查记录（ACPI 码表、踩坑记）
```

### 已知限制

- 需要 Secure Boot 关闭，或自行给模块签名。
- 这代 BIOS 不上报风扇转速（RPM），只能通过占空比 + 温度判断风扇状态，属固件设计。
- 自定义静态颜色不持久：驱动每次加载默认白色。开机固定颜色可加一个开机服务执行
  `kbdcolor`，见 docs/INSTALL.md。
- 长期高温的老机器建议顺手清灰换硅脂——软件只能让风扇该转就转，救不了老化热阻。

### 卸载

```bash
# 风扇
sudo systemctl disable --now clevo-fancontrol
sudo rm -f /etc/systemd/system/clevo-fancontrol.service /usr/local/bin/clevo_fan_control.py /usr/local/bin/clevo_fan_ctl
sudo systemctl daemon-reload

# 键盘（卸载后重启）
sudo systemctl disable --now kbd-bright.service
sudo rm -f /usr/local/bin/kbd-bright-daemon.py /usr/local/bin/kbdcolor /etc/systemd/system/kbd-bright.service
cd keyboard/tuxedo-keyboard && sudo make dkmsremove
sudo rm -f /etc/modules-load.d/tuxedo.conf
```

### 致谢与许可

- 键盘驱动 vendored 自 [wessel-novacustom/clevo-keyboard](https://github.com/wessel-novacustom/clevo-keyboard)
  （原 TUXEDO Computers `tuxedo-keyboard`），原样收录、仅由安装脚本按机型修改 DMI 白名单。
- 风扇控制通过同一驱动提供的 `/dev/tuxedo_io` 接口完成。
- 本仓库整体以 **GPL-3.0** 发布（见 [LICENSE](LICENSE)）。

---

## English

### What's inside

**Fan fix** — on this generation of Clevo machines the embedded controller's
automatic fan curve keeps both fans at minimum duty (76/255 ≈ 30%) even at
83 °C CPU / 76 °C GPU, and the BIOS reports no fan RPM to Linux (there is no
hwmon fan sensor at all). `clevo_fan_control.py` is a root systemd daemon that
every 5 s reads CPU/GPU temps through the `tuxedo_io` driver and sets both fan
duties along an earlier, linear temperature→duty curve: ramps up immediately,
ramps down slowly (no noise hunting), forces full speed on repeated read/write
errors, and returns the fans to EC automatic control when the service stops.

**Keyboard fix** — the RGB backlight is driven by ACPI device `CLV0001`
(`_DSM`, UUID `93f224e4-fbdc-4bbf-add6-db71bdc0afad`), which ships without a
driver because the stock driver's DMI whitelist doesn't match reseller
machines (Hasee reports `sys_vendor="HASEE Computer"`). This repo vendors the
upstream `tuxedo-keyboard` 3.2.10 source **unmodified** and patches the DMI
whitelist at install time from your machine's live DMI strings, so it adapts
to any similar Clevo barebone. A second small daemon (`kbd-bright-daemon.py`)
translates the Fn brightness keys into LED brightness writes, because desktops
don't handle the new `rgb:kbd_backlight` LED name.

### Tested on

Hasee Z7-CT7NT (Clevo NH5x_7xRCx barebone, i7-9750H + GTX 1660 Ti), Ubuntu
26.04 LTS, kernel 7.0.0-48-generic. Sibling models sharing the mold
(Z7-CT7NA / CT5NA / CT7VT …) should work as-is.

### Quick start

```bash
git clone https://github.com/chenyqmy/clevo-fan-keyboard-fix.git
cd clevo-fan-keyboard-fix
sudo bash install.sh          # installs keyboard + fan fixes
sudo kbdcolor ff8800          # orange backlight
```

Secure Boot must be **off** (unsigned modules). Details, tuning and
troubleshooting: [docs/INSTALL.md](docs/INSTALL.md).

### License

GPL-3.0 — keyboard driver vendored from
[wessel-novacustom/clevo-keyboard](https://github.com/wessel-novacustom/clevo-keyboard).
