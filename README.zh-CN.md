# clevo-fan-keyboard-fix

**[English](README.md) | 简体中文**

面向神舟 / 蓝天（Clevo）游戏本（NH5x 准系统）的 Linux 修复集合：

1. **风扇控制** —— 用户态守护进程，让风扇真正该转就转（原机 EC 自动曲线
   过于迟钝，高温也不升速），异常时全速兜底，退出时干净交还 EC。
2. **RGB 键盘背光** —— 让背光在 Linux 下可控（`clevo_acpi` 驱动绑定 ACPI
   设备 `CLV0001`），并让 **Fn 亮度键** 生效。

---

## 背景

在 **神舟战神 Z7-CT7NT**（蓝天 Clevo NH5x 准系统，i7-9750H + GTX 1660 Ti）上安装
Ubuntu 后遇到两个问题：

| 问题 | 症状 | 根因 |
|---|---|---|
| 风扇不转 | CPU 83°C / GPU 76°C 时双风扇仍停留在最低占空比 30%；系统里完全看不到风扇转速（无 hwmon fan 传感器），各种风扇工具全部失效 | 这代 Clevo BIOS 的 EC 自动风扇曲线过于迟钝，且不向系统上报转速。风扇硬件和链路本身是好的 |
| RGB 键盘灯失控 | 系统里没有任何键盘背光接口；装上驱动后 Fn 亮度键又没反应 | ACPI 设备 `CLV0001` 没有驱动绑定（驱动白名单不认 Hasee 的 DMI 字符串）；`rgb:kbd_backlight` 是新式 LED 命名，GNOME/UPower 不处理它的亮度键事件 |

风扇守护进程的实测效果（同一台机器）：空载 CPU 从 63–65°C 降到 46–49°C；
纯 CPU 满载从"持续爬升逼近 89°C"变为"71°C 平台稳住"。

## 已验证机型

| 项目 | 内容 |
|---|---|
| 整机 | 神舟战神 Z7-CT7NT（Clevo NH5x_7xRCx 准系统，Insyde BIOS 1.07.08） |
| CPU / GPU | Intel i7-9750H / NVIDIA GTX 1660 Ti Mobile |
| 系统 | Ubuntu 26.04 LTS（内核 7.0.0-48-generic），Secure Boot 关闭 |
| ACPI 设备 | `CLV0001`（`_DSM` UUID `93f224e4-fbdc-4bbf-add6-db71bdc0afad`） |

同模具的神舟机型（**Z7-CT7NA、Z7-CT5NA、Z7-CT7VT、Z7M-CT7NA** 等，DMI 板号同为
`NH5x_7xRCx`）理论上直接适用。其他 Clevo 准系统贴牌机（Insyde BIOS、存在
`CLV0001` 设备）也可尝试——安装脚本会按你本机实际 DMI 自动修改驱动白名单。

## 发行版支持

代码本身（内核模块、守护进程、工具）与发行版无关——驱动在本机 2026 年的
7.0 内核上构建通过，用户态部分只需要 Python 3 和 systemd。发行版之间的差异
只在软件包安装环节，安装脚本已做适配：

| 状态 | 发行版 |
|---|---|
| ✅ 已验证 | Ubuntu 26.04（Debian 系表现应一致） |
| 🟡 脚本已覆盖、未实测 | Fedora、Arch、openSUSE（apt/dnf/pacman/zypper 分支齐全） |
| ❌ 脚本不覆盖 | 非 systemd 发行版（服务依赖 systemd）；NixOS/Gentoo 需手动配置（`make` 构建驱动后 `sudo make dkmsinstall` 或 `make install`，守护进程自行托管） |

通用要求：dkms、gcc/make、当前内核的头文件；Secure Boot 关闭（或自行签名模块）。

## 快速安装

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

## 装完怎么用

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

## 目录结构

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

## 工作原理

**风扇** —— root 的 systemd 守护进程每 5 秒通过 `tuxedo_io` 驱动读取
CPU/GPU 温度（EC FANINFO 寄存器 + `coretemp` 封装温度），按线性
温度→占空比曲线同时驱动双风扇：升速立即、降速缓行（避免风扇忽响忽停）、
连续出错时全速兜底、服务停止时把风扇交还 EC 自动模式。曲线就是
`fan/clevo_fan_control.py` 顶部的 `CURVE` 列表，改完重启服务即可生效。

**键盘** —— 背光由 ACPI 设备 `CLV0001` 经 `_DSM` 调用控制。本仓库原样收录
上游 `tuxedo-keyboard` 3.2.10 源码；安装时用你机器的实际 DMI 字符串自动
修改 `tuxedo_keyboard.c` 的白名单——这正是贴牌机（原版白名单只认
`Notebook` 等少数字符串，Hasee 上报 `HASEE Computer`）能用的关键。
`kbd-bright-daemon.py` 监听驱动的输入设备，把 Fn 亮度键翻译成 LED 亮度写入。

## 已知限制

- 需要 Secure Boot 关闭，或自行给模块签名。
- 这代 BIOS 不上报风扇转速（RPM），只能通过占空比 + 温度判断风扇状态，属固件设计。
- 自定义静态颜色不持久：驱动每次加载默认白色。开机固定颜色可加一个开机服务执行
  `kbdcolor`，见 docs/INSTALL.md §4.4。
- 旧教程的 `options tuxedo_keyboard color=WHITE` 会被本版驱动忽略（只支持 `kbd_backlight_mode`）。
- 长期高温的老机器建议顺手清灰换硅脂——软件只能让风扇该转就转，救不了老化热阻。

## 卸载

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

## 致谢与许可

- 键盘驱动 vendored 自 [wessel-novacustom/clevo-keyboard](https://github.com/wessel-novacustom/clevo-keyboard)
  （原 TUXEDO Computers `tuxedo-keyboard` 的非 TUXEDO 硬件兼容分支），
  原样收录、仅由安装脚本按机型修改 DMI 白名单。
- 风扇控制通过同一驱动提供的 `/dev/tuxedo_io` 接口完成。
- 本仓库整体以 **GPL-3.0** 发布（见 [LICENSE](LICENSE)）。
