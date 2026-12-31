# CMP 30HX - 显示输出解锁与 PCIe Gen3 一键安装（Windows）

面向 NVIDIA CMP 30HX（TU116，PCI 设备 ID `10de:2189`，6 GiB）的纯软件显示输出解锁项目：点亮 DP / DVI 输出、把 PCIe 切到 Gen3 x16、可选 TPC/SM 开核，并提供从安装到还原的一键工具。不刷写 VBIOS、不写熔丝、不改 `nvlddmkm.sys`。

- **一键安装器（Windows）** — `CMP30HX-Setup.exe`：自动寻找 VBIOS，找不到就在 Windows 内直接从显卡读取（失败时回退为重启一次由 UEFI 小工具抓取，装好自动续装）；按结构生成软件 VBIOS 覆盖，安装 EFI、注册表 profile 和开机任务。带“开核”可选项和“恢复原状（卸载）”。源码与参数见 [`tools/oneclick/README.md`](tools/oneclick/README.md)。
- **显示解锁** — 开机前由 EFI（`\EFI\30HX\BOOTX64.EFI`）临时打开显示引擎和显示熔丝影子；Windows 通过注册表 `vbios` 覆盖补回被矿卡 VBIOS 删空的显示表，驱动点亮 30HX 的 DP 口。EFI 构建见 [`efi/README.md`](efi/README.md)，VBIOS 补丁见 [`vbios/README.md`](vbios/README.md)。
- **PCIe Gen3** — 开机任务 `CMP30HX-Gen3Speed` 调用 `CMP30HX-Gen3Set.exe`，经 RM `BUS_SET_PCIE_SPEED(3)` 把链路从 Gen1/Gen2 切到 Gen3 x16。见 [`tools/gen3set/README.md`](tools/gen3set/README.md)。
- **VBIOS 自动适配** — `vbios/build_30hx_display_vbios.py` 按结构定位 BIT 显示表指针、GPIO HPD、DCB / Connector 表、TMDS / DP 电平表与 PADCTL，再按本卡 VBIOS 生成覆盖；同布局的不同版本（如 `90.16.58.00.2E`）可能可直接用（未逐一实测）。

## 可以解锁什么

- **显示输出（DP / DVI）** — 矿卡原厂 VBIOS 删空了显示表，补回后 30HX 的 DP 口（J1）可直接输出；DVI（J5）表已一并补上，但未接显示器实测。
- **PCIe Gen3 x16** — 修正了 EFI 交接后链路停在 Gen1/Gen2 的问题，开机自动训练到 8.0 GT/s。
- **TPC/SM 开核（可选，默认关）** — 把 22 个 SM 解锁到 24 个；需用户勾选或显式传参才会开启。
- **闪屏修复（只补显示表）** — VBIOS 补丁只改显示表，不改 DP `before_lt` 脚本、PROG 时钟项和 P-State 时钟；改掉时钟表**可能**在 120 / 144 Hz 引发偶发闪屏（单卡 A/B 观察，证据有限）。
- 全程不写 SPI 闪存、不写 OTP 熔丝；卸载脚本移除 EFI、启动项、计划任务与注册表设置，重启即回到未解锁状态。

## 验证结果

测试机：ASUS CMP 30HX（VBIOS `90.16.58.00.21`，6 GiB）/ MSI H81M-E33（BIOS V6.8）/ i3-4160 / Windows 10 22H2 / 驱动 `621.72`（32.0.16.2172，**修改版（魔改）驱动**：RainCandy，显示为 `CMP 30HX`、非 NVIDIA 原签；CPU-RM 模式）。完整记录见 [`docs/evidence/final-verify.txt`](docs/evidence/final-verify.txt) 与 [`docs/evidence/pcie-gen3-verify.txt`](docs/evidence/pcie-gen3-verify.txt)。

| 项目 | 结果 |
|---|---|
| 设备状态 | `Status=OK`，无 Code 43 |
| `nvidia-smi` | `Display Attached: Yes` / `Display Active: Enabled` |
| 显示输出 | 30HX 的 DP（J1）驱动 `P2710R-PRO`，2560×1440 @ 120 Hz（144 Hz 可试） |
| VBIOS 覆盖 | 327,168 字节 Option ROM，写入注册表 `vbios` 键；不涉及 SPI |
| PCIe 链路 | Gen3 x16（8.0 GT/s）；CUDA 锁页内存实测 H2D / D2H 约 12.1–12.7 GB/s |
| 开核 | 开启时 `tpc_unlk=1 sms=24`，关闭时 `tpc_unlk=0 sms=22` |
| 刷新率 | 2560×1440 8 bpc 下 60 / 75 / 100 / 144 Hz 测试通过（单卡单显示器；144 Hz 已接近带宽上限，长时间可能偶发闪屏，120 Hz 最稳）；165 / 180 Hz 超出 DP1.2 HBR2 带宽余量，可能不稳定（偶发黑屏） |
| 自检 | `verify_display.ps1` → `VERIFICATION: PASS` |

`nvidia-smi` 里的 `PCIe Generation Current: 1` 在这张卡上是误导显示，跑在 Gen3 也显示 1；以 `verify_display.ps1` 的带宽结果为准。

## 快速开始（Windows）

需要：Windows 10/11 64 位、已安装 **修改版（魔改）NVIDIA 驱动**（实测用 RainCandy 621.72，显示为 `NVIDIA CMP 30HX (RainCandy Technology)`、CPU-RM 模式；**官方原签驱动未跑通本显示解锁，换了可能 Code 43 / 设备 Error**）、能联网、**核显或另一张独立显卡**（安装和首次重启期间用它显示，出问题也能靠它恢复）。30HX 的 DP 口接好显示器：解锁前它不出图，可先用核显 / 副卡进系统，重启解锁后再把显示器换到 30HX 的 DP 口（或两块屏同时用）。不需要预装 Git / Python / Rust / GPU-Z，也不需要提前准备 VBIOS 文件。

1. 从 [Releases](https://github.com/wen111222333/cmp30hx-display-unlock/releases/latest) 下载 `cmp30hx-display-unlock.zip`，与附件 `SHA256SUMS.txt` 核对后解压到本地文件夹（不要在压缩包里直接双击）。
2. 以管理员身份运行 `CMP30HX-Setup.exe`（UAC 点“是”），点左下角 **“开始安装”**。默认不开核（原厂 22 SM）；勾选“开核：同时解锁 TPC/SM”会先弹出确认框。
3. 窗口显示绿色“安装完成”后点“立即重启”。重启后 EFI 在进 Windows 前解锁显示，SYSTEM 任务重新布防下一次的 `BootNext`，`CMP30HX-Gen3Speed` 把 PCIe 切到 Gen3。
4. 重启后验证：

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
# 期望：VERIFICATION: PASS
```

`BootOrder` 保持 Windows Boot Manager 第一，EFI 只通过一次性的 `BootNext` 运行；如果最新 EFI 日志里没有 `HANDOFF_READY`，开机任务会跳过布防，不会出现启动循环。

### 界面选项

- **开始安装**（左下角）— 打开安装器后不会自动开始安装；确认右上角“开核”选项后点它开始。只想要卸载的话，打开后直接点右下角“恢复原状（卸载）”即可，不用先安装一遍（`--uninstall` / `--resume` / 拖入 `.rom` 启动时才会自动开始）。
- **开核：同时解锁 TPC/SM**（右上角，默认不勾选）— 默认按原厂 22 SM 安装。勾选后会在安装前弹出“开核提醒”；点“否”本次仍按 22 SM 安装。开核可能带来功耗/温度升高、跑分变低或个别卡不稳定。
- **恢复原状（卸载）**（右下角）— 移除 EFI、启动项、计划任务、`TPC.CFG` 与注册表设置，保留 `C:\ProgramData\cmp-display\vbios.rom`，可以随时重装。等效于 `CMP30HX-Setup.exe --uninstall`。
- **打开日志文件** — `C:\ProgramData\cmp-display\work\setup-gui-*.log`。

### 命令行

```powershell
# 一键构建 + 安装（已有自己的 VBIOS 文件）
powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -StockVbios <你的.rom>
# 没有 VBIOS 文件：自动从显卡读取
powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -AutoDump
# 开核（可选；不传就是默认的 22 SM）
powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -StockVbios <你的.rom> -TpcUnlock
# 恢复原状
powershell -ExecutionPolicy Bypass -File .\scripts\uninstall_display.ps1
```

脚本参数与流程见 [`scripts/README.md`](scripts/README.md)。`CMP30HX-Setup.exe` 支持 `--uninstall`、`--yes`、`--tpc`、`--no-tpc`、`--resume`；控制台版是 `OneClick-Install.cmd`。

## 开核（可选，默认关）

- 策略文件为 EFI 分区上的 `\EFI\40HX\TPC.CFG`：`CMP30HX_TPC_UNLOCK_V1=1` 开启，`=0` 关闭（原厂 22 SM）。安装器总是显式写入该文件，默认写 `=0`。
- 命令行开启用 `-TpcUnlock` / `--tpc`；`-NoTpcUnlock` / `--no-tpc` 仍被接受，与默认行为一致，保留用于兼容旧调用。
- 自动抓取 VBIOS 后的 `--resume` 续装会带上第一次运行时的选择（`--tpc` 或 `--no-tpc`）。
- 开启后日志出现 `tpc_unlk=1 sms=24`，关闭时为 `tpc_unlk=0 sms=22`。详见 [`efi/README.md`](efi/README.md)。

## NOFLR 交接：30HX 的原创适配

**本仓库的原创贡献（重点）**：

- **2 MiB Booter staging 窗口**：`IMAGE_BYTES` 从 `0x1bfadc8` 缩到 `0x200000`，窗口变为 `[FB-6MiB, FB-1MiB)`，避开 TU116 驱动的 ACR 落点，不做 FLR 也能同一次开机完成初始化；
- **最小 5 写显示 payload**：`DEBUGCTRL_PLM`、`FLOORSWEEP_PLM`、`RESET_PLM=0xff`、`WPR2_HI=0`、`WPR2_LO=0x1ffffe00`，交棒前关回门控；
- **只补显示表、不碰时钟表**：BIT 指针、GPIO、DCB/Connector、TMDS、DP `header[11]` + `LEVELS`、`PADCTL`，保留 30HX 原厂时钟表；
- **配套**：CPU-RM legacy 模式 + 官方 RM 显示键 + 只补显示表的 `vbios` 注册表覆盖 + 一次性 `BootNext`（`BootOrder` 保持 Windows 第一）。

**起点与背景**：NOFLR 交接（不做交棒前的 PCIe FLR，让易失的显示解锁状态直接带入 Windows）起自 40HX（TU106）的 NOFLR / 显示解锁工作（`Cyridd/cmpunlocker`、`cat3399/cmp40hx-display-unlock`，以及 `nv-uefi-unlocker` 跳过 FLR 的通用思路）；FLR 会把 UEFI 阶段建立的易失显示状态一起重置，进 Windows 后显示器不亮。

**为什么不能直接把 40HX 的 NOFLR 照搬到 30HX（TU116）**：

| 40HX 的 NOFLR 交接 | 直接用在 30HX 上的问题 |
|---|---|
| Booter staging WPR 窗口 `IMAGE_BYTES = 0x1bfadc8`（窗口 `[FB-32MiB, FB-1MiB)`） | 压到 TU116 Windows 驱动的 ACR 落点，残留的 staging WPR 挡住 ACR → 同一次开机驱动初始化失败（Code 43） |
| 40HX 原厂时钟表不可用，必须重建 PROG / P-State 时钟表，并重写 DP `before_lt` 脚本与模拟 PHY 参数 | 30HX 原厂时钟表本身可用；照搬这些补丁**可能**让 120 / 144 Hz 偶发闪屏（单卡 A/B 观察，证据有限，见下表注） |

> 注：上表第 2 条来自同一张 30HX 上的 A/B 观察——旧 build `585ecb87…` 同时改了 DP `before_lt` / PROG / P-State，在 2560×1440@120/144 出现周期性黑闪（无 TDR）；回退成只补显示表 `8e958d28…` 后未再出现黑闪（60/75/100/144 Hz 测试通过）。**没有逐项隔离具体表项（不知道是 PROG、P-State 还是 `before_lt` 引起），没有做寄存器 / 链路级实测，仅单卡单显示器，可能未经严格测试**；机理上这些表控制 `DISPCLK`/`HUBCLK` 与 SOR PLL，套用 TU106/40HX 参数在高像素时钟下可能临界失锁。详见 [`vbios/README.md`](vbios/README.md) 的 “Deliberately NOT patched” 与 [`docs/FINDINGS.md`](docs/FINDINGS.md) §5。

完整原理、证据与和 40HX 方案的逐项差异见 [`docs/NOFLR.md`](docs/NOFLR.md)；实验记录见 [`docs/FINDINGS.md`](docs/FINDINGS.md)。

## 闪屏

空闲或打开应用时黑一下、马上恢复（看视频、玩游戏时稳定不闪）：**可能**是 GPU 在省电频率与加速频率之间切换时显示链路短暂失锁（推测，未做寄存器 / 链路级测量）。把显卡锁在最高性能通常可以避免：

- NVIDIA 控制面板 → 管理 3D 设置 → 全局设置 → 电源管理模式 → **首选最大性能**。

等效的自动方式（可选）：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\performance_mode.ps1
# 注册开机任务 CMP30HX-MaxPerf（nvidia-smi -lgc 1500,2100）；-Disable 撤销
```

## 检查与修复（合一）：`Check-And-Fix.cmd`

装好后如果重启 **DP 不亮 / PCIe 没到 Gen3 / 任务或卸载异常**，双击压缩包根目录的 **`Check-And-Fix.cmd`** 运行一次即可：自动完成 **检查 → 修复 → 生成报告**（约 10~30 秒，自动申请管理员权限）。

### 三步使用

| 步骤 | 做什么 | 结果 |
|---|---|---|
| 1 | 双击 `Check-And-Fix.cmd` | 自动检查并修复 Windows 内能修的问题 |
| 2 | 等它跑完 | 桌面生成 `CMP30HX-检查与修复-日期.txt` 和 `CMP30HX-诊断报告-日期.txt` |
| 3 | 把桌面这两个文件发给作者 | 用于定位 / 确认 |

### ① 自动检查并修复（Windows 内能安全处理的）

| 检查项 | 自动处理 |
|---|---|
| 残留 ESP 盘符（`Q:/R:/S:/T:/W:/V:/U:` 指向 EFI 分区） | 释放 |
| `\EFI\40HX\TPC.CFG` 缺失 / 内容不对 | 写回 `CMP30HX_TPC_UNLOCK_V1=0`（原厂 22 SM） |
| GPU 显示 profile 的 17 个注册表键 | 补齐 / 纠正 |
| 残留旧键 / 高危键 | 删除 `DevicesConnected`、`RmDisableGsp`、`RmDisableDisplay`、`EdidLock` 及 `RmDisableSec2` 等 |
| `vbios` 覆盖缺失或与 `30hx-display-override-final.rom` 不一致 | 按安装文件重写 |
| `CMP30HX-DisplayBootNext`、`CMP30HX-Gen3Speed` 任务 | 缺失则重注册；被禁用则启用 |
| 冲突第三方任务（Gen2 AIO / rommel / CMP30HXUnlocker / AutoHeal 等） | 禁用（不动本仓库的四个任务） |
| 其它解锁工具残留的固件启动项（如 `CMP30HX Unlock` → `\EFI\CMP30HX\CMP30HX.EFI`） | 先把固件启动项列表存到 `work\bcd-firmware-before-*.txt`，再删除这些项（保留 `CMP30HX NOFLR Display`、Windows Boot Manager） |
| 其它解锁工具残留的 ESP 目录（`\EFI\CMP30HX*`、`\EFI\30HXG3TEST`、`\EFI\CMPUNLOCKER` 等） | 备份到 `work\backup\esp-leftover-*\` 后移除（不动本仓库的 `\EFI\30HX`、`\EFI\40HX`） |
| `BootNext` 没布防 | 重新执行 `display_bootnext_arm.py` |
| PCIe 没到 Gen3 | 立刻用 `CMP30HX-Gen3Set.exe --gen 3 --wait 20 --fallback-gen2` 尝试拉起：Gen3 不行（插槽/芯片组/延长线只到 Gen2 或 Gen3 训练超时）会自动回退到 **Gen2 x16（约 6 GB/s）**；RM 报「只支持 Gen1」则给出换主插槽 / BIOS 设置 / 驱动提示。开机任务 `CMP30HX-Gen3Speed` 也带 `--fallback-gen2` |
| 驱动 / 显示状态 / EFI 日志判读 | 读出本次 EFI 日志的 profile、`HANDOFF_READY` 等标记；检测到 30HX 设备状态非 OK（驱动未加载 / Code 43）、nvidia-smi 无法通信、与实测环境不同的驱动（如改名成 GTX 1660 SUPER）、`Display Active` 非 Enabled、EFI 没交接成功时给出明确提示 |

### ② 生成只读诊断报告

桌面生成 `CMP30HX-诊断报告-日期.txt`（备份在 `C:\ProgramData\cmp-display\work\report-*.txt`），包含：

- 系统 / UEFI 或 Legacy 启动 / Secure Boot / `powercfg /a`
- 显示设备、`nvidia-smi` 关键字段（GSP Firmware Version、Display Active）
- GPU 注册表：`vbios` 长度与 SHA-256、全部 RM 键、残留旧键、高危键
- ESP 上的 `BOOTX64.EFI`、`TPC.CFG`、`\EFI\40HX\LOGS` 列表与最新 EFI 日志前 30 行 + 末尾 30 行 + 标记检查（`HANDOFF_READY`、`FLR=off`、`CMPUNLOCKER-DISPLAY`、`CMP30HX-GEN3` 等；临时挂载 ESP，读完立即卸载）
- `bcdedit` 固件启动项、`CMP30HX-*` 计划任务状态、`gen3-set.log` / `display-autostart.log` / `verify-last.txt` / 最新安装日志
- 自动跑一次 `verify_display.ps1`
- **自动判读**：Secure Boot 是否开启；最新 EFI 日志时间与本次开机时间对比（EFI 是否运行过）；GSP 是否 N/A；Display Active；是否有高危键

### ③ 只能人工处理的（会列在“需人工”里）

- **Secure Boot 开启** → 进 BIOS 关闭（未签名 EFI 会被固件拦截）
- **Legacy / CSM 启动** → 改纯 UEFI 后重装
- **主板不执行 `BootNext`（X99 等老主板常见）** → 重启按启动菜单键手动选 `CMP30HX NOFLR Display` 验证，或在 BIOS 里把该启动项置顶
- **ESP 没有 `BOOTX64.EFI` / 安装文件缺失** → 重跑 `CMP30HX-Setup.exe`
- **EFI 日志缺 `HANDOFF_READY`** → EFI 跑了但交接失败，附诊断报告
- **检测到与实测环境不同的驱动（如 30HX 在系统里显示为 GTX 1660 SUPER）** → **本解锁需要修改版（魔改）驱动**：实测用的是 RainCandy 621.72 修改版（显示为 `NVIDIA CMP 30HX (RainCandy Technology)`，Atheros 改签，CPU-RM）；**官方原签驱动未跑通（装后可能 Code 43 / 设备 Error）**，不要在解锁状态下换官方驱动。不同修改版驱动的显示 / 链路行为可能不同，DP 不亮或只有 Gen1 时建议先用与实测相同的驱动版本对照
- **30HX 设备状态不是 OK（驱动没加载 / 可能为 Code 43）** → nvidia-smi 无法通信、`NvAdminDevice` 不可用，Gen3/Gen2 都设不了，但这不影响 EFI 解锁；请先在设备管理器看错误代码，换回能用的驱动或重装与实测相同的 621.72 修改版驱动（显示名 `NVIDIA CMP 30HX (RainCandy Technology)`），重启后重跑本工具
- **RM 报告插槽 / 芯片组 / 延长线只支持 PCIe Gen1 / Gen2** → 只到 Gen2 时工具会自动回退设成 Gen2 x16（约 6 GB/s，够用）；想要 Gen3 需把 30HX 插到主板直连的 PCIe x16 主插槽（不用延长线 / 转接卡），BIOS 里 PCIe 速率设为 Auto / Gen3；只到 Gen1 时只能换插槽 / 平台
- **EFI 已运行但 `Display Attached=No` / `Display Active=Disabled`** → 确认显示器线插在 30HX 的 DP 口（机器上还有别的显卡时容易插错）

> 不刷写 SPI / 熔丝、不改 `BootOrder`、不动驱动文件；日志里的用户名会自动脱敏。修复过程与结果同时写入桌面 `CMP30HX-检查与修复-日期.txt`。

管理员 PowerShell 等价命令：`powershell -ExecutionPolicy Bypass -File scripts\check_and_fix.ps1`

## 兼容性与已知限制

- 仅在 ASUS CMP 30HX（`90.16.58.00.21`）+ 驱动 `621.72` + 微星 H81 上完整实测；其它品牌、板型、驱动、VBIOS 需自行验证。
- 其它 30HX VBIOS 按结构自动适配，没有逐一实测。若日志出现 `… needs a dedicated adapter`，说明这份 VBIOS 缺少预期结构，需要提供该卡 `.rom` 加适配。
- 已验证环境使用的是 CPU-RM 模式（`EnableGpuFirmware=0`、`RmDisableGspLoad=1`）；注册表里不要设置 `RmDisableSec2` / `RMDisableAcr` / `RmAllowPrivSecDisabled` / `RmDisableFsp` / `RmDisableGsp`（测试中曾导致蓝屏循环）。
- 如果主板插槽或延长线本身只有 PCIe 2.0，Gen3 任务会记录 `limited to PCIe Gen2` 并退出，不会反复重试。
- **需要修改版（魔改）驱动**：实测环境是 RainCandy 621.72 修改版（显示为 `NVIDIA CMP 30HX (RainCandy Technology)`，非 NVIDIA 原签，CPU-RM）；官方原签 621.72 在解锁状态下设备报 Error（可能为 Code 43）、`nvidia-smi` 无法通信，本解锁未在官方驱动上跑通（目前仅一例反馈，原因未定位）。
- 如果机器上装过 `ngthaihoc/CMP30HXmodtoGEN2` 等 Gen2 方案，其开机任务可能把链路重新锁回 Gen2（注册表 `RMPcieLinkSpeed=0x80000009`），建议先卸载或停用。
- 高刷闪屏、DVI 口实测、其它 VBIOS 是当前主要未覆盖项。

## 文档

| 文档 | 内容 |
|---|---|
| [`CHANGELOG.md`](CHANGELOG.md) | 版本更新记录 |
| [`Check-And-Fix.cmd`](Check-And-Fix.cmd) / [`scripts/check_and_fix.ps1`](scripts/check_and_fix.ps1) | 检查与修复（合一）：自动修复 + 生成只读诊断报告 |
| [`scripts/README.md`](scripts/README.md) | 安装、卸载、自检、锁频脚本与参数 |
| [`tools/oneclick/README.md`](tools/oneclick/README.md) | GUI 安装器行为、命令行参数、构建方法 |
| [`efi/README.md`](efi/README.md) | EFI 补丁、构建输入、日志与 `TPC.CFG` |
| [`vbios/README.md`](vbios/README.md) | VBIOS 补丁生成器与参考 SHA-256 |
| [`tools/gen3set/README.md`](tools/gen3set/README.md) | PCIe Gen3 切换器原理与用法 |
| [`tools/vbiosgrab/README.md`](tools/vbiosgrab/README.md) | Windows 内直接读取 VBIOS |
| [`docs/NOFLR.md`](docs/NOFLR.md) | NOFLR 交接思路，以及与 40HX 显示解锁方案的区别 |
| [`docs/FINDINGS.md`](docs/FINDINGS.md) | 实验记录 |
| [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) | 第三方组件与许可 |

## 与其它 30HX 工具的关系

本仓库专注 30HX 的显示输出解锁，并把所需环节打成一键包；底层 UEFI 引擎和若干思路来自社区开源项目，与其它 30HX 工具互补：

| 项目 | 侧重 | 与本仓库的关系 |
|---|---|---|
| [physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker) | 通用 UEFI 解锁引擎（SS / ReBAR / GPC-TPC） | 底层引擎，本仓库 UEFI 层基于它 |
| [Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker) | CMP 40HX 解锁（PCIe / 开核 / 显示） | EFI 补丁与显示解锁思路来源 |
| [cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock) | CMP 40HX 显示解锁研究 | BootNext 持久化思路来源 |
| [rommel193911-sudo/cmp30hx-unlocker](https://github.com/rommel193911-sudo/cmp30hx-unlocker) | 30HX 的 PCIe Gen3 / ReBAR / NVDEC / 动态开核（单文件） | 互补；不做显示输出 |
| [ngthaihoc/CMP30HXmodtoGEN2](https://github.com/ngthaihoc/CMP30HXmodtoGEN2) | 30HX / 40HX 的 PCIe Gen2 x16、游戏与反作弊优化 | 互补；其 Gen2 开机任务与本仓库的 Gen3 互斥 |

## 来源与致谢

本仓库内容（核心为原创的 30HX NOFLR 交接思路与显示解锁适配，另含 VBIOS 补丁生成器、一键安装 / 还原工具等工程实现）采用 GPL-2.0。UEFI 层与显示解锁思路参考 Cyridd/cmpunlocker（MIT）、physicsdolphin/nv-uefi-unlocker（GPL-2.0）、cat3399/cmp40hx-display-unlock 等；注册表 `vbios` 覆盖与 RM 键（`RMDisableOptimalPowerForPadlinkPll`、`RMI2cValidatedPortMask` 等）沿用上述项目的做法。第三方组件与许可见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) 与 [`licenses/`](licenses/)。本仓库采用 GPL-2.0，转载或二次打包时请遵循许可证并保留出处；方便的话也欢迎附上本仓库链接。

## 免责声明

- 本项目用于硬件研究与个人使用，属于测试版。
- 使用风险自负；出问题可重启或运行 `uninstall_display.ps1`（“恢复原状”）回到未解锁状态。
- 修改引导项或 GPU 注册表存在系统无法启动、黑屏或死机的风险，请保留核显 / 第二张显卡或恢复 U 盘。
- 开核可能让功耗、温度升高，跑分变低，或让个别显卡不稳定。
- 未修改 NVIDIA 驱动文件、未刷写 SPI、未烧写熔丝；NVIDIA 的许可、保修与支持条款可能受到影响。
