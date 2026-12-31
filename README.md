# CMP 30HX - 显示输出解锁与 PCIe Gen3 一键安装（Windows）

[English README](README.en.md)

面向 NVIDIA CMP 30HX（TU116，PCI 设备 ID `10de:2189`，6 GiB）的纯软件显示输出解锁项目：点亮 DP / DVI 输出、把 PCIe 切到 Gen3 x16、可选 TPC/SM 开核，并提供从安装到还原的一键工具。不刷写 VBIOS、不写熔丝、不改 `nvlddmkm.sys`。

- **一键安装器（Windows）** — `CMP30HX-Setup.exe`（显示名 **30HX 解锁工具**，GUI v1.1.0，简化美化版）：自动寻找 VBIOS，找不到就在 Windows 内直接从显卡读取（失败时回退为重启一次由 UEFI 小工具抓取，装好自动续装）；按结构生成软件 VBIOS 覆盖，安装 EFI、注册表 profile 和开机任务。深蓝标题栏 + 状态条 + 简洁**状态卡片**（设备、驱动+签名、PCIe 链路、省电/最近自检、计划任务）；“开核 / ReBAR（实验性）/ Secure Boot 自签（高级）/ EFI Gen3 阶段（默认开）/ Gen3 稳定性：关快速启动 + ASPM（默认开）”收在右上角**高级选项**里（默认折叠，不改就是推荐默认）；工具按钮有**刷新状态 / 跑分·自检 / 检查与修复 / 收集报告 / 救急恢复 / 切 Gen3 / 切 Gen2**，主按钮为“开始安装 / 恢复原状（卸载）”。状态行下方有细**进度条**（启动读状态时滚动，安装时按 0–6 步显示进度，恢复/工具运行时滚动，完成后 100% 或隐藏）；标题栏有“关于 / 检查更新”，按钮有悬停提示，高级选项选择会记住（`C:\ProgramData\cmp-display\gui-prefs.ini`），操作失败时自动打开日志；命令行 `--status` / `--self-test` / `--collect` 可免窗口运行。源码与参数见 [`tools/oneclick/README.md`](tools/oneclick/README.md)。
- **显示解锁** — 开机前由 EFI（`\EFI\30HX\BOOTX64.EFI`）临时打开显示引擎和显示熔丝影子；Windows 通过注册表 `vbios` 覆盖补回被矿卡 VBIOS 删空的显示表，驱动点亮 30HX 的 DP 口。EFI 构建见 [`efi/README.md`](efi/README.md)，VBIOS 补丁见 [`vbios/README.md`](vbios/README.md)。
- **PCIe Gen3** — 开机任务 `CMP30HX-Gen3Speed` 调用 `CMP30HX-Gen3Set.exe`，经 RM `BUS_SET_PCIE_SPEED(3)` 把链路从 Gen1/Gen2 切到 Gen3 x16。见 [`tools/gen3set/README.md`](tools/gen3set/README.md)。
- **VBIOS 自动适配** — `vbios/build_30hx_display_vbios.py` 按结构定位 BIT 显示表指针、GPIO HPD、DCB / Connector 表、TMDS / DP 电平表与 PADCTL，再按本卡 VBIOS 生成覆盖；同布局的不同版本（如 `90.16.58.00.2E`）可能可直接用（未逐一实测）。

## 可以解锁什么

- **显示输出（DP / DVI）** — 矿卡原厂 VBIOS 删空了显示表，补回后 30HX 的 DP 口（J1）可直接输出；DVI（J5）表已一并补上，但未接显示器实测。
- **PCIe Gen3 x16** — 修正了 EFI 交接后链路停在 Gen1/Gen2 的问题，开机自动训练到 8.0 GT/s。
- **TPC/SM 开核（可选，默认关）** — 把 22 个 SM 解锁到 24 个；需用户勾选或显式传参才会开启。
- **闪屏修复（只补显示表）** — VBIOS 补丁只改显示表，不改 DP `before_lt` 脚本、PROG 时钟项和 P-State 时钟；改掉时钟表**可能**在 120 / 144 Hz 引发偶发闪屏（单卡 A/B 观察，证据有限）。
- **视频引擎（NVDEC / NVENC）** — EFI 解锁时同时清掉 NVDEC / NVENC / VIDEO 的禁用熔丝影子（与 GTX 1660 SUPER 一致，无需单独开关；只确认了用户态 `nvcuvid.dll` / `nvEncodeAPI64.dll` 存在和 EFI 清理路径，未做硬件转码实测）。
- **ReBAR 8 GiB（可选，默认关，实验性）** — 勾选后写 `\EFI\40HX\REBAR.CFG=1`，EFI 在交接前把 BAR1 重定位到 8 GiB 对齐的 64 位 MMIO 窗口；需要 BIOS 打开 Above 4G Decoding 并留出 8 GiB 对齐的空闲窗口，否则 EFI 会跳过并保留原 BAR。测试机（H81M-E33）未实测生效。
- **EFI 阶段 Gen3（默认开启）** — 两级 EFI：`\EFI\30HX\BOOTX64.EFI` 作为 Gen3 阶段（4 门负载开 DEBUGCTRL / FLOORSWEEP / XVE_B / XP3G，EFI 侧重写 Gen3 策略/TLS（GPU + 根端口 `LnkCtl2.TLS=3`，并置根端口 Retrain 位等链路重训，本机日志 `retrain=false`），做 post-Gen3 FLR 清掉 FWSEC/Booter/WPR2 残留；只把 XVE_B / XP3G 两个策略门留着不关），然后链到 `\EFI\30HX\DISPLAY.EFI`（同一 EFI 文件，按自身路径强制走显示阶段：显示解锁后、在门还开着时**再写一次 Gen3 策略/TLS**（因为显示阶段的 Booter 会把易失策略重置回 Gen2），最后 5 写清理 + NOFLR 交接进 Windows）。策略文件 `\EFI\40HX\GEN3.CFG`（默认 `CMP40HX_EFI_GEN3_V1=1`；`-NoEfiGen3` / GUI 取消勾选写 `=0`，退回单 EFI，只靠 Windows 任务设 Gen3）。在 RM 只报 Gen1/Gen2 的板子上也能在 UEFI 阶段拿到 Gen3（与第三方 Gen3 EFI 同一思路）。
- **PCIe Gen2 / Gen3 可切换** — Windows 任务 `CMP30HX-Gen3Speed` 仍保留（校验 / EFI Gen3 未开或没生效时兜底；默认 Gen3，失败回退 Gen2）；`scripts\set_pcie_gen.ps1 -Gen 2` 可切到只用 Gen2（从 Gen3 降级需重启生效）。任务有 **5 个触发器**（开机、开机+45s、登录+15s、登录+60s、睡眠/休眠唤醒后 `Power-Troubleshooter` 事件 1，同一参数），覆盖慢启动、登录后掉速和唤醒掉速；安装器默认关闭**快速启动**（`HiberbootEnabled=0`）和 **PCIe ASPM**（AC/DC=0），原值首次保存到 `C:\ProgramData\cmp-display\power-before-unlock.json`，卸载或 `-NoPowerTweaks` 时恢复。
- **烤机 / 监控** — `scripts\bench_gpu.py --stress 60`（可加 `--json`）：持续 FP32 负载，统计 min/avg/max 频率、功耗、温度、利用率、降频原因并给出 PASS / WARN / FAIL，用来验证 Gen3/稳定性和复现降频。
- **功耗预设** — `scripts\power_mode.ps1 -Limit 125|145` 切换功率墙（首次改前原值保存到 `power-limit-before.json`，`-Restore` / 卸载 / 救急恢复时还原）；锁频仍用 `performance_mode.ps1`（1500–2100 MHz）。
- **开机健康记录** — 任务 `CMP30HX-BootHealth`（开机 +70s）每次开机往 `work\boot-health.log` 追加一行：EFI 日志是否本次运行、`HANDOFF_READY`、显示 Attached/Active、驱动版本、PCIe 链路代际、SM 数，一眼看出哪次开机没成。
- **跑分 / 自检** — `verify_display.ps1`（显示 + Gen3 带宽）与 `scripts/bench_gpu.py`（FP32 跑分、负载频率/功耗、媒体 DLL、BAR1/ReBAR 状态）。
- **Secure Boot 自签（可选，默认关闭，高级）** — 勾选后安装器生成自签代码签名证书（`CN=CMP30HX-EFI-SelfSign`，保存在本地计算机个人证书存储）并给 ESP 上的显示 EFI 签名，公钥导出到 `C:\ProgramData\cmp-display\CMP30HX-SB.cer`；仍需自己进 BIOS 的 Key Management → Secure Boot → Authorized Signatures (db) → Append 追加该证书，之后才能开启 Secure Boot。**不会自动改 BIOS 的 Secure Boot 开关**。
- 全程不写 SPI 闪存、不写 OTP 熔丝；卸载脚本移除 EFI、启动项、计划任务与注册表设置，重启即回到未解锁状态。
- **发布包校验 / CI** — `Verify-Release.cmd`（`scripts\verify_release.ps1`）核对 zip 与 `SHA256SUMS.txt`；`.github/workflows/ci.yml` 在 push / PR 时自动做 Python 语法、PowerShell 语法、GUI C# 编译和 README 本地链接检查。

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

需要：Windows 10/11 64 位、已安装 **修改版（魔改）NVIDIA 驱动**（修改版即可，不限定版本或来源；**建议**优先用完整实测通过的 RainCandy 621.72，显示为 `NVIDIA CMP 30HX (RainCandy Technology)`、CPU-RM 模式；其它修改版也可以，行为可能不同；**官方原签驱动未跑通本显示解锁，换了可能 Code 43 / 设备 Error**）、能联网、**核显或另一张独立显卡**（安装和首次重启期间用它显示，出问题也能靠它恢复）。30HX 的 DP 口接好显示器：解锁前它不出图，可先用核显 / 副卡进系统，重启解锁后再把显示器换到 30HX 的 DP 口（或两块屏同时用）。不需要预装 Git / Python / Rust / GPU-Z，也不需要提前准备 VBIOS 文件。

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

- **高级选项 ▾**（右上角）— 默认折叠，只显示推荐默认值（开核关、ReBAR 关、自签关、EFI Gen3 开、Gen3 稳定性开）；点开后有 5 个复选框，按需调整。
- **开始安装**（左下角）— 打开安装器后不会自动开始安装；确认“高级选项”里的选项后点它开始。只想要卸载的话，打开后直接点右下角“恢复原状（卸载）”即可，不用先安装一遍（`--uninstall` / `--resume` / 拖入 `.rom` 启动时才会自动开始）。
- **开核：同时解锁 TPC/SM**（右上角，默认不勾选）— 默认按原厂 22 SM 安装。勾选后会在安装前弹出“开核提醒”；点“否”本次仍按 22 SM 安装。开核可能带来功耗/温度升高、跑分变低或个别卡不稳定。
- **ReBAR：8 GiB（实验性）**（右上角，默认不勾选）— 勾选后会在安装前弹出“ReBAR 提醒”；需要 BIOS 打开 Above 4G Decoding 并留出 8 GiB 对齐的空闲 MMIO 空间，否则 EFI 会跳过（保持原 BAR）。万一开启后系统进不去，可在 WinRE 里删除 ESP 的 `\EFI\40HX\REBAR.CFG` 或重跑安装器取消勾选。不需要 ReBAR 就保持不勾选（或传 `--no-rebar`）。
- **Secure Boot：自签 EFI（高级）**（右上角，默认不勾选）— 勾选后会在安装前弹出提醒：安装器会给 ESP 上的显示 EFI 自签，并提示你到 BIOS 里追加 `CMP30HX-SB.cer`。不勾选则保持未签名（Secure Boot 需关闭）；不需要就保持不勾选（或传 `--no-sign-efi`）。
- **EFI Gen3 阶段（推荐）**（右上角，默认勾选）— 写 `\EFI\40HX\GEN3.CFG=1`：`BOOTX64.EFI` 先做 EFI 阶段 Gen3（4 门 + 策略/TLS + post-FLR）再链到 `DISPLAY.EFI` 做显示解锁。不勾选则写 `=0`，只用 Windows 任务设 Gen3；命令行 `--efi-gen3` / `--no-efi-gen3`，脚本 `-NoEfiGen3`。
- **Gen3 稳定性：关快速启动 + ASPM**（右上角，默认勾选）— 安装时关闭快速启动和 PCIe ASPM（原值保存到 `power-before-unlock.json`，卸载时恢复）；不勾选传 `-NoPowerTweaks`，不改这两项；命令行 `--power-tweaks` / `--no-power-tweaks`。
- **状态卡片 / 刷新状态** — 顶部白色卡片显示 4–5 行摘要：30HX 设备名与 PnP 状态、驱动版本 + 签名（NVIDIA 原签 / 修改版，建议 RainCandy 621.72 但不强制）+ 显示 Attached/Active + 当前频率、PCIe 链路（`CMP30HX-Gen3Set.exe --status`，如 `Gen3 x16（max Gen3 / cap Gen3）`）、快速启动/ASPM + 最近一次自检 `PASS`、计划任务状态和触发器数量；点“刷新状态”重新读取（脚本 `scripts\status_summary.ps1 -Compact`，不加 `-Compact` 是完整版，均可手动运行）。
- **跑分/自检** — 依次运行 `verify_display.ps1` 和 `bench_gpu.py`，输出实时日志。
- **检查与修复** — 直接运行 `scripts\check_and_fix.ps1`（桌面生成报告，见下文）。
- **收集报告** — 调用 `scripts\collect_reports.ps1`：把最新的桌面报告（检查与修复 / 诊断报告）、`work` 日志（`report-*` / `checkfix-*` / `setup-gui-*.log`）、`gen3-set.log`、`display-autostart.log`、`verify-last.txt`、`power-before-unlock.json`、实时 `status-summary.txt` 和 `nvidia-smi.csv` 打包成桌面的 `CMP30HX-报告包-日期.zip`，发给作者即可。
- **救急恢复** — 确认后调用 `scripts\emergency_restore.ps1`（不依赖 EFI / 驱动 / Python，WinRE / 安全模式也能用；根目录也有 `Emergency-Restore.cmd`）：删 `CMP30HX-*` 任务、移 ESP 上的 `BOOTX64.EFI` / `DISPLAY.EFI` 和 `TPC/REBAR/GEN3.CFG`、清 `BootNext` 与 `CMP30HX NOFLR Display` 固件项、还原注册表备份并移除 profile 键值、还原快速启动 / PCIe ASPM 原值；完成后提供“立即重启 / 稍后重启”。保留 `vbios.rom` 与自签证书。
- **切 Gen3 / 切 Gen2** — 调用 `scripts\set_pcie_gen.ps1 -Gen 3|2`；切 Gen2 会先确认，从 Gen3 降级需重启生效。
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
# 可选：启用 8 GiB ReBAR（实验性；默认关）
powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -StockVbios <你的.rom> -Rebar
# 切换 PCIe 目标：Gen3（默认，失败回退 Gen2）或只用 Gen2（从 Gen3 降级需重启）
powershell -ExecutionPolicy Bypass -File .\scripts\set_pcie_gen.ps1 -Gen 2
# 跑分 / 硬件自检（FP32、SM 数、媒体 DLL、BAR1/ReBAR）
python .\scripts\bench_gpu.py
# 可选：Secure Boot 自签 EFI（高级；装好后还需把 CMP30HX-SB.cer 追加到 BIOS db）
powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -StockVbios <你的.rom> -SignEfi
# 恢复原状
powershell -ExecutionPolicy Bypass -File .\scripts\uninstall_display.ps1
# 烤机 / 监控（60 秒，可加 --json）
python .\scripts\bench_gpu.py --stress 60
# 功耗墙 145 W（最大）/ 恢复默认
powershell -ExecutionPolicy Bypass -File .\scripts\power_mode.ps1 -Limit 145
powershell -ExecutionPolicy Bypass -File .\scripts\power_mode.ps1 -Restore
# GUI 命令行模式（不开窗）
.\CMP30HX-Setup.exe --status
.\CMP30HX-Setup.exe --self-test
.\CMP30HX-Setup.exe --collect
# 核对发布包 SHA-256（对照 SHA256SUMS.txt）
.\Verify-Release.cmd
```

脚本参数与流程见 [`scripts/README.md`](scripts/README.md)。`CMP30HX-Setup.exe` 支持 `--uninstall`、`--yes`、`--tpc`、`--no-tpc`、`--rebar`、`--no-rebar`、`--sign-efi`、`--no-sign-efi`、`--efi-gen3`、`--no-efi-gen3`、`--power-tweaks`、`--no-power-tweaks`、`--resume`；控制台版是 `OneClick-Install.cmd`（`-NoEfiGen3` 关闭 EFI Gen3 阶段）；`build_and_install.ps1` / `install_display.ps1` 还支持 `-NoPowerTweaks`（不关闭快速启动 / PCIe ASPM）。

## 开核（可选，默认关）

- 策略文件为 EFI 分区上的 `\EFI\40HX\TPC.CFG`：`CMP30HX_TPC_UNLOCK_V1=1` 开启，`=0` 关闭（原厂 22 SM）。安装器总是显式写入该文件，默认写 `=0`。
- 命令行开启用 `-TpcUnlock` / `--tpc`；`-NoTpcUnlock` / `--no-tpc` 仍被接受，与默认行为一致，保留用于兼容旧调用。
- 属于动态判定：只清**非缺陷、非 CP 禁用** TPC 的禁用位（缺陷 / CP 禁用的 TPC 不会被打开）。
- 自动抓取 VBIOS 后的 `--resume` 续装会带上第一次运行时的选择（`--tpc` 或 `--no-tpc`）。
- 开启后日志出现 `tpc_unlk=1 sms=24`，关闭时为 `tpc_unlk=0 sms=22`。详见 [`efi/README.md`](efi/README.md)。

## ReBAR（可选，默认关，实验性）

- 策略文件为 EFI 分区上的 `\EFI\40HX\REBAR.CFG`：`CMP40HX_REBAR_V1=1` 启用，`=0` 关闭（安装器默认写 `=0`）；EFI 也接受加载项 `--experimental-rebar`。
- 启用后 EFI 在自身解锁末尾尝试把 30HX 的 BAR1 重定位到 8 GiB 对齐的 64 位 MMIO 窗口（`nvidia-smi -q -d MEMORY` 的 `BAR1 Memory Usage Total` 会从默认的几十 MiB 变成约 8192 MiB）。需要 BIOS 打开 **Above 4G Decoding**；找不到合适的空闲窗口时 EFI 日志记录 `CMPUNLOCKER-REBAR: SKIPPED ...` 并保留原 BAR，不影响其他功能。
- 本仓库只在测试机 MSI H81M-E33 上验证了「默认关 + REBAR.CFG=0」路径（BAR1=64 MiB），**未实测 8 GiB 生效**；属于上游 cmpunlocker 的实验功能。
- 回滚：重跑安装器取消勾选，或删除 `\EFI\40HX\REBAR.CFG`（或改成 `=0`）；卸载脚本也会删除它。若开启后 Windows 进不去，用 WinRE 删除该文件即可恢复原 BAR。

## EFI 阶段 Gen3（两级 EFI，默认开启）

- 背景：Windows 任务 `CMP30HX-Gen3Speed`（`CMP30HX-Gen3Set.exe --gen 3`，走 `\\.\NvAdminDevice` → RM `BUS_SET_PCIE_SPEED(3)`）和第三方工具的“Windows Gen3”是同一机制；但在一些主板上 RM 只报告 `max=Gen1/Gen2`（例如 X99 报告里的 `RM reports max=Gen1 / cap=Gen1`，而 EFI 阶段 `LCAP=00453d02` 是 Gen2 能力），此时 Windows 侧请求会被拒绝，只有在 UEFI 阶段打开 `XVE_B_PLM` / `XP3G_PLM0` 并写 Gen3 策略/TLS 才能训练到 Gen3。
- 做法：同一个 EFI 文件复制成两份：`\EFI\30HX\BOOTX64.EFI`（阶段 1，启动项指向它）和 `\EFI\30HX\DISPLAY.EFI`（阶段 2）。`\EFI\40HX\GEN3.CFG` = `CMP40HX_EFI_GEN3_V1=1` 时，`BOOTX64.EFI` 使用 4 门负载（`DEBUGCTRL_PLM`、`FLOORSWEEP_PLM`、`XVE_B_PLM`、`XP3G_PLM0`），运行上游 cmpunlocker 的 Gen3 策略/TLS 阶段（XVE/XP3G/`LnkCtl2.TLS`，含根端口；随后置根端口 Link Control Retrain 位、最多轮询约 0.6 s 等链路到 Gen3，日志 `CMPUNLOCKER-FUSE: RESULT ... retrain=true/false`；本机两阶段都是 `retrain=false`，实际链路训练仍由 Windows 任务完成），然后执行 post-Gen3 FLR 清掉 FWSEC/Booter/WPR2 残留（关回 DEBUGCTRL/FLOORSWEEP，但**保留 XVE_B/XP3G 门开着**），再链到 `DISPLAY.EFI`；`DISPLAY.EFI` 按自身路径强制走显示阶段（5 写负载、NOFLR 显示解锁、无 FLR）：显示阶段跑完显示解锁后，如果发现 XVE_B/XP3G 门仍开着（阶段 1 留下的），再写一次 Gen3 策略/TLS（显示阶段自己的 Booter 会把易失策略重置回 Gen2，所以必须在这里重写），最后做 5 写清理并链 Windows。
- 阶段 1 的日志写 `CMPUNLOCKER-GEN3STAGE: READY Full (chaining to DISPLAY.EFI)`，**不写** `HANDOFF_READY`；只有阶段 2 的日志写 `HANDOFF_READY`。这样如果阶段 2 失败退回固件（`BootOrder` 仍是 Windows 第一），`CMP30HX-DisplayBootNext` 看到最新日志没有 `HANDOFF_READY` 就不会继续布防，避免启动循环。
- `GEN3.CFG=0`（`-NoEfiGen3` / GUI 取消勾选）时 `BOOTX64.EFI` 直接走显示阶段（等价旧版单 EFI），Gen3 只靠 Windows 任务；`Check-And-Fix` 会读取 / 补写 `GEN3.CFG`（有 `DISPLAY.EFI` 默认写 `=1`，旧版单 EFI 写 `=0`），缺 `DISPLAY.EFI` 时从 `BOOTX64.EFI` 补齐，并解析上一份日志里的 Gen3 阶段结果（`POST_GEN3 Ok/FAILED`、`gpu_tls`、`port_tls`、`READY`）。
- 备注：实测发现（1）阶段 2 自己的 Booter 会把阶段 1 写的 Gen3 策略重置回 Gen2（`LCAP=00453d02 gpu_tls=false`）；（2）阶段 1 若不做 post-FLR 清残留直接链阶段 2，阶段 2 会因为 WPR2 还开着 `TRANSACTION Err(NOT_READY)` 中止、驱动 Code 43。所以最终做法是“阶段 1 做 FLR 并把 XVE_B/XP3G 门留着开 → 阶段 2 Booter 后用还开着的门重写 Gen3 策略/TLS”。Gen3 阶段会做 FLR 清残留，因此它不能与 NOFLR 显示解锁放在同一级 EFI 里；这里拆成两级（NOFLR 显示阶段本身不做 FLR）。负载与策略代码来自本仓库开源补丁（4 门负载由 `efi/make_payload.py --gen3` 生成，SHA-256 `56e5addb…`，与第三方 `v67-tu11x-four-plm.bin` 相同布局），没有打包第三方闭源 EFI。

## Secure Boot 自签（可选，默认关闭，高级）

- 默认不签名，**Secure Boot 需关闭**（未签名 EFI 会被固件拦截）。勾选 GUI 的“Secure Boot：自签 EFI（高级）”或传 `-SignEfi` / `--sign-efi` 后：安装器在本地计算机个人证书存储创建（或复用）自签代码签名证书 `CN=CMP30HX-EFI-SelfSign`（RSA 2048 / SHA-256，10 年），用它给 ESP 上的 `\EFI\30HX\BOOTX64.EFI` 签名，并把公钥导出到 `C:\ProgramData\cmp-display\CMP30HX-SB.cer`。
- **追加证书需要手动做**：进 BIOS → Key Management → Secure Boot → Authorized Signatures (db) → Append，选择 `CMP30HX-SB.cer`（可先复制到 U 盘或 ESP），保存后开启 Secure Boot。不同主板菜单名不同；db 菜单灰色时通常要先清除 PK / 进入 Setup Mode，改完再恢复。本仓库**不会**自动修改 BIOS 的 Secure Boot 设置、也不会自动写 db。
- 重装 / 更新 EFI 时保留同一张证书（在本地计算机个人证书存储里，卸载不删除，`CMP30HX-SB.cer` 也保留），所以 BIOS 里已追加的证书继续有效；**不要从 Windows 证书存储里删掉它**，否则重签会换新证书、需要重新追加。
- 签名后的 EFI 大小 / SHA-256 与未签名测试构建不同（属正常）；`Check-And-Fix` 会显示 ESP EFI 的签名状态与主题（`CN=CMP30HX-EFI-SelfSign`）。
- 未在 Secure Boot 开启状态下实测（测试机 Secure Boot 一直关闭）；自签 + 导出 `.cer` + 签名校验已实测（证书 EKU 为 Code Signing，PE 签名者主题正确）。个别老主板对自签证书 / SHA-256 支持不同；如果开启后无法启动，先关闭 Secure Boot，或重装不勾选自签并恢复关闭 Secure Boot 的用法。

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
| `\EFI\40HX\REBAR.CFG` 缺失 / 内容不对 | 写回 `CMP40HX_REBAR_V1=0`（关闭 ReBAR）；已显式 `=1` 的保持不动 |
| `\EFI\40HX\GEN3.CFG` 缺失 / 内容不对 | 有 `DISPLAY.EFI` 时写回 `CMP40HX_EFI_GEN3_V1=1`（EFI Gen3 阶段）；旧版单 EFI（无 `DISPLAY.EFI`）时写 `=0` |
| EFI Gen3 阶段开启（`GEN3.CFG=1`）但缺少 `\EFI\30HX\DISPLAY.EFI` | 从 `BOOTX64.EFI` 复制补齐（两者是同一个 EFI 文件） |
| GPU 显示 profile 的 17 个注册表键 | 补齐 / 纠正 |
| 残留旧键 / 高危键 | 删除 `DevicesConnected`、`RmDisableGsp`、`RmDisableDisplay`、`EdidLock` 及 `RmDisableSec2` 等 |
| `vbios` 覆盖缺失或与 `30hx-display-override-final.rom` 不一致 | 按安装文件重写 |
| `CMP30HX-DisplayBootNext`、`CMP30HX-Gen3Speed`、`CMP30HX-BootHealth` 任务 | 缺失则重注册；被禁用则启用；旧安装的 Gen3 任务补齐延迟重试与睡眠唤醒触发器（`Power-Troubleshooter` 事件 1） |
| 冲突第三方任务（Gen2 AIO / rommel / CMP30HXUnlocker / AutoHeal 等） | 禁用（不动本仓库的四个任务） |
| 其它解锁工具残留的固件启动项（如 `CMP30HX Unlock` → `\EFI\CMP30HX\CMP30HX.EFI`） | 先把固件启动项列表存到 `work\bcd-firmware-before-*.txt`，再删除这些项（保留 `CMP30HX NOFLR Display`、Windows Boot Manager） |
| 其它解锁工具残留的 ESP 目录（`\EFI\CMP30HX*`、`\EFI\30HXG3TEST`、`\EFI\CMPUNLOCKER` 等） | 备份到 `work\backup\esp-leftover-*\` 后移除（不动本仓库的 `\EFI\30HX`、`\EFI\40HX`） |
| `BootNext` 没布防 | 重新执行 `display_bootnext_arm.py` |
| PCIe 没到 Gen3 | 立刻用 `CMP30HX-Gen3Set.exe --gen 3 --wait 20 --fallback-gen2` 尝试拉起：Gen3 不行（插槽/芯片组/延长线只到 Gen2 或 Gen3 训练超时）会自动回退到 **Gen2 x16（约 6 GB/s）**；若用 `set_pcie_gen.ps1 -Gen 2` 设了 Gen2 模式，则保留该设置并按 `--gen 2` 处理（从 Gen3 降级需重启，RM 不支持在线降级）。失败时区分两类：**RM 报 `max=Gen1/cap=Gen1`** → 按 EFI 日志 `LCAP` 提示插槽/转接卡/延长线/BIOS 限制；**`max=Gen3/cap=Gen3` 但 `cur=Gen1`** → 提示是 Windows 训练/请求没成功（重跑/重启并看 `gen3-set.log`）。`RMPcieLinkSpeed=0x80000009`（旧 Gen2 方案/越南 Gen2 锁速）会提示并纠正为 5。`CMP30HX-Gen3Speed` 旧安装会补齐延迟重试触发器（开机+45s、登录+60s） |
| 驱动 / 显示状态 / EFI 日志判读 | 读出本次 EFI 日志的 profile、`HANDOFF_READY` 等标记；检测到 30HX 设备状态非 OK（驱动未加载 / 可能 Code 43）、nvidia-smi 无法通信、与实测环境不同的驱动（如改名成 GTX 1660 SUPER）、`Display Active` 非 Enabled、EFI 没交接成功时给出明确提示；读取 `CMPUNLOCKER-REBAR` 日志与 BAR1 判断 ReBAR 是否生效，并列出媒体引擎用户态 DLL（`nvcuvid.dll` / `nvEncodeAPI64.dll`） |

### ② 生成只读诊断报告

桌面生成 `CMP30HX-诊断报告-日期.txt`（备份在 `C:\ProgramData\cmp-display\work\report-*.txt`），包含：

- 系统 / UEFI 或 Legacy 启动 / Secure Boot / `powercfg /a`
- 显示设备、`nvidia-smi` 关键字段（GSP Firmware Version、Display Active）
- GPU 注册表：`vbios` 长度与 SHA-256、全部 RM 键、残留旧键、高危键
- ESP 上的 `BOOTX64.EFI`、`TPC.CFG`、`\EFI\40HX\LOGS` 列表与最新 EFI 日志前 30 行 + 末尾 30 行 + 标记检查（`HANDOFF_READY`、`FLR=off`、`CMPUNLOCKER-DISPLAY`、`CMP30HX-GEN3` 等；临时挂载 ESP，读完立即卸载）
- `bcdedit` 固件启动项、`CMP30HX-*` 计划任务状态、`gen3-set.log` / `display-autostart.log` / `verify-last.txt` / 最新安装日志
- 最新 EFI 日志（显示阶段）前 30 行 + 末尾 30 行 + `[检查]` 标记；上一份日志（Gen3 阶段）的 `CMPUNLOCKER-GEN3STAGE` / `POST_GEN3` / `gpu_tls` / `port_tls` 标记
- Windows 事件日志：最近 48 小时 WHEA / PCIe 相关警告与错误（最多 10 条；Kernel-PnP 仅保留 10DE/PCI 设备）；`work\boot-health.log` 最近 10 行
- 自动跑一次 `verify_display.ps1`，并跑一次 `bench_gpu.py`（FP32 跑分、SM 数、负载频率/功耗、媒体 DLL、BAR1/ReBAR，约 2 秒）
- BAR1 / ReBAR 状态（`REBAR.CFG`、EFI 日志 `CMPUNLOCKER-REBAR` 行、`nvidia-smi -q -d MEMORY`）、媒体引擎 DLL 检查、ESP EFI 签名状态（是否签名 / 签名者主题）
- **自动判读**：Secure Boot 是否开启；最新 EFI 日志时间与本次开机时间对比（EFI 是否运行过）；GSP 是否 N/A；Display Active；是否有高危键

### ③ 只能人工处理的（会列在“需人工”里）

- **Secure Boot 开启** → 进 BIOS 关闭（未签名 EFI 会被固件拦截）；或重跑安装器勾选“Secure Boot 自签 EFI”，再把 `C:\ProgramData\cmp-display\CMP30HX-SB.cer` 加入 BIOS 的 Authorized Signatures (db) 后重启
- **Legacy / CSM 启动** → 改纯 UEFI 后重装
- **主板不执行 `BootNext`（X99 等老主板常见）** → 重启按启动菜单键手动选 `CMP30HX NOFLR Display` 验证，或在 BIOS 里把该启动项置顶
- **ESP 没有 `BOOTX64.EFI` / `DISPLAY.EFI` / 安装文件缺失** → 重跑 `CMP30HX-Setup.exe`（或先跑一次 `Check-And-Fix.cmd`，它会补齐 `DISPLAY.EFI`）
- **EFI 日志缺 `HANDOFF_READY`** → EFI 跑了但交接失败，附诊断报告
- **检测到与实测环境不同的驱动（如 30HX 在系统里显示为 GTX 1660 SUPER）** → **本解锁需要修改版（魔改）驱动**（**RainCandy 621.72 只是建议，不是必须**——它完整实测通过，显示为 `NVIDIA CMP 30HX (RainCandy Technology)`，Atheros 改签，CPU-RM；其它可用的修改版驱动也可以）；**官方原签驱动未跑通（装后可能 Code 43 / 设备 Error）**，不要在解锁状态下换官方驱动。不同修改版驱动的显示 / 链路行为可能不同，DP 不亮或只有 Gen1 时建议优先对照实测同款 RainCandy 621.72
- **30HX 设备状态不是 OK（驱动没加载 / 可能为 Code 43）** → nvidia-smi 无法通信、`NvAdminDevice` 不可用，Gen3/Gen2 都设不了，但这不影响 EFI 解锁；请先在设备管理器看错误代码，换回之前能用的修改版驱动，或重装实测同款 RainCandy 621.72 修改版驱动（显示名 `NVIDIA CMP 30HX (RainCandy Technology)`），重启后重跑本工具
- **RM 报告插槽 / 芯片组 / 延长线只支持 PCIe Gen1 / Gen2** → 只到 Gen2 时工具会自动回退设成 Gen2 x16（约 6 GB/s，够用）；想要 Gen3 需把 30HX 插到主板直连的 PCIe x16 主插槽（不用延长线 / 转接卡），BIOS 里 PCIe 速率设为 Auto / Gen3；只到 Gen1 时只能换插槽 / 平台。若 EFI 日志里 `LCAP` 显示链路本身支持 Gen2/Gen3（如 `00453d02`）但 RM 只报 Gen1，工具会提示更像插槽 / 转接卡 / 延长线 / BIOS 限制；若 `LCAP` 也只到 Gen1，则提示更像插槽 / BIOS 把链路锁在 Gen1。
- **RM 显示能力为 Gen3（`max=Gen3/cap=Gen3`）但当前仍是 Gen1** → 能力没问题，是 Windows 训练/请求没成功（`SET_PCIE_SPEED` 被拒绝 `0x56/0x40`、驱动未就绪、安全软件拦截，或刚休眠恢复/省电掉速）：重跑 `Check-And-Fix.cmd` 或重启后再试，并看 `gen3-set.log`；安装器默认关闭快速启动和 PCIe ASPM、`CMP30HX-Gen3Speed` 有延迟重试触发器来减少这种情况。
- **`REBAR.CFG=1` 但 ReBAR 未生效（EFI 日志 SKIPPED/FAILED 或 BAR1 仍很小）** → 可能 BIOS 未开 Above 4G Decoding，或没有 8 GiB 对齐的空闲 64 位 MMIO 空间；原 BAR 不受影响，不需要 ReBAR 可重跑安装器取消勾选
- **EFI Gen3 阶段的 post-Gen3 FLR 失败（上一份日志 `CMPUNLOCKER-FLR: POST_GEN3 FAILED`）** → 本次 EFI 会退回固件直接启动 Windows（没有显示解锁）；把诊断报告发给作者，或重装时用 `-NoEfiGen3` / 取消勾选“EFI Gen3 阶段”退回单 EFI（Gen3 只靠 Windows 任务）
- **EFI 已运行但 `Display Attached=No` / `Display Active=Disabled`** → 确认显示器线插在 30HX 的 DP 口（机器上还有别的显卡时容易插错）

> 不刷写 SPI / 熔丝、不改 `BootOrder`、不动驱动文件；日志里的用户名会自动脱敏。修复过程与结果同时写入桌面 `CMP30HX-检查与修复-日期.txt`。

管理员 PowerShell 等价命令：`powershell -ExecutionPolicy Bypass -File scripts\check_and_fix.ps1`

## 兼容性与已知限制

- 仅在 ASUS CMP 30HX（`90.16.58.00.21`）+ 驱动 `621.72` + 微星 H81 上完整实测；其它品牌、板型、驱动、VBIOS 需自行验证。
- 其它 30HX VBIOS 按结构自动适配，没有逐一实测。若日志出现 `… needs a dedicated adapter`，说明这份 VBIOS 缺少预期结构，需要提供该卡 `.rom` 加适配。
- 已验证环境使用的是 CPU-RM 模式（`EnableGpuFirmware=0`、`RmDisableGspLoad=1`）；注册表里不要设置 `RmDisableSec2` / `RMDisableAcr` / `RmAllowPrivSecDisabled` / `RmDisableFsp` / `RmDisableGsp`（测试中曾导致蓝屏循环）。
- 如果主板插槽或延长线本身只有 PCIe 2.0，Gen3 任务会记录 `limited to PCIe Gen2` 并退出，不会反复重试。
- **需要修改版（魔改）驱动（RainCandy 621.72 只是建议，不是必须；其它修改版也可以）**：实测环境是 RainCandy 621.72 修改版（显示为 `NVIDIA CMP 30HX (RainCandy Technology)`，非 NVIDIA 原签，CPU-RM）；官方原签 621.72 在解锁状态下设备报 Error（可能为 Code 43）、`nvidia-smi` 无法通信，本解锁未在官方驱动上跑通（目前仅一例反馈，原因未定位）。
- 如果机器上装过 `ngthaihoc/CMP30HXmodtoGEN2` 等 Gen2 方案，其开机任务可能把链路重新锁回 Gen2（注册表 `RMPcieLinkSpeed=0x80000009`），建议先卸载或停用（`Check-And-Fix` 会把 `0x80000009` 纠正为 5 并提示）。
- 安装器默认关闭快速启动（`HiberbootEnabled=0`）和 PCIe ASPM（AC/DC=0），原值保存在 `C:\ProgramData\cmp-display\power-before-unlock.json`，卸载时（或 `-NoPowerTweaks`）恢复；这两项只为减少 Gen3 掉速，不改变硬件能力上限。`CMP30HX-Gen3Speed` 有 4 个触发器：开机、开机+45s、登录+15s、登录+60s（同一参数，重叠时按默认策略跳过）。
- ReBAR 8 GiB 是可选实验功能，测试机（H81M-E33）未实测生效；开启前确认 BIOS 有 Above 4G Decoding / 大 MMIO 窗口，并知道怎么在 WinRE 删除 `\EFI\40HX\REBAR.CFG`。
- NVDEC / NVENC 只做了 EFI 熔丝影子清理与用户态 DLL 存在检查，没有做硬件编码 / 解码实测。
- **Secure Boot 自签（可选）不会自动改 BIOS**：只生成自签证书并签名 EFI、导出 `CMP30HX-SB.cer`，需要你手动在 BIOS Key Management → Authorized Signatures (db) 追加证书（db 菜单灰色通常要先清 PK / 进入 Setup Mode）。测试机 Secure Boot 一直关闭，未在 Secure Boot 开启状态下实测；对自签 / SHA-256 支持不同的老主板可能仍需关闭 Secure Boot。
- 核心频率：满载 1905–1920 MHz 属原厂 boost 上限（`nvidia-smi` 的 `Max Clocks 2100 MHz` 只是频率表最高项；PROG / P-State 时钟表与原厂 ROM 无差异，强制 `-lgc 2100,2100` 仍约 1905 MHz，满载约 100 W / 125 W、无降频）。`bench_gpu.py` 可复测。
- EFI 阶段 Gen3（两级 EFI）默认开启。若某主板 / 延长线在 Gen3 阶段不稳定，可用 `-NoEfiGen3`（GUI 取消勾选“EFI Gen3 阶段”）关闭，退回单 EFI + Windows 任务；阶段 1 失败会退回固件启动 Windows（不会启动循环，见上文）。
- EFI 阶段 Gen3 在本机（H81）实测结果：阶段 1 日志 `LCAP=00453d03 gpu_tls=true port_tls=true`、`POST_GEN3 Ok`、`READY`；阶段 2 日志同样 `LCAP=00453d03 gpu_tls=true port_tls=true`（重写策略成功）、`HANDOFF_READY Full`、显示/驱动正常。但**链路速度训练在本机仍由 Windows 任务完成**（`gen3-set.log` 当次开机仍是 `cur=Gen1 x16 → SET_PCIE_SPEED(3) → Gen3 x16`，约 7–9 秒；最新构建 624,128 字节在 EFI 两阶段都尝试了 Retrain 位的链路重训，日志 `retrain=false`，未能在 EFI 内训练到 Gen3）；在 RM 只报 Gen1/Gen2 的板子（X99 报告）上，EFI 策略是否能让 RM 允许/自动训练到 Gen3 **尚未在该机器实测**，需要拿这份报告/新版到那台机器上验证。
- 高刷闪屏、DVI 口实测、其它 VBIOS 是当前主要未覆盖项。

## 文档

| 文档 | 内容 |
|---|---|
| [`CHANGELOG.md`](CHANGELOG.md) | 版本更新记录 |
| [`Check-And-Fix.cmd`](Check-And-Fix.cmd) / [`scripts/check_and_fix.ps1`](scripts/check_and_fix.ps1) | 检查与修复（合一）：自动修复 + 生成只读诊断报告 |
| [`Emergency-Restore.cmd`](Emergency-Restore.cmd) / [`scripts/emergency_restore.ps1`](scripts/emergency_restore.ps1) | 救急恢复：不依赖 EFI / 驱动 / Python 的应急回滚（WinRE / 安全模式可用） |
| [`Verify-Release.cmd`](Verify-Release.cmd) / [`scripts/verify_release.ps1`](scripts/verify_release.ps1) | 核对发布 zip 与 `SHA256SUMS.txt` 的 SHA-256 |
| [`README.en.md`](README.en.md) | English README |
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
| [rommel193911-sudo/cmp30hx-unlocker](https://github.com/rommel193911-sudo/cmp30hx-unlocker) | 30HX 的 PCIe Gen3 / ReBAR / NVDEC / 动态开核（单文件） | 不做显示输出；本仓库现已自带 ReBAR（可选）/ NVDEC·NVENC / Gen2·Gen3 切换 / 跑分自检，无需混用（它的启动项与 BootOrder / EnableGpuFirmware 改动会和本方案冲突） |
| [ngthaihoc/CMP30HXmodtoGEN2](https://github.com/ngthaihoc/CMP30HXmodtoGEN2) | 30HX / 40HX 的 PCIe Gen2 x16、游戏与反作弊优化 | 互补；其 Gen2 开机任务与本仓库的 Gen3 互斥 |

## 来源与致谢

本仓库内容（核心为原创的 30HX NOFLR 交接思路与显示解锁适配，另含 VBIOS 补丁生成器、一键安装 / 还原工具等工程实现）采用 GPL-2.0。UEFI 层与显示解锁思路参考 Cyridd/cmpunlocker（MIT）、physicsdolphin/nv-uefi-unlocker（GPL-2.0）、cat3399/cmp40hx-display-unlock 等；注册表 `vbios` 覆盖与 RM 键（`RMDisableOptimalPowerForPadlinkPll`、`RMI2cValidatedPortMask` 等）沿用上述项目的做法。第三方组件与许可见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) 与 [`licenses/`](licenses/)。本仓库采用 GPL-2.0，转载或二次打包时请遵循许可证并保留出处；方便的话也欢迎附上本仓库链接。

## 免责声明

- 本项目用于硬件研究与个人使用，属于测试版。
- 使用风险自负；出问题可重启或运行 `uninstall_display.ps1`（“恢复原状”）回到未解锁状态。
- 修改引导项或 GPU 注册表存在系统无法启动、黑屏或死机的风险，请保留核显 / 第二张显卡或恢复 U 盘。
- 开核可能让功耗、温度升高，跑分变低，或让个别显卡不稳定。
- 未修改 NVIDIA 驱动文件、未刷写 SPI、未烧写熔丝；NVIDIA 的许可、保修与支持条款可能受到影响。
