# 键盘 RGB 背光修复 —— 原始排查记录（ACPI 码表 / 踩坑记）

> 本文记录从"Linux 下键盘背光完全无法控制"到"成功点亮任意颜色"的完整排查
> 过程，以及 Fn 亮度键的修复，面向想了解原理或适配其他机型的用户。日常安装
> 与使用请看 [INSTALL.md](INSTALL.md)。
>
> 机器：**神舟 Hasee `NH5x_7xRCx,RDx`**（蓝天 Clevo 准系统，即战神 Z7-CT7NT
> 等机型的模具）· **Ubuntu 26.04 LTS**

---

> **2026-12-16 更正**：本文是当时的原始排查记录，其中“阶段 5”给驱动打的 DMI 补丁
> 事后实测证明**并不需要**——上游驱动白名单的三条之间是“或”的关系，
> `DMI_BOARD_VENDOR = "Notebook"` 在本机直接命中，而且驱动对本机 CPU 型号直接跳过
> DMI 检查；已用未打补丁的构建实测加载成功。另外：LED 和输入设备是由
> `tuxedo_keyboard` 模块创建的，`clevo_acpi` 只是到 EC 的传输通道；检查绑定关系应看
> `/sys/bus/acpi/drivers/clevo_acpi/`（下面写的 `/sys/devices/platform/CLV0001:00/driver`
> 是另一个同名节点，在那里看不到驱动）。现在的安装脚本原样安装驱动，不再打补丁。
>
> **再一处更正（阶段 8）**：“GNOME/UPower 认不出 `rgb:kbd_backlight`”也是错的。
> GNOME 的 `gsd-power` 通过 UPower 就能处理亮度键（UPower 1.91 导出
> `/org/freedesktop/UPower/KbdBacklight/rgbokbd_backlight`，带屏幕指示条和控制中心
> 滑块）。当时按键没反应，是因为驱动在开机之后才装上，而 UPower 只在启动时识别
> 键盘 LED。所以 `kbd-bright` 守护进程只是给没有原生支持的桌面用的可选项，安装
> 脚本会重启 UPower，并且在 GNOME/KDE 下不启用守护进程（两个同开会抢着调亮度）。

## 0. 结论速览

| 项目 | 结果 |
|---|---|
| 控制通道 | ACPI 设备 **`CLV0001`** 上的 `_DSM` 调用 |
| 使用驱动 | `tuxedo-keyboard` 3.2.10（本仓库 `keyboard/tuxedo-keyboard/`，vendored 自 [wessel-novacustom/clevo-keyboard](https://github.com/wessel-novacustom/clevo-keyboard)） |
| 键盘类型 | **单区 RGB**（整块键盘同一颜色） |
| 最终接口 | `/sys/class/leds/rgb:kbd_backlight/` |
| 颜色写入 | `multi_intensity` = `R G B`（0–255，顺序 red green blue） |
| 亮度写入 | `brightness` = 0–255（**默认 0，必须先开**） |
| 状态 | ✅ 已验证 |

---

## 1. 机器信息

| 项目 | 值 |
|---|---|
| 整机 | Hasee `NH5x_7xRCx,RDx`（Clevo 准系统，BIOS `1.07.08wTHZX4`） |
| 系统 | Ubuntu 26.04 LTS |
| Secure Boot | **关闭**（未签名模块可正常加载） |
| ACPI 控制设备 | `CLV0001`（`/sys/devices/platform/CLV0001:00`） |
| DMI sys vendor | `HASEE Computer` |
| DMI board/chassis vendor | `Notebook` |

---

## 2. 问题现象

- 键盘有 RGB 彩色背光，但在 Linux 下**完全无法调节**。
- 系统里没有 `/sys/class/leds/*kbd*` 之类的背光接口。
- `CLV0001:00` / `CLV0002:00` 两个 ACPI 平台设备存在，但**没有绑定任何驱动**。

---

## 3. 排查过程

### 阶段 1 — 确认硬件与现有接口

```bash
cat /sys/class/dmi/id/sys_vendor /sys/class/dmi/id/board_name   # HASEE Computer / NH5x_7xRCx,RDx
ls /sys/class/leds/                                            # 只有网卡/大小写灯，无键盘背光
lsusb                                                          # 键盘不是独立 USB 设备
ls /sys/devices/platform/ | grep -iE 'clevo|wmi'                # 关键：CLV0001:00  CLV0002:00
```

**结论**：键盘背光走 **ACPI 的 `CLV0001`（Clevo 专用接口）**，不是 USB HID。
当前没有驱动绑定它，所以无控制接口。

### 阶段 2 — 定位控制接口

```bash
cat /sys/devices/platform/CLV0001:00/modalias    # acpi:CLV0001:
ls /sys/bus/wmi/devices/                         # 含 ABBC0F6B/C/D（Clevo WMI 事件/方法 GUID）
```

驱动通过 `CLV0001` 上的 **`_DSM`** 方法通信，UUID：
`93f224e4-fbdc-4bbf-add6-db71bdc0afad`，revision `0`。

### 阶段 3 — 找到驱动

维护中的 **`wessel-novacustom/clevo-keyboard`**（TUXEDO `tuxedo-keyboard` 的
非 TUXEDO 硬件兼容分支，包含 `clevo_acpi`、`clevo_wmi`、`tuxedo_io` 等模块）。
它把 `clevo_acpi` 绑定到 `CLV0001`，创建多色 LED 接口。本仓库已原样收录
v3.2.10 源码（`keyboard/tuxedo-keyboard/`），无需再单独下载。

### 阶段 4 — 官方自动安装脚本的坑（记录保留，现已绕开）

当时直接跑上游 `kb.sh` 失败，两个真正的原因：

| 报错 | 原因 | 性质 |
|---|---|---|
| **`GnuTLS recv error (-110)`** | **访问 GitHub 的 TLS 连接被中断**（网络/代理问题）→ 源码没克隆下来 | **真正的失败点** |
| `cd: /root/clevo-keyboard 没有那个文件` | 脚本用 `sudo` 运行，`~` 变成 `/root`，去 `/root/clevo-keyboard` 找源码 | 次生错误 |
| 后续 `make/sed/modprobe` 失败 | 因为上一步没有源码 | 次生错误 |

> 经验：① `sudo ./脚本` 时脚本里的 `~` 是 `/root`；② 网络受限环境应先把源码
> 拿到手再安装。本仓库的 `install-keyboard.sh` 用脚本自身路径定位、驱动源码
> 随仓库分发，两个坑都已绕开。

### 阶段 5 — 源码构建 + 关键的 DMI 补丁

> 2026-12-16 更正：这个补丁后来实测证明不需要（见文首说明），以下保留当时的记录。

驱动白名单（`tuxedo_keyboard.c` 的 `tuxedo_dmi_string_match[]`）原版只认
`Notebook` / `No Enclosure` 等字符串，与 Hasee 机器不完全相符，需要把
DMI 匹配改成机器实际值：

```bash
# 本仓库安装脚本已自动化这一步（读取本机 /sys/class/dmi/id 并替换）：
sed -i 's/DMI_MATCH(DMI_SYS_VENDOR, .*)/DMI_MATCH(DMI_SYS_VENDOR, "HASEE Computer")/g'   src/tuxedo_keyboard.c
sed -i 's/DMI_MATCH(DMI_BOARD_VENDOR, .*)/DMI_MATCH(DMI_BOARD_VENDOR, "Notebook")/g'      src/tuxedo_keyboard.c
sed -i 's/DMI_MATCH(DMI_CHASSIS_VENDOR, .*)/DMI_MATCH(DMI_CHASSIS_VENDOR, "Notebook")/g'  src/tuxedo_keyboard.c

make clean && make
sudo make dkmsinstall
echo tuxedo_keyboard | sudo tee /etc/modules-load.d/tuxedo.conf
sudo modprobe tuxedo_keyboard
```

编译产物：`clevo_acpi.ko`、`clevo_wmi.ko`、`tuxedo_keyboard.ko`、
`tuxedo_io.ko`、`uniwill_wmi.ko`。

### 阶段 6 — 手动加载 `clevo_acpi`

> 2026-12-16 更正：当时的解释不对。真正原因是 `clevo_acpi` 没有被自动加载（它不在
> `modules-load.d` 里，udev 也不会为开机时已存在的设备重新触发自动加载）；加载一个带
> ACPI 驱动的模块时，内核会立即去匹配已枚举的设备。现在的安装脚本显式 `modprobe clevo_acpi`。

装好后发现：`tuxedo_keyboard` 已加载，但 `clevo_acpi` **没有自动加载**，
`CLV0001` 仍无驱动。原因：`CLV0001` 设备在**开机时早已枚举完毕**，而驱动是
后装的，内核不会因为"新装了驱动"重新触发老设备的探测。

```bash
sudo modprobe clevo_acpi
```

加载后 LED 接口出现：`ls /sys/class/leds/ | grep kbd` → `rgb:kbd_backlight`。
（本仓库安装脚本已把 `clevo_acpi` 一并写入 `modules-load.d` 并立即 modprobe。）

### 阶段 7 — 关键的"亮度坑"

直接写颜色不亮。查内核 `led-class-multicolor.c` 的 `multi_intensity_store()`
发现：写 `multi_intensity` 时用的是**当前亮度**去点亮，而驱动默认亮度为 0
（`CLEVO_KBD_BRIGHTNESS_DEFAULT = 0x00`），所以必须**先开亮度再上颜色**：

```bash
echo 255 | sudo tee /sys/class/leds/rgb:kbd_backlight/brightness
echo 255 0 0 | sudo tee /sys/class/leds/rgb:kbd_backlight/multi_intensity   # 红
```

（`kbdcolor` 工具已内置这个顺序。）

### 阶段 8 — Fn 亮度键不生效
> 2026-12-16 更正：下面的结论是错的，真实原因见文首说明；以下保留当时的记录。

现象：驱动装好后，**Fn 颜色循环键能换色，但 Fn 亮度键没反应**。

排查：解码 `TUXEDO Keyboard` 输入设备声明的按键能力，发现：

- **颜色**键 = `KEY_LIGHTS_TOGGLE`，事件 `0x83` 被**内核驱动直接处理**
  （`set_next_color_whole_kb()`）→ 立即生效。
- **亮度**键 = 标准 `KEY_KBDILLUMUP/DOWN/TOGGLE`，驱动**只上报、不处理**，
  靠用户空间（GNOME `gsd-power` / UPower）翻译成 LED 亮度；但本机 LED 是
  新式命名 `rgb:kbd_backlight`，UPower 认不出 → 没人接手 → 无反应。

解决：`kbd-bright-daemon.py` 监听 "TUXEDO Keyboard" 输入设备，把
`KEY_KBDILLUM*` 转成对 `brightness` 的增减，由 `kbd-bright.service` 常驻。

---

## 4. 最终可用命令（速查）

```bash
LED=/sys/class/leds/rgb:kbd_backlight
echo 255 | sudo tee $LED/brightness          # 先开亮度（0-255）
echo R G B | sudo tee $LED/multi_intensity   # 再设颜色

sudo kbdcolor ff8800     # 橙（自动先开亮度）
sudo kbdcolor off        # 关灯（写亮度 0、保留颜色，Fn 亮度键可再打开）
sudo kbdcolor bright 128 # 亮度

echo "options tuxedo_keyboard kbd_backlight_mode=1" | sudo tee /etc/modprobe.d/tuxedo_keyboard.conf
# 模式：0 CUSTOM / 1 BREATHE / 2 CYCLE / 3 DANCE / 4 FLASH / 5 RANDOM / 6 TEMPO / 7 WAVE
# ⚠️ 本版驱动没有 color= 参数，旧教程的 color=WHITE 会被内核忽略

echo clevo_acpi | sudo tee -a /etc/modules-load.d/tuxedo.conf   # 开机自动加载
```

## 5. 卸载

见 [INSTALL.md §7](INSTALL.md#7-卸载与回滚)。

---

## 附录 A — 原始 ACPI 码表

控制方式：对设备 `CLV0001` 调用 **`_DSM`**，UUID
`93f224e4-fbdc-4bbf-add6-db71bdc0afad`，revision `0`。
**Function = 命令**，**参数 = 只含一个整数的 ACPI 包**。

主命令 **`SET_KB_RGB_LEDS = 0x67`**，参数位布局：

```
arg = <子操作> | (B << 16) | (R << 8) | G      ← 注意：蓝色在高字节（BRG 顺序）
```

| 动作 | cmd | arg (hex) |
|---|---|---|
| 设颜色 · zone0 / 单区 / 三区左 | `0x67` | `0xF0000000 \| (B<<16) \| (R<<8) \| G` |
| 设颜色 · zone1（三区中） | `0x67` | `0xF1000000 \| …` |
| 设颜色 · zone2（三区右） | `0x67` | `0xF2000000 \| …` |
| 设颜色 · zone3（已知设备均未用） | `0x67` | `0xF3000000 \| …` |
| 整体亮度（0–255） | `0x67` | `0xF4000000 \| level` |
| 键盘开 | `0x67` | `0xE007F001` |
| 键盘关 | `0x67` | `0xE0003001` |
| 读取背光类型 | `0x0D` | `0` → 返回 buffer，字节 `0x0f` = 类型 |
| 读取 BIOS 特性 1 | `0x52` | `0`（位 `0x00400000`=三区RGB，`0x40000000`=纯白） |
| 纯白键盘：设亮度 | `0x27` | `0`–`0x02` |

zone0 示例：红 `0xF000FF00`、绿 `0xF00000FF`、蓝 `0xF0FF0000`、白 `0xF0FFFFFF`、关 `0xF0000000`。

背光类型字节取值：`0x00` 无 · `0x01` 纯白 · `0x02` 三区RGB · **`0x06` 单区RGB** · `0xF3` 逐键RGB。

## 附录 B — 排错备忘

- **模块加载了但没有 LED**：确认 `clevo_acpi` 已加载（`lsmod | grep clevo_acpi`），
  没有就 `sudo modprobe clevo_acpi`。
- **写了颜色不亮**：先 `echo 255 > .../brightness`（默认亮度 0）。
- **重启后失效**：把 `clevo_acpi` 加入 `/etc/modules-load.d/tuxedo.conf`。
- **内核升级后**：DKMS 自动重建；异常时 `dkms status`、`sudo dkms autoinstall`。
- **颜色对不上（红蓝反）**：固件内部是 BRG 顺序，驱动会转换；只有自行裸调
  原始 ACPI 时才需记住蓝色在高字节。
- **Fn 亮度键没反应 / 屏幕指示条消失**：GNOME、KDE 经 UPower 自己处理亮度键，而
  UPower 只在启动时识别键盘 LED。驱动后装或刚重载过就 `sudo systemctl restart upower`；
  仍不行重跑安装脚本。`kbd-bright.service` 只给没有原生支持的桌面用，别和桌面同开。
- **`git clone` 报 GnuTLS/连接中断**：配代理，或直接用本仓库自带的驱动源码。

---

*关键链路：`CLV0001` → `clevo_acpi` → `tuxedo_keyboard` → `rgb:kbd_backlight`
全链路打通，任意颜色已验证。上游：<https://github.com/wessel-novacustom/clevo-keyboard> · GPL-3.0*
