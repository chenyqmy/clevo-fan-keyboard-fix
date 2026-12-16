# 技术参考：控制通道、EC 接口与 ACPI 码表

> 本文只保留经实测或 BIOS 反汇编确认的结论，供适配其他 Clevo 机型或自行调试时参考。
> 日常安装、调参、卸载与排错见 [INSTALL.md](INSTALL.md)。
>
> 数据来源：神舟 Z7-CT7NT（Clevo NH5x_7xRCx，Insyde BIOS 1.07.08wTHZX4，
> EC 固件 7.4），Ubuntu 26.04。其他机型/固件下接口可能不同，移植前请先核对。

## 1. 控制通道与驱动分工

键盘背光和风扇都走 ACPI 设备 **`CLV0001`**（路径 `\_SB_.DCHU`）上的
**`_DSM`** 调用，UUID `93f224e4-fbdc-4bbf-add6-db71bdc0afad`，revision `0`。
本仓库使用上游 `tuxedo-keyboard` 3.2.10（`keyboard/tuxedo-keyboard/`，原样安装）：

| 模块 | 作用 |
|---|---|
| `clevo_acpi` | 绑定 `CLV0001`，是到 EC 的传输通道 |
| `tuxedo_keyboard` | 创建 LED 接口 `rgb:kbd_backlight` 和 `TUXEDO Keyboard` 输入设备 |
| `tuxedo_io` | 提供字符设备 `/dev/tuxedo_io`（root-only 0600），风扇工具经它发 ioctl |
| `clevo_wmi` | 绑定 Clevo WMI 事件（GUID `ABBC0F6B-...`） |

检查 ACPI 绑定关系应看 `/sys/bus/acpi/drivers/clevo_acpi/`；
`/sys/devices/platform/CLV0001:00/driver` 是另一个同名节点，在那里看不到驱动。

驱动**不需要 DMI 补丁**：它自带的白名单各条是“或”的关系，`DMI_BOARD_VENDOR =
"Notebook"` 在本机直接命中，且对一大片 CPU 型号直接跳过 DMI 检查（已用未打
补丁的构建实测加载成功）。

## 2. 风扇：根因与 EC 接口

**根因**：硬件和链路都是好的，问题是 EC 自动曲线过于迟钝——实测 CPU 83°C /
GPU 76°C 时双风扇仍停在最低占空比 76/255（30%）不升速；且这代 BIOS 不向系统
上报风扇转速（无 hwmon 风扇传感器），所以 GNOME 等工具什么都看不到。守护进程
通过 `/dev/tuxedo_io` 接管风扇，原理与调参见 [INSTALL.md §5](INSTALL.md#5-风扇日常使用与调参)。

EC 接口速查（ioctl 定义见 `fan/clevo_fan_ctl.c`，与上游 `tuxedo_io_ioctl.h` 一致）：

| 操作 | ioctl | `_DSM` 功能 | 参数 | 说明 |
|---|---|---|---|---|
| 读 FANINFO1 | `R_CL_FANINFO1` | `0x63` | — | 字节布局见下表 |
| 读 FANINFO2 | `R_CL_FANINFO2` | `0x64` | — | 字节布局见下表 |
| 读 FANINFO3 | `R_CL_FANINFO3` | `0x6E` | — | 本机与 FANINFO2 完全相同 |
| 设风扇转速 | `W_CL_FANSPEED` | `0x68` | 32 位，低→高字节 = fan1..fan4 占空比（0–255） | `clevo_fan_ctl set <duty>`（各路同值）/ `setraw <值>`（原始打包值） |
| 恢复自动 | `W_CL_FANAUTO` | `0x69` | **掩码**，bit0~3 = 恢复对应风扇自动 | `0x0F` 全部恢复；**`0` 是空操作**（常见坑）。工具：`auto`（即 0x0F）/ `autox <掩码>` |

FANINFO 返回值字节布局（LE，byte3 恒为 0）：

| | byte0 | byte1 | byte2 |
|---|---|---|---|
| FANINFO1 | fan1 当前占空比 | 第二路温度传感器（随 GPU/机身温度变化，非转速） | CPU EC 温度（°C） |
| FANINFO2 | fan2 当前占空比 | 恒为 1 | GPU EC 温度（°C，与 `nvidia-smi` 读数吻合） |

本机不经此接口上报风扇 RPM，判断转速只能看占空比字节 + 温度响应 + 实际声音。
EC 自动曲线在 83°C 以上的档位未完整测绘（仅确认 83°C 以下不动作）；守护进程
接管后不再使用该曲线。

## 3. 键盘背光：接口与 ACPI 码表

本机为**单区 RGB**（背光类型字节 `0x06`）。用户接口：

- 颜色写 `multi_intensity` = `R G B`（0–255，顺序 red green blue）
- 亮度写 `brightness`（0–255）——**驱动默认亮度为 0，必须先开亮度再写颜色**；
  直接写颜色不亮就是这个原因（`kbdcolor` 已内置此顺序）

裸调 `_DSM` 时：**Function = 命令，参数 = 只含一个整数的 ACPI 包**。

主命令 **`SET_KB_RGB_LEDS = 0x67`**，参数位布局：

```
arg = <子操作> | (B << 16) | (R << 8) | G      ← 固件内部为 BRG 顺序，蓝色在高字节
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
| 读取 BIOS 特性 1 | `0x52` | `0`（位 `0x00400000` = 三区 RGB，`0x40000000` = 纯白） |
| 纯白键盘：设亮度 | `0x27` | `0`–`0x02` |

zone0 示例：红 `0xF000FF00`、绿 `0xF00000FF`、蓝 `0xF0FF0000`、白 `0xF0FFFFFF`、
关 `0xF0000000`。

背光类型字节取值：`0x00` 无 · `0x01` 纯白 · `0x02` 三区 RGB · **`0x06` 单区 RGB**
（本机） · `0xF3` 逐键 RGB。驱动本身支持三区和纯白机型，但本仓库只在单区 RGB 的
NH5x 机器上验证过。

## 4. 已知坑（仍然成立）

- **`clevo_acpi` 不会自动加载**：它不在默认的自动加载集合里，udev 也不会为开机时
  已枚举的设备重新触发探测。装好驱动后必须显式 `modprobe clevo_acpi`（安装脚本已
  写入 `/etc/modules-load.d/tuxedo.conf` 并立即加载）。模块加载了却没有 LED 时先查它。
- **默认亮度为 0**：写颜色前先开亮度，见 §3。
- **Fn 亮度键靠桌面**：驱动把亮度键上报为标准 `KEY_KBDILLUM*` 事件后不处理，由桌面
  经 UPower 翻译成亮度修改（GNOME/KDE 自带支持，有屏幕指示条）。UPower 只在启动时
  识别键盘 LED，所以驱动后装或刚重载过时按键会没反应——`sudo systemctl restart
  upower` 即可。`kbd-bright.service` 只给没有原生支持的桌面用，不要与桌面同开
  （按一次会跳两格）。
- **恢复风扇自动的掩码不能传 0**：`0x69` 的参数是掩码，`0` 等于一个都不恢复，见 §2。
- **裸调 ACPI 时注意 BRG 顺序**：固件内部蓝色在高字节，红蓝会反；经驱动的
  `multi_intensity` 写入时无需在意，驱动已做转换。
- **`color=` 模块参数已被本版驱动忽略**：旧教程的 `options tuxedo_keyboard
  color=WHITE` 无效，只支持 `kbd_backlight_mode`（见 [INSTALL.md §4.3](INSTALL.md#43-开机默认灯光模式)）。
- **网络受限时装不了驱动**：上游一键脚本的失败多源于 clone 中断和
  `sudo` 下 `~` 变成 `/root`；本仓库自带驱动源码且用脚本自身路径定位，不受影响。
