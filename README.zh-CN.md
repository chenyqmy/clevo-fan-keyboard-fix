# clevo-fan-keyboard-fix

**[English](README.md) | 简体中文**

面向神舟 / 蓝天（Clevo）游戏本（NH5x 准系统）的 Linux 修复集合：

1. **风扇控制** —— 用户态守护进程，让风扇真正该转就转（原机 EC 自动曲线
   过于迟钝，高温也不升速），异常时全速兜底，退出时干净交还 EC。
2. **RGB 键盘背光** —— 让背光在 Linux 下可控（`clevo_acpi` 驱动绑定 ACPI
   设备 `CLV0001`）。之后 **Fn 亮度键** 在 GNOME 上开箱即用；没有这种支持的
   桌面由一个可选的小守护进程补上。

---

## 背景

在 **神舟战神 Z7-CT7NT**（蓝天 Clevo NH5x 准系统，i7-9750H + GTX 1660 Ti）上安装
Ubuntu 后遇到两个问题：

| 问题 | 症状 | 根因 |
|---|---|---|
| 风扇不转 | CPU 83°C / GPU 76°C 时双风扇仍停留在最低占空比 30%；系统里完全看不到风扇转速（无 hwmon fan 传感器），各种风扇工具全部失效 | 这代 Clevo BIOS 的 EC 自动风扇曲线过于迟钝，且不向系统上报转速。风扇硬件和链路本身是好的 |
| RGB 键盘灯失控 | 系统里没有任何键盘背光接口；装上驱动后 Fn 亮度键又没反应 | Ubuntu 没有为 ACPI 设备 `CLV0001` 配驱动，系统根本没有通道能跟背光对话；而驱动如果是在开机之后才装上的，Fn 亮度键会像失灵了一样——GNOME 管键盘亮度靠的系统服务 UPower，只在它自己启动时识别键盘 LED |

风扇守护进程的实测效果（同一台机器）：空载 CPU 从 63–65°C 降到 46–49°C；
纯 CPU 满载从"持续爬升逼近 89°C"变为"71°C 平台稳住"。

2026-12-16 用当前代码复测：从 63°C 起跑 12 线程满载，温度稳定在 75–78°C（占空比
5 秒内跟上），停载后占空比每轮最多降 20。

## 已验证机型

| 项目 | 内容 |
|---|---|
| 整机 | 神舟战神 Z7-CT7NT（Clevo NH5x_7xRCx 准系统，Insyde BIOS 1.07.08） |
| CPU / GPU | Intel i7-9750H / NVIDIA GTX 1660 Ti Mobile |
| 系统 | Ubuntu 26.04 LTS（内核 7.0.0-48-generic），Secure Boot 关闭 |
| ACPI 设备 | `CLV0001`（`_DSM` UUID `93f224e4-fbdc-4bbf-add6-db71bdc0afad`） |

同模具的神舟机型（**Z7-CT7NA、Z7-CT5NA、Z7-CT7VT、Z7M-CT7NA** 等，DMI 板号同为
`NH5x_7xRCx`）理论上直接适用。其他 Clevo 准系统贴牌机（Insyde BIOS、存在
`CLV0001` 设备）也可尝试——上游驱动**原样安装、不打补丁**，它自带的白名单本来就
认这一类机器（原因见下文“工作原理”；极少数机器若 `modprobe` 报 `No such device`，
见使用说明的排错一节）。

## 快速安装

```bash
git clone https://github.com/chenyqmy/clevo-fan-keyboard-fix.git
cd clevo-fan-keyboard-fix
sudo bash install.sh        # 全部安装（键盘 + 风扇）
# 也可只装一部分：sudo bash install.sh keyboard   或   sudo bash install.sh fan
```

- 需要 Secure Boot **关闭**（内核模块未签名）。
- 安装脚本会自动装依赖（dkms、内核头文件、gcc），构建驱动并设为 DKMS（升内核自动重编），
  然后启动两个 systemd 服务。编译在临时副本里进行，**不会改动你 clone 下来的目录**；
  脚本会先确认模块真的加载成功才算安装完成。
- 装完即生效，无需重启。重复安装是安全的（比如 `git pull` 之后）：会重新构建，
  只有模块确实变了才重新加载，然后重启服务。
- GNOME 下 **Fn 亮度键立刻可用**：安装脚本会重启 UPower，让桌面马上认出键盘灯
  （有屏幕指示条和控制中心滑块）。可选的 Fn 键守护进程在 GNOME 下不启用。
- 详细说明、调参、卸载、排错见 **[docs/INSTALL.md](docs/INSTALL.md)**。

## 装完怎么用

```bash
# 键盘灯（单区 RGB，颜色即时生效）
sudo kbdcolor ff8800          # 橙色
sudo kbdcolor 00a0ff          # 蓝色
sudo kbdcolor off             # 关灯（保留颜色，Fn 键可再打开）
sudo kbdcolor bright 128      # 亮度 0-255

# Fn 快捷键
#   Fn + 颜色循环键      → 换色（驱动直接处理，开箱即用）
#   Fn + 亮度 +/-/开关   → 桌面自己处理（GNOME：带屏幕指示条）；
#                         其他桌面：kbd-bright-daemon 服务

# 风扇：装完自动接管，无感运行
systemctl status clevo-fancontrol      # 看状态
journalctl -u clevo-fancontrol -f      # 实时温度/占空比日志
sudo clevo_fan_ctl info                # 手动查看 EC 温度与风扇占空比
sudo clevo_fan_ctl set 255             # 应急：全部风扇全速（手动控制前先停服务）
sudo clevo_fan_ctl auto                # 全部风扇交还 EC（停服务时会自动做）
```

## 目录结构

```
├── install.sh                    # 一键安装入口（keyboard / fan / all）
├── keyboard/
│   ├── install-keyboard.sh       # 临时副本里构建驱动 + DKMS + 加载校验 + Fn 亮度守护进程
│   ├── tuxedo-keyboard/          # 上游原版驱动源码 v3.2.10，原样安装（GPL-3.0）
│   ├── kbdcolor                  # 改色小工具（自动先开亮度）
│   ├── kbd-bright-daemon.py      # 可选的 Fn 亮度键守护进程（给没有原生支持的桌面）
│   └── kbd-bright.service
├── fan/
│   ├── install-fan.sh            # 风扇守护进程一键安装
│   ├── clevo_fan_control.py      # 守护进程本体（风扇曲线在这里调）
│   ├── clevo_fan_ctl.c           # 底层 EC ioctl 小工具（自包含，可独立编译）
│   └── clevo-fancontrol.service
└── docs/
    ├── INSTALL.md                # 详细使用说明（安装/调参/卸载/排错）
    └── reference.md              # 精简技术参考（EC 接口、ACPI 码表、已知坑）
```

## 工作原理

**风扇** —— root 的 systemd 守护进程每 5 秒通过 `tuxedo_io` 驱动读取
CPU/GPU 温度（EC FANINFO 寄存器 + `coretemp` 封装温度），按线性
温度→占空比曲线同时驱动双风扇：升速立即、降速缓行（避免风扇忽响忽停）、
连续出错时全速兜底、服务停止时把风扇交还 EC 自动模式。守护进程启动后第一轮
就写入占空比、立即从 EC 手里接管，之后每 60 秒重申一次；服务单元还带一个
`ExecStopPost` 兜底，即使守护进程被强杀也会把风扇交还 EC。曲线就是
`fan/clevo_fan_control.py` 顶部的 `CURVE` 列表，改完重启服务即可生效。

**键盘** —— 背光由 ACPI 设备 `CLV0001` 经 `_DSM` 调用控制。本仓库原样收录
上游 `tuxedo-keyboard` 3.2.10 源码并**原样安装，不需要打补丁**：驱动自带的
加载检查在这台机器上本来就能通过——白名单各条之间是“或”的关系，其中
`DMI_BOARD_VENDOR = "Notebook"` 正好命中蓝天准系统；另外驱动对一大片 CPU
型号直接跳过 DMI 检查（已在本机用未打补丁的构建实测加载成功）。
`tuxedo_keyboard` 模块负责创建 LED 和输入设备，绑定在 `CLV0001` 上的
`clevo_acpi` 是到 EC 的传输通道。驱动把 Fn 亮度键作为标准输入事件上报，GNOME
通过 UPower 自己就能处理（屏幕指示条、控制中心滑块）。`kbd-bright-daemon.py`
给没有这种支持的桌面做同样的事。安装脚本只在这种情况下启用它——两个同时开，
按一次键亮度会跳两格。

## 验证情况

以下都在参考机型（Z7-CT7NT，内核 7.0.0-48）上于 2026-12-16 实测，方式是先卸载
旧安装、再从干净状态操作：

- **全新安装**：干净状态下 `sudo bash install.sh`——原版驱动构建成功、模块加载、
  LED 接口出现、两个服务 active，clone 目录没有任何被修改或 root 属主的文件。
- **重复安装**：在已运行的状态上再装一次——模块被卸载并重新加载，服务重启，
  配置不重复。
- **风扇**：使用原始曲线时，12 线程满载稳定在 75–78°C（占空比 5 秒内 135→190），
  停载后每轮降幅不超过 20；`systemctl stop` 和 `kill -9` 都会把风扇交还 EC，
  服务回来后首轮即重新接管。当前默认曲线在 80°C 以下整体右移了约 5°C 以降低
  轻载噪音，85°C 以上的安全段不变。
- **键盘**：`kbdcolor` 的设色 / `off` / 调亮度在真实 LED 上往返验证；已安装的
  Fn 键守护进程用合成按键事件驱动实测——亮度加/减/开关、到 255 封顶、按住不放
  的重复事件被忽略、颜色保持不变。
- **桌面集成**：驱动加载后，UPower 导出了键盘背光对象
  （`org.freedesktop.UPower.KbdBacklight`），GNOME 自己就能处理 Fn 键。重载驱动
  会让 UPower 握着失效的旧句柄（写入失败、屏幕指示条消失），所以安装脚本会重启
  UPower，并且在重新构建的模块与正在运行的完全一致时跳过重载。
- **开机流程**（不重启的等价模拟）：卸载全部模块后，由 `systemd-modules-load`
  和 udev 拉起的模块集合与真实开机时完全一致，两个服务随后正常接管。
- **卸载**：按文档步骤卸载后无任何残留。

未测试：其他发行版、开启 Secure Boot（模块签名）、其他 Clevo 机型。

## 已知限制

- 需要 Secure Boot 关闭，或自行给模块签名。
- 桌面自己已经处理 Fn 亮度键时（GNOME 是这样；KDE 按同样方式对待）不要再开
  那个守护进程，否则按一次键亮度会跳两格。
- 这代 BIOS 不上报风扇转速（RPM），只能通过占空比 + 温度判断风扇状态，属固件设计。
- 自定义静态颜色不持久：驱动每次加载默认白色。开机固定颜色可加一个开机服务执行
  `kbdcolor`，见 docs/INSTALL.md §4.4。
- 旧教程的 `options tuxedo_keyboard color=WHITE` 会被本版驱动忽略（只支持 `kbd_backlight_mode`）。
- 长期高温的老机器建议顺手清灰换硅脂——软件只能让风扇该转就转，救不了老化热阻。

## 卸载

```bash
# 风扇（停服务时会自动把风扇交还 EC）
sudo systemctl disable --now clevo-fancontrol
sudo rm -f /etc/systemd/system/clevo-fancontrol.service /usr/local/bin/clevo_fan_control.py /usr/local/bin/clevo_fan_ctl

# 键盘（卸载后重启，或按使用说明用 rmmod 立即卸载）
sudo systemctl disable --now kbd-bright.service
sudo rm -f /usr/local/bin/kbd-bright-daemon.py /usr/local/bin/kbdcolor \
           /etc/systemd/system/kbd-bright.service /etc/systemd/system/kbd-color.service \
           /etc/modprobe.d/tuxedo_keyboard.conf
cd keyboard/tuxedo-keyboard && sudo make dkmsremove
sudo rm -f /etc/modules-load.d/tuxedo.conf
sudo systemctl daemon-reload
```

## 致谢与许可

- 键盘驱动 vendored 自 [wessel-novacustom/clevo-keyboard](https://github.com/wessel-novacustom/clevo-keyboard)
  （原 TUXEDO Computers `tuxedo-keyboard` 的非 TUXEDO 硬件兼容分支），
  对应上游提交 `a74104c01459`，原样收录。`kbdcolor` 改自同一项目的同名小工具。
- 风扇控制通过同一驱动提供的 `/dev/tuxedo_io` 接口完成。
- 本仓库整体以 **GPL-3.0-or-later** 发布（见 [LICENSE](LICENSE)）。
