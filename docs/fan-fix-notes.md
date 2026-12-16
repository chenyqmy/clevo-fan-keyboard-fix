# 风扇修复 —— 原始排查记录（根因分析 / EC 接口速查）

> 本文是当初在神舟 Z7-CT7NT（Clevo NH5x_7xRCx）上排查风扇问题的完整记录，
> 面向想了解原理、自行调参或适配其他机型的用户。日常安装与使用请看
> [INSTALL.md](INSTALL.md)。
>
> 记录时间：2026 年 12 月 · 机器：神舟 NH5x_7xRCx（Clevo 模具）· Ubuntu 26.04
> 状态：已部署并验证，守护进程开机自启中

---

## 1. 项目概述

### 现象

跑本地大模型推理（llama.cpp）时整机温度很高，但听不到明显的风扇声，怀疑是
Ubuntu 下风扇驱动有问题、风扇没有转起来。

### 结论（一句话）

**风扇硬件和 Linux 驱动都没坏。问题是嵌入式控制器（EC）的自动风扇曲线太懒：
实测 CPU 83°C、GPU 76°C 时双风扇仍停留在最低占空比 30% 不升速。** 另外，这代
Clevo BIOS 不向系统汇报风扇转速（无 hwmon 风扇传感器），且机器为 2019 年产品、
散热有老化。

### 解决办法

一个用户态风扇守护进程，开机自启：每 5 秒读取 EC 温度（CPU/GPU）和
`coretemp` 封装温度，按一条更早介入的温度-占空比曲线，通过 tuxedo 驱动的
`/dev/tuxedo_io` 接口设置风扇转速；读数异常时自动全速兜底；服务停止时把风扇
控制权正确还给 EC 自动模式。

---

## 2. 硬件与系统环境

| 项目 | 内容 |
|---|---|
| 机型 | HASEE Computer NH5x_7xRCx,RDx（Clevo/KAPOK 1558:8550，Insyde BIOS 1.07.08wTHZX4，2019-06-17，EC 固件 7.4） |
| CPU | Intel Core i7-9750H（6 核 12 线程，基础 2.6GHz） |
| GPU | NVIDIA GeForce GTX 1660 Ti Mobile 6GB |
| 核显 | Intel UHD Graphics 630（i915） |
| 系统 | Ubuntu 26.04 LTS |
| 电源管理 | power-profiles-daemon（balanced）、thermald |

### 前置依赖

- 本仓库 keyboard 部分安装的 tuxedo-keyboard DKMS 驱动（3.2.10），其中：
  - `clevo_acpi`：绑定 ACPI 设备 `CLV0001`（路径 `\_SB_.DCHU`）
  - `clevo_wmi`：绑定 WMI 事件 GUID `ABBC0F6B-...`
  - `tuxedo_io`：提供字符设备 `/dev/tuxedo_io`（root-only 0600）
- 安装脚本会把 `clevo_acpi`、`tuxedo_io` 写入 `/etc/modules-load.d/tuxedo.conf`
  保证开机加载。
- 验证：`lsmod | grep -E 'clevo|tuxedo'`、`ls -l /dev/tuxedo_io`。

---

## 3. 根因分析（排查证据）

### 3.1 空载温度异常高

装守护进程之前、EC 自动模式下，刚开机几分钟的空载读数：

- CPU 封装功耗仅约 1W（turbostat 实测），封装温度却有 **63–65°C**
- PCH（`pch_cannonlake`）**77–84°C**，`acpitz` 62–66°C
- GTX 1660 Ti 空载 7.5W、**60–65°C**；WiFi 57–63°C；NVMe 35°C（正常）

1W 功耗下不应热到这个程度，说明 EC 风扇长期处于最低档、机身热浸泡严重。

### 3.2 系统里完全看不到风扇（不是驱动坏了）

- `/sys/class/hwmon/` 只有温度传感器（coretemp、acpitz、pch、nvme、iwlwifi），
  **没有任何 `fan*_input` 或 `pwm*` 文件**
- ACPI thermal zone 只有一个 120°C 的 critical 点，内核 thermal 框架没有一条
  风扇 trip 点，cooling device 里也没有风扇类设备
- `nvidia-smi` 的风扇列显示 `N/A`

结论：这代 BIOS 的 EC 风扇完全自治，Linux 既看不到转速、也管不到——**这
正是为什么 GNOME/各类风扇工具都显示不出来**。

### 3.3 EC 自动曲线实测：83°C 以下不升速

用 `clevo_fan_ctl info` 直接读 EC 的 FANINFO，在 EC 自动模式下做满载实验：

| 场景 | 时长 | CPU 温度 | GPU 温度 | 风扇占空比 |
|---|---|---|---|---|
| 12 线程满载（yes） | 60s | 71→78°C（仍在爬） | ~49–54°C | 恒定 76/255 |
| 真实 llama.cpp 推理 | 95s | 56→83°C（仍在爬） | 52→76°C | 恒定 76/255 |

即 **EC 自动曲线在 83°C 以下完全不响应**，与主观感受（"温度很高但没听到
风扇"）完全吻合。

### 3.4 手动控制证明风扇硬件正常

通过 ioctl 把占空比手动设为 255（满转）后风扇声音明显。证明链路
「Linux → tuxedo_io → clevo_acpi → ACPI `_DSM` → EC → 风扇」完全正常，
风扇硬件和轴承也是好的。

### 3.5 BIOS 反汇编的关键发现（DSDT）

用 `acpidump` 取 DSDT、`iasl -d` 反汇编，`\_SB_.DCHU._DSM`（UUID
`93f224e4-fbdc-4bbf-add6-db71bdc0afad`）分发到 ZEVT 方法，风扇相关：

- 功能 `0x68`（设风扇）：四个字节分别写入 EC 邮箱寄存器 FDAT=1/2/3/4，
  即参数 = `[fan1, fan2, fan3, fan4]` 各 8 位占空比（0–255）。
- 功能 `0x69`（恢复自动）：**参数是风扇掩码**，bit0~bit3 分别恢复第 1~4 路
  风扇自动。传 `0` 等于一个都不恢复（常见坑，最初踩过）；
  传 `0x0F` 恢复全部，实测立即回落到 EC 自动占空比 76。

### 3.6 次要因素：硬件老化与电源模式

- 机器为 2019 年产品。手动满转风扇空载数分钟，CPU 也只能降到约 50°C，
  高于健康水平（1W 空载约 38–45°C）。指向硅脂干涸/风道积灰的热阻上升，
  但热管未失效（满转风扇效果仍明显）。预计清灰+换硅脂可再降 5–15°C，
  这部分需要物理维护，软件守护进程不能替代。
- `intel_pstate/no_turbo=1`（最高频锁在 2.6GHz）是 power-profiles-daemon
  balanced 模式下的默认省电策略，不是故障；持续满载受功耗墙
  （RAPL PL1 = 45W）限制，开睿频对长时间推理未必更快、反而更热。

---

## 4. 解决方案架构

```
温度来源                          决策                    执行
──────────────────              ──────────────────    ─────────────────────────
EC FANINFO1/2 的温度字节  ┐
coretemp 封装温度 (/sys)  ┴→  clevo_fan_control.py  →  clevo_fan_ctl (C 工具)
                            每 5s 按 CURVE 曲线        ioctl 读/写 /dev/tuxedo_io
                            计算双风扇占空比               → tuxedo_io 模块
                            升速不限速/降速限幅           → clevo_acpi (_DSM 0x68)
                                                          → EC 邮箱寄存器 → 双风扇
systemd 服务 clevo-fancontrol.service（root 运行、开机自启、停止时恢复 EC 自动 0x0F）
```

要点：

- **双风扇同曲线**：以 `tmax = max(CPU EC 温度, coretemp 封装温度, GPU EC 温度)`
  查曲线，两路风扇设同一占空比（fan3 字节一并写入，fan4 字节置 0）。
- **最低占空比 76（≈30%，即 EC 自动空载档）**：保证空载安静且风扇不被关停；
  从不写低于 76 的值。
- **升速优先、降速缓降**：目标高于当前值时立即升；降低时每轮（5s）最多降 20，
  避免临界温度附近风扇忽响忽停。
- **故障全速兜底**：连续 2 次读不到温度/写入失败 → 两路风扇设 255，并打日志。
- **退出恢复 EC**：收到 SIGTERM/SIGINT 时发恢复自动命令（掩码 `0x0F`），
  停止服务后风扇由 EC 接管，不会残留在低速手动档；服务单元另带 `ExecStopPost`
  兜底，守护进程被强杀时 systemd 也会执行这一步。
- **首轮接管 + 周期重申**（2026-12-16 加入）：启动后第一轮就写入占空比，不管 EC
  当时停在哪一档；之后每约 60 秒无条件重写一次，EC 意外丢掉设定也能自愈。

---

## 5. 仓库文件对照

| 仓库文件 | 说明 | 安装后位置 |
|---|---|---|
| `fan/clevo_fan_control.py` | 守护进程本体（Python 3） | `/usr/local/bin/clevo_fan_control.py` |
| `fan/clevo_fan_ctl.c` | 底层 EC ioctl 小工具（自包含，无 DKMS 头文件路径依赖） | 编译后 → `/usr/local/bin/clevo_fan_ctl` |
| `fan/clevo-fancontrol.service` | systemd 服务定义（simple，`Restart=on-failure`） | `/etc/systemd/system/clevo-fancontrol.service` |
| `fan/install-fan.sh` | 一键安装脚本 | — |

---

## 6. 安装与重编译

安装请用仓库脚本（自动编译、装依赖、启用服务）：

```bash
sudo bash install.sh fan          # 或仓库根目录 sudo bash install.sh 全装
```

手动等效步骤：

```bash
gcc -Wall -O2 -o clevo_fan_ctl clevo_fan_ctl.c
sudo apt-get install -y lm-sensors
sudo install -m 0755 clevo_fan_ctl /usr/local/bin/clevo_fan_ctl
sudo install -m 0755 clevo_fan_control.py /usr/local/bin/clevo_fan_control.py
sudo install -m 0644 clevo-fancontrol.service /etc/systemd/system/clevo-fancontrol.service
sudo systemctl daemon-reload
sudo systemctl enable --now clevo-fancontrol.service
```

`clevo_fan_ctl.c` 的 ioctl 定义已内联（取自 tuxedo-keyboard 的
`tuxedo_io_ioctl.h`，号值多年未变），不依赖 `/usr/src/` 下的 DKMS 源码路径，
DKMS 升级后无需改代码重编。

---

## 7. 安全说明

- 守护进程以 root 由 systemd 运行，直接打开 root-only 的 `/dev/tuxedo_io`，
  这是必要的最小权限面（工具本身只做风扇 ioctl）。
- 排查期间考虑过给用户配置全免密 sudo 的方案，**最终未采用也不再需要**——
  服务以 root 运行与当前用户的 sudo 密码无关。也不建议给日常账号开全免密
  sudo（等于该账号运行的任何程序都能无密获取 root）。

---

## 8. 验证结果（安装后实测）

### 8.1 空载

| 指标 | EC 自动（修复前） | 守护进程（修复后） |
|---|---|---|
| CPU 封装 | 63–65°C | **46–49°C** |
| PCH | 77–84°C | **63–64°C** |
| GPU | 60–65°C | **44–47°C** |
| NVMe | ~35°C | ~28°C |

### 8.2 纯 CPU 满载（12 线程，60 秒）

| | EC 自动 | 守护进程 |
|---|---|---|
| 温度轨迹 | 71→78°C 持续爬升（热启动那次冲到 89°C/30s） | 66→**71°C 平台稳住**（35s 后斜率≈0） |
| PCH | ~69°C 不动 | 65→61°C（风扇排热生效） |
| 风扇占空比 | 全程 76（30%） | 76 → 145（66°C）→ **170（71°C，67%）** 与目标曲线吻合 |
| 降频 | 未触发（2.6GHz 跑满） | 未触发，计数不变 |

停载后温度约 15 秒跌回 51°C，占空比每 5s 缓降 20 至空载档。

### 8.3 已知边界

- 验证以纯 CPU 负载为主；CPU+GPU 双发热的推理负载温度平台更高，预期在
  75–85°C 由曲线高段兜底（85°C→235，90°C→255）。
- EC 自动曲线在 83°C 以上的档位未完整测绘（仅确认 83°C 以下不动作）；
  守护进程接管后该曲线不再被使用，不影响方案成立。

---

### 8.4 复测（2026-12-16，当前仓库代码）

卸载旧版、全新安装后实测：空闲 61–65°C（占空比 120–145）；12 线程满载 75 秒，
5 秒内占空比 135→190，平台 75–78°C（占空比 195–205）；停载后
205→185→165→160→145→140，每轮降幅不超过 20。`systemctl stop` 与 `kill -9` 均确认
风扇交还 EC，服务重启后首轮即接管。停止服务后，EC 自动模式在空闲（约 64°C）下
的占空比为 1 秒 104 → 3 秒 78 → 6 秒 69 → 12 秒 76，即回落到空载档 76。

## 9. 回滚后状态

卸载并重启后，风扇完全由 EC 自动曲线控制（即修复前状态）；如曾手动锁过
占空比，重启可确保 EC 回到出厂自动模式。

---

## 附录 A：EC 接口速查（本机实测/反汇编）

驱动入口：`/dev/tuxedo_io`（tuxedo_io 模块），ioctl 魔数 `0xEC`，
号值定义见仓库 `fan/clevo_fan_ctl.c`（与 tuxedo-keyboard 的
`tuxedo_io_ioctl.h` 一致）。

| 操作 | ioctl | `_DSM` 功能 | 参数 | 说明 |
|---|---|---|---|---|
| 读 FANINFO1 | `R_CL_FANINFO1` | `0x63` | — | 见下字节布局 |
| 读 FANINFO2 | `R_CL_FANINFO2` | `0x64` | — | 见下字节布局 |
| 读 FANINFO3 | `R_CL_FANINFO3` | `0x6E` | — | 本机与 FANINFO2 完全相同 |
| 设风扇转速 | `W_CL_FANSPEED` | `0x68` | 32 位，低→高字节 = fan1..fan4 占空比（0–255） | 例：`0xFFFFFF` 三路满转。工具：`clevo_fan_ctl set <duty>`（所有风扇同值）、`setraw <值>`（原始打包值） |
| 恢复自动 | `W_CL_FANAUTO` | `0x69` | **掩码** bit0~3 = 恢复对应风扇自动 | 例：`0x0F` 全部恢复；`0` = 空操作。工具：`clevo_fan_ctl auto`（即 0x0F）、`autox <掩码>` |

FANINFO 返回值字节布局（LE，byte3 恒为 0）：

| | byte0 | byte1 | byte2 |
|---|---|---|---|
| FANINFO1 | fan1 当前占空比 | 第二路温度传感器（随 GPU/机身温度变化，非 RPM） | CPU EC 温度（°C） |
| FANINFO2 | fan2 当前占空比 | 恒为 1 | GPU EC 温度（°C，与 nvidia-smi 读数 ±1°C 吻合） |

本机 BIOS 不经此接口上报风扇 RPM，判断转速只能看占空比字节 + 实际声音/温度响应。

## 附录 B：关键命令速查

```bash
systemctl status clevo-fancontrol
journalctl -u clevo-fancontrol -f
sensors
sudo clevo_fan_ctl info
sudo clevo_fan_ctl set 255                 # 应急：全部风扇全速（手动控制前先停服务）
sudo clevo_fan_ctl auto                    # 全部风扇恢复 EC 自动
sudo systemctl restart clevo-fancontrol   # 改曲线后重启
sudo systemctl stop clevo-fancontrol      # 停服务并恢复 EC 自动
```
