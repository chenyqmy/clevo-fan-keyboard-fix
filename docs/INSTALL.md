# 使用说明（安装 / 调参 / 卸载 / 排错）

> 适用机型：神舟战神 Z7-CT7NT 及同模具机型（Clevo NH5x_7xRCx 准系统：
> Z7-CT7NA / Z7-CT5NA / Z7-CT7VT / Z7M-CT7NA 等）；其他带 `CLV0001` ACPI 设备的
> Clevo 贴牌机可尝试。
>
> 在 Ubuntu 26.04 LTS（内核 7.0.0-48-generic）上验证通过，Debian 系发行版均应可用。

---

## 1. 先确认你的机器适用（可选，1 分钟）

```bash
# ① 主板型号应是 NH5x_7xRCx 系列（Clevo 准系统）
cat /sys/class/dmi/id/board_name

# ② 应能看到 Clevo 专用 ACPI 设备 CLV0001（背光和风扇的控制通道）
ls /sys/devices/platform/ | grep CLV000

# ③ 风扇问题机型：hwmon 里没有任何风扇（fan*_input/pwm*）
grep -R . /sys/class/hwmon/*/name 2>/dev/null
ls /sys/class/hwmon/hwmon*/fan*_input 2>/dev/null || echo "no fan sensor (expected on this EC)"
```

①② 满足即可用键盘修复；③ 成立则风扇修复对你有意义。

---

## 2. 安装前准备

| 项目 | 要求 |
|---|---|
| 系统 | Linux（Debian/Ubuntu 最省事；其他发行版需自备 dkms/gcc/make/内核头文件） |
| Secure Boot | **必须关闭**。内核模块未签名，开启时无法加载（BIOS 里关；确有需要签名加载见 §9 FAQ） |
| 网络 | 安装时联网装依赖（dkms、build-essential、内核头文件；lm-sensors 可选） |
| 权限 | sudo |

---

## 3. 一键安装（推荐）

```bash
git clone https://github.com/chenyqmy/clevo-fan-keyboard-fix.git
cd clevo-fan-keyboard-fix
sudo bash install.sh
```

`install.sh` 依次做两件事（也可分开执行）：

```bash
sudo bash install.sh keyboard   # ① 键盘背光驱动 + Fn 亮度键
sudo bash install.sh fan        # ② 风扇守护进程（依赖 ① 提供的 /dev/tuxedo_io）
```

装完即生效，**无需重启**（模块已加载、服务已启动）。

keyboard 部分脚本实际执行的动作：

1. 检测 Secure Boot（开启则警告并询问是否继续）；
2. 安装依赖 `dkms`、`build-essential`、`linux-headers-$(uname -r)`；
3. 把驱动源码复制到临时目录，在那里构建 5 个内核模块（`clevo_acpi`、
   `clevo_wmi`、`tuxedo_keyboard`、`tuxedo_io`、`uniwill_wmi`）——**你 clone
   下来的目录不会被改动**。驱动源码原样使用、不打补丁：它自带的白名单本来就
   认这台机器（原因见 README 的工作原理一节）；
4. 通过 DKMS 安装（**升内核后自动重编**）；如果旧内核上已经装过同版本，会一并
   重建，不会因为重装而丢失；
5. 写 `/etc/modules-load.d/tuxedo.conf`（开机自动加载 `tuxedo_keyboard` +
   `clevo_acpi`）并立即 `modprobe`，然后**确认模块真的加载了、LED 接口真的
   出现了**——没有就报错退出并给出排查提示，不会假装成功；接着重启 UPower，
   让 GNOME/KDE 立刻认出键盘灯（它们的键盘亮度靠 UPower，而 UPower 只在启动时
   识别键盘 LED）；
6. 安装 `kbdcolor` 工具和 Fn 亮度键守护进程 `kbd-bright.service`。守护进程只在
   检测不到 GNOME/KDE 时才启用——这两种桌面自己会处理 Fn 亮度键（有屏幕指示条
   和控制中心滑块），再开守护进程会变成按一次跳两格。

fan 部分脚本实际执行的动作：在临时目录编译自包含的 `clevo_fan_ctl` 小工具 →
检查 `/dev/tuxedo_io` 存在 → 安装守护进程与 systemd 服务、设为开机自启并
（重新）启动 → 装 `lm-sensors`（可选）。

**重复安装是安全的**：`git pull` 之后直接再跑一次 `sudo bash install.sh`，
脚本会重新构建；只有模块确实变了才重新加载（没变就保留正在运行的，键盘灯不会
被打断），然后重启服务，不会产生重复配置。

---

## 4. 键盘背光：日常使用

### 4.1 命令行改色 / 亮度

```bash
LED=/sys/class/leds/rgb:kbd_backlight

# 原生接口（注意：必须先开亮度再写颜色，驱动默认亮度为 0！）
echo 255 | sudo tee $LED/brightness
echo 255 136 0 | sudo tee $LED/multi_intensity   # R G B，各 0-255

# 或者用 kbdcolor（自动处理亮度坑）
sudo kbdcolor ff8800        # 颜色，6 位十六进制 RRGGBB
sudo kbdcolor off           # 关灯（保留颜色，Fn 亮度键可再打开）
sudo kbdcolor bright 128    # 仅调亮度
```

示例色：红 `ff0000` 绿 `00ff00` 蓝 `0000ff` 白 `ffffff` 橙 `ff8800` 蓝 `00a0ff`。

### 4.2 Fn 快捷键

| 物理键 | 行为 | 谁处理 |
|---|---|---|
| Fn + 颜色循环键 | 换色 | 内核驱动直接处理，开箱即用 |
| Fn + 亮度 + / − | 增减亮度，屏幕上有指示条 | GNOME / KDE 自己处理（经 UPower）；其他桌面由 `kbd-bright.service` 处理（步长 32） |
| Fn + 背光开关 | 亮/灭切换 | 同上 |

> 关于 Fn 亮度键：驱动只把亮度键翻译成标准 `KEY_KBDILLUM*` 输入事件，交给桌面
> 处理。GNOME 和 KDE 通过系统服务 UPower 自己就能处理。装完驱动后按键没反应，
> 通常是因为 UPower 只在启动时识别键盘 LED——安装脚本会重启 UPower。守护进程
> 只是给没有原生支持的桌面准备的可选项；在 GNOME 上同时开两个，按一次会跳两格。

调整步长：`sudo systemctl edit kbd-bright.service` 加一行
`Environment=KBD_STEP=16`（默认 32）。

### 4.3 开机默认灯光模式

```bash
echo "options tuxedo_keyboard kbd_backlight_mode=1" | sudo tee /etc/modprobe.d/tuxedo_keyboard.conf
sudo reboot   # 模块参数，重启生效
```

| 值 | 模式 |
|---|---|
| 0 | CUSTOM（静态颜色，**默认**） |
| 1 | BREATHE（呼吸） |
| 2 | CYCLE（循环） |
| 3 | DANCE |
| 4 | FLASH |
| 5 | RANDOM_COLOR |
| 6 | TEMPO |
| 7 | WAVE（波浪） |

⚠️ 本版驱动**没有 `color=` 参数**（网上旧教程的
`options tuxedo_keyboard color=WHITE` 会被内核忽略）。

### 4.4 开机固定某个颜色（可选）

驱动每次加载会把静态颜色重置为白色。想开机就是橙色，加一个 oneshot 服务：

```bash
sudo tee /etc/systemd/system/kbd-color.service >/dev/null <<'EOF'
[Unit]
Description=Set keyboard backlight color at boot
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/kbdcolor ff8800

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload && sudo systemctl enable kbd-color.service
```

---

## 5. 风扇：日常使用与调参

### 5.1 工作方式

守护进程 `clevo-fancontrol.service`（root）每 5 秒：

1. 通过 `/dev/tuxedo_io` 读 EC 的 CPU / GPU 温度，加上 `coretemp` 封装温度；
2. 取最大值查曲线得到目标占空比（0–255），双风扇设同一值；
3. **升速立即、降速每轮最多降 20**（避免临界温度附近风扇忽响忽停）；
   首轮就读取并写入一次（立即从 EC 手里接管），之后每约 60 秒重申一次占空比；
4. 连续 2 次读数/写入失败 → 两路风扇**全速兜底**并记日志；
5. 服务停止时向 EC 发恢复自动命令（掩码 `0x0F`），风扇交还 EC；即使守护
   进程被强杀，systemd 也会执行兜底命令完成这一步。

### 5.2 默认风扇曲线

| 温度 °C | ≤45 | 50 | 55 | 60 | 65 | 70 | 75 | 80 | 85 | 90 |
|---|---|---|---|---|---|---|---|---|---|---|
| 占空比 | 76 (30%) | 84 | 96 | 115 | 140 | 165 | 190 | 215 | 235 | 255 (100%) |

调参：编辑 `/usr/local/bin/clevo_fan_control.py` 里的 `CURVE` 后重启服务：

```bash
sudo nano /usr/local/bin/clevo_fan_control.py
sudo systemctl restart clevo-fancontrol
journalctl -u clevo-fancontrol -f     # 观察是否按新曲线动作
```

两条原则：**最低点不要低于 76**（EC 空载档，再低风扇可能停转）；**90°C 必须是
255**。长时间重载仍超 85°C 就把 70–85 段整体上调，或考虑清灰换硅脂。

### 5.3 常用命令

```bash
systemctl status clevo-fancontrol       # 状态（active=守护中）
systemctl is-enabled clevo-fancontrol   # enabled=开机自启
journalctl -u clevo-fancontrol -f       # 实时日志（温度+占空比）
sensors                                 # 温度总览（无风扇 RPM 栏位，属 EC 设计）
sudo clevo_fan_ctl info                 # 手动读 EC：FANINFO1/2 的 byte0=占空比，byte2=CPU/GPU 温度

# 应急手动控制（平时由守护进程负责；手动控制前先停服务）
sudo clevo_fan_ctl set 255              # 全部风扇全速（占空比 0-255，所有风扇同值）
sudo clevo_fan_ctl auto                 # 全部风扇恢复 EC 自动
sudo clevo_fan_ctl autox 0x1            # 只让 1 号风扇恢复自动（掩码 bit0..3 对应 fan1..4）
# 低于 76 的占空比会被拒绝（风扇可能停转），确实要试加 -f；setraw 0x...... 是原始打包值写法
# 注意：掩码 0 是空操作（这代 BIOS 的坑），所以恢复自动不要用 autox 0
```

停止服务（`sudo systemctl stop clevo-fancontrol`）会自动恢复 EC 自动模式；
若进程被 SIGKILL 强杀则不会恢复，重启电脑后 EC 会自行恢复。

---

## 6. 安装后验证清单

```bash
# 键盘
lsmod | grep -E 'clevo_acpi|tuxedo_keyboard'          # 两个模块都在
ls /sys/class/leds/ | grep kbd                        # rgb:kbd_backlight 存在
sudo kbdcolor ff8800                                  # 变橙色
# GNOME / KDE：按 Fn 亮度键应出现屏幕指示条；控制中心应有键盘亮度滑块

# 风扇
systemctl is-active clevo-fancontrol                  # active
journalctl -u clevo-fancontrol -n 3              # 应有 duty 76->… 的接管记录，没有 error 行
ls -l /dev/tuxedo_io                                  # 设备存在
sudo clevo_fan_ctl info                               # byte0 占空比随负载变化
# 满载测试：跑一会儿压测软件，听风扇升速、看日志占空比爬升
```

---

## 7. 卸载与回滚

```bash
# —— 风扇部分 ——
sudo systemctl stop clevo-fancontrol        # 停止时自动恢复 EC 自动
sudo systemctl disable clevo-fancontrol
sudo rm -f /etc/systemd/system/clevo-fancontrol.service \
           /usr/local/bin/clevo_fan_control.py \
           /usr/local/bin/clevo_fan_ctl
sudo systemctl daemon-reload
# lm-sensors 可保留；/etc/modules-load.d/tuxedo.conf 里的 tuxedo_io 行可手动删

# —— 键盘部分 ——
sudo systemctl disable --now kbd-bright.service
sudo rm -f /usr/local/bin/kbd-bright-daemon.py /usr/local/bin/kbdcolor \
           /etc/systemd/system/kbd-bright.service /etc/systemd/system/kbd-color.service
sudo rm -f /etc/modprobe.d/tuxedo_keyboard.conf
cd keyboard/tuxedo-keyboard
sudo make dkmsremove                        # 卸载 DKMS 模块
sudo rm -f /etc/modules-load.d/tuxedo.conf
sudo reboot                                  # 回到原生状态（背光失控、EC 管风扇）
# 不想重启：模块文件已删除时 modprobe -r 会报 not found，要用 rmmod 按依赖倒序卸载
sudo rmmod clevo_acpi clevo_wmi uniwill_wmi tuxedo_io tuxedo_keyboard 2>/dev/null
```

---

## 8. 故障排查

| 现象 | 处理 |
|---|---|
| 安装时报 `/dev/tuxedo_io not found` | 键盘部分没装或没加载成功。先装 keyboard 部分：`sudo bash install.sh keyboard`；仍不行看下一条 |
| 安装脚本报 `module tuxedo_keyboard did not load: ... No such device` | 这台机器不在驱动自带的 DMI/CPU 白名单里（本机型实测不会遇到）。手动处理：编辑 `/usr/src/tuxedo-keyboard-3.2.10/src/tuxedo_keyboard.c` 末尾的 DMI 表，把三条改成你机器 `/sys/class/dmi/id/` 下 `sys_vendor`、`board_vendor`、`chassis_vendor` 的值（去掉末尾空格），然后 `sudo dkms remove -m tuxedo-keyboard -v 3.2.10 --all && sudo dkms install -m tuxedo-keyboard -v 3.2.10` |
| 模块加载失败 / 无 LED 接口 | ① Secure Boot 没关（`mokutil --sb-state`）② 内核头文件没装（`sudo apt install linux-headers-$(uname -r)`）③ 手动试 `sudo modprobe clevo_acpi` 看报错（`journalctl -k -b` 里搜 tuxedo / clevo） |
| 风扇日志报 `no Clevo interface active` 或 `no valid temperature source` | 驱动模块没加载全：确认 `lsmod \| grep -E 'clevo_acpi\|tuxedo_io'`，缺了就 `sudo modprobe clevo_acpi tuxedo_io`；仍不行重跑 `sudo bash install.sh keyboard` |
| 升级到仓库最新版 | `cd clevo-fan-keyboard-fix && git pull && sudo bash install.sh`（重复安装安全） |
| 升级内核后背光失效 | DKMS 应自动重编；异常时 `dkms status`、`sudo dkms autoinstall`，或重跑 `sudo bash install.sh keyboard` |
| 模块已加载但写了颜色不亮 | 亮度默认是 0：`echo 255 \| sudo tee /sys/class/leds/rgb:kbd_backlight/brightness`，或直接 `sudo kbdcolor 颜色`（自动开亮度） |
| GNOME / KDE：按 Fn 亮度键没反应，或屏幕指示条、控制中心的键盘亮度滑块不见了 | 多半是 UPower 没跟上驱动的加载或重载（驱动是开机后才装的、或刚重载过）：`sudo systemctl restart upower`；仍不行就重跑 `sudo bash install.sh keyboard` |
| 其他桌面：按 Fn 亮度键没反应 | 先试 `sudo systemctl restart upower`（你的桌面可能本来就支持）；需要守护进程就 `sudo systemctl enable --now kbd-bright.service`，再看 `journalctl -u kbd-bright -f` 是否随按键打印亮度变化 |
| 按一次亮度键跳两格 | 桌面和 `kbd-bright.service` 在同时处理：`sudo systemctl disable --now kbd-bright.service`，留给桌面处理 |
| 风扇服务没起来 | `systemctl status clevo-fancontrol` + `journalctl -u clevo-fancontrol -n 50`；确认 `/dev/tuxedo_io` 存在（不存在时守护进程会连续报错并全速兜底） |
| 手动 `clevo_fan_ctl` 报 Permission denied | 该设备 root-only，加 `sudo` 运行即可 |
| 温度仍高、风扇已全速 | 物理保养：清灰、换硅脂、垫高后部；再检查是否有别的程序同时在写风扇 |
| 想恢复 EC 自动 | `sudo systemctl stop clevo-fancontrol`（自动交还），或手动 `sudo clevo_fan_ctl auto` |

---

## 9. FAQ

**Q: Secure Boot 能开着用吗？**
模块未签名加载不了。两条路：BIOS 里关掉 Secure Boot（最简单）；或自建 MOK
证书给模块签名（搜索"dkms secure boot mok sign"，步骤较繁琐，本文不展开）。

**Q: GNOME 下还需要 `kbd-bright` 守护进程吗？**
不需要。GNOME 自己通过 UPower 处理 Fn 亮度键，还有屏幕指示条和控制中心滑块；
安装脚本因此在 GNOME 下不启用守护进程。它只是给没有原生支持的桌面用的。
**Q: `git clone` 报 GnuTLS / TLS 连接错误？**
网络问题。配置代理（`git config --global http.proxy ...`）或直接从 release
页面下载 zip 解压使用——本仓库自带驱动源码，装驱动不需要再 clone 别的仓库。

**Q: 用 `sudo ./脚本` 时报 `cd: /root/...` 没有目录？**
`sudo` 下 `~` 是 `/root` 不是你的家目录。本仓库的安装脚本全部用脚本自身路径
定位，不受影响；自己改脚本时注意这个坑。

**Q: 风扇转速（RPM）在哪里看？**
看不到。这代 Clevo BIOS 不通过任何接口上报转速，`sensors`、`nvidia-smi`
都没有风扇栏位。判断风扇状态只能看占空比（`sudo clevo_fan_ctl info`）+
温度变化 + 实际声音。

**Q: 颜色红蓝反了？**
固件内部是 BRG 字节序，驱动已做转换，用 `kbdcolor`/`multi_intensity` 写 RGB
即可；只有直接裸调 ACPI `_DSM 0x67` 时才要记得蓝色在高字节（见
docs/keyboard-notes.md 附录）。

**Q: 三区 RGB / 逐键 RGB 的机型能用吗？**
驱动本身支持三区（`multi_index` 会有多组通道）和纯白机型，但本仓库只在单区
RGB（背光类型字节 `0x06`）的 NH5x 机器上验证过。其他类型自行参考
docs/keyboard-notes.md 的 ACPI 码表。

**Q: Windows 下有影响吗？**
本仓库只动 Linux 侧（内核模块 + systemd 服务 + /usr/local 下的几个文件），
不写 BIOS/EC 固件，对 Windows 系统无任何影响。

---

*更多原理与排查细节：[fan-fix-notes.md](fan-fix-notes.md)（风扇根因分析、EC 接口速查）、
[keyboard-notes.md](keyboard-notes.md)（键盘 ACPI 码表、完整踩坑记录）。*
