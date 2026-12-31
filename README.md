# 30HX 解锁工具 — CMP 30HX 显示输出解锁 + PCIe Gen3 一键安装（Windows）

[English README](README.en.md)

面向 NVIDIA CMP 30HX（TU116，`10de:2189`，6 GiB）的纯软件显示解锁与 PCIe Gen3 工具：点亮 DP / DVI、把链路切到 Gen3 x16、可选 TPC/SM 开核（22 → 24 SM），并提供一键安装 / 恢复、检查修复、救急恢复、烤机监控。**不刷写 VBIOS、不写熔丝、不改驱动文件。**

> **本仓库原创**：30HX（TU116）的 NOFLR 交接与显示适配——2 MiB Booter staging 窗口、最小 5 写易失显示 payload、只补显示表不碰时钟表的 VBIOS 覆盖。原理与证据见 [`docs/NOFLR.md`](docs/NOFLR.md)、[`docs/FINDINGS.md`](docs/FINDINGS.md)。

## 功能一览

| 功能 | 说明 |
|---|---|
| 显示输出（DP / DVI） | EFI 打开显示引擎 / 显示熔丝影子，Windows 用 `vbios` 注册表覆盖补回显示表；DP（J1）实测点亮，DVI（J5）表已补但未接屏实测 |
| PCIe Gen3（两级 EFI，默认开） | `BOOTX64.EFI` 做 Gen3 阶段（4 门 + GPU/根端口 TLS=3 + Retrain 轮询 + post-Gen3 FLR）→ `DISPLAY.EFI` 做 NOFLR 显示解锁并重写 TLS → Windows；另有 `CMP30HX-Gen3Speed` 任务兜底（5 个触发器：开机、开机+45s、登录+15s、登录+60s、睡眠唤醒后） |
| Gen3 稳定性 | 默认关闭快速启动与 PCIe ASPM（原值存 `power-before-unlock.json`，卸载 / `-NoPowerTweaks` 恢复）；`CMP30HX-BootHealth` 每次开机写一行健康记录到 `work\boot-health.log` |
| TPC/SM 开核（可选，默认关） | 勾选或 `-TpcUnlock` 才把 22 SM 解到 24 SM |
| ReBAR 8 GiB（可选，默认关，实验性） | `-Rebar` 写 `REBAR.CFG=1`；需要 BIOS Above 4G Decoding + 空闲 8 GiB MMIO，否则 EFI 跳过；本机未验证生效 |
| 视频引擎 | EFI 熔丝阶段清 NVDEC / NVENC / VIDEO 禁用影子；`bench_gpu.py` 检查用户态 DLL（未做硬件编解码实测） |
| Secure Boot 自签（可选，高级） | `-SignEfi` 自签 ESP 上的 EFI，导出 `CMP30HX-SB.cer`；需手动把证书加入 BIOS Authorized Signatures (db) |
| 烤机 / 监控 | `bench_gpu.py --stress N [--json]`：持续 FP32 负载，统计频率 / 功耗 / 温度 / 利用率 / 降频原因，输出 PASS / WARN / FAIL |
| 功耗预设 | `power_mode.ps1 -Limit 125\|145`（`-Restore` 恢复），配合 `performance_mode.ps1` 锁频 |
| 检查与修复 | `Check-And-Fix.cmd`：自动修正常见问题 + 生成桌面诊断报告（含 EFI 日志、WHEA/PCIe 事件、boot-health、跑分） |
| 收集报告 / 救急恢复 | 一个 zip 打包所有报告与日志；`Emergency-Restore.cmd` 不依赖 EFI / 驱动 / Python（WinRE 可用） |
| 界面（GUI v1.1.0） | `CMP30HX-Setup.exe`，显示名 **30HX 解锁工具**：状态卡片、进度条、高级选项折叠、关于 / 检查更新、悬停提示、记住选项、命令行模式 |

## 环境要求

- Windows 10/11 64 位，管理员权限
- **已安装 30HX 的修改版（魔改）驱动**（必须）：**官方原签驱动未跑通本显示解锁**（解锁状态下设备 Error，可能 Code 43）。**建议**用完整实测通过的 RainCandy 621.72（显示为 `NVIDIA CMP 30HX (RainCandy Technology)`，CPU-RM）；其它可用的修改版驱动也可以，行为可能不同
- **核显或另一张独立显卡**（安装和首次重启期间用它显示，出问题也能靠它恢复）
- 30HX 的 DP 口接好显示器（解锁前它不出图）
- 能联网（首次会自动下载工具链）；不需要预装 Git / Python / Rust / GPU-Z / VBIOS 文件

## 快速开始

1. 从 [Releases](https://github.com/wen111222333/cmp30hx-display-unlock/releases/latest) 下载 `cmp30hx-display-unlock.zip`，用 `Get-FileHash .\cmp30hx-display-unlock.zip -Algorithm SHA256` 或 `Verify-Release.cmd` 对照 `SHA256SUMS.txt`，解压到本地文件夹（不要在压缩包里直接双击）。
2. 管理员运行 `CMP30HX-Setup.exe`（30HX 解锁工具），点左下角 **开始安装**。默认即推荐配置：开核关 / ReBAR 关 / 自签关 / EFI Gen3 开 / Gen3 稳定性开；要改就点右上角 **高级选项 ▾**。
3. 点 **立即重启**。重启后 EFI 在进 Windows 前解锁显示，SYSTEM 任务布防下一次 `BootNext`，Gen3 任务把链路拉到 Gen3。
4. 重启后验证：

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
# 期望：VERIFICATION: PASS
python C:\ProgramData\cmp-display\bench_gpu.py --stress 60   # 可选：60 秒烤机
```

`BootOrder` 始终是 Windows Boot Manager 第一，EFI 只通过一次性 `BootNext` 运行；最新 EFI 日志没有 `HANDOFF_READY` 时任务停止布防，不会启动循环。

## 界面速览（30HX 解锁工具 · GUI v1.1.0）

- **标题栏**：关于 / 检查更新
- **状态卡片**：设备、驱动 + 签名（NVIDIA 原签 / 修改版）、PCIe 链路（如 `Gen3 x16`）、快速启动 / ASPM、最近自检、计划任务
- **进度条**：启动读状态时滚动；安装时按 0–6 步显示确定进度；工具运行时滚动，完成后 100% 或隐藏
- **工具按钮行**：刷新状态 / 跑分·自检 / 检查与修复 / 收集报告 / 救急恢复 / 切 Gen3 / 切 Gen2
- **主按钮**：开始安装（或立即重启）/ 稍后重启 / 打开日志 / 恢复原状（卸载）
- **高级选项 ▾**（默认折叠）：开核 / ReBAR / Secure Boot 自签 / EFI Gen3 阶段 / Gen3 稳定性；会记住上次选择（`gui-prefs.ini`），命令行参数可覆盖
- **失败时自动打开日志**；更多说明见 [`tools/oneclick/README.md`](tools/oneclick/README.md)

## 常用命令

| 操作 | 命令 |
|---|---|
| 检查与修复（推荐） | 双击 `Check-And-Fix.cmd`（自动修复 → 桌面两份报告） |
| 救急恢复（WinRE 可用） | 双击 `Emergency-Restore.cmd` 或 GUI“救急恢复” |
| GUI 命令行模式 | `CMP30HX-Setup.exe --status` / `--self-test` / `--collect` |
| 开关选项（命令行） | `--tpc` / `--no-tpc`、`--rebar` / `--no-rebar`、`--sign-efi` / `--no-sign-efi`、`--efi-gen3` / `--no-efi-gen3`、`--power-tweaks` / `--no-power-tweaks`、`--resume` |
| 卸载 | GUI“恢复原状（卸载）”或 `CMP30HX-Setup.exe --uninstall [--yes]`（或 `scripts\uninstall_display.ps1`） |
| 自检 / 跑分 / 烤机 | `verify_display.ps1`；`python scripts\bench_gpu.py`；`python scripts\bench_gpu.py --stress 60 [--json]` |
| 功耗 / 频率 | `scripts\power_mode.ps1 -Limit 145` / `-Restore`；`scripts\performance_mode.ps1`（锁频 1500–2100） |
| 切 PCIe 目标 | `scripts\set_pcie_gen.ps1 -Gen 2` / `-Gen 3`（Gen3 → Gen2 需重启生效） |
| 核对发布包 | `Verify-Release.cmd`（对照 `SHA256SUMS.txt`） |
| 完整脚本参数 | [`scripts/README.md`](scripts/README.md) |

## Check-And-Fix 说明

`Check-And-Fix.cmd` 会自动处理 Windows 内能安全修复的问题：残留 ESP 盘符、`TPC.CFG` / `REBAR.CFG` / `GEN3.CFG` / `DISPLAY.EFI`、GPU 注册表 profile 与 `vbios` 覆盖、`RMPcieLinkSpeed=0x80000009`（旧 Gen2 方案锁速）纠正为 5、`CMP30HX-*` 任务（含补齐延迟重试、唤醒重训与 `CMP30HX-BootHealth`）、冲突第三方任务禁用、其它解锁工具的残留固件项 / ESP 目录清理、立刻尝试 Gen3、重新布防 `BootNext`；随后生成两份只读报告到桌面，包含 EFI 日志（前 30 + 末 30 行 + 标记）、系统 / UEFI / Secure Boot、驱动与签名、最近 48 小时 WHEA / PCIe 事件、`boot-health.log`、`verify_display.ps1` + `bench_gpu.py`、自动判读。

需要人工处理的典型项：Secure Boot 开启（关闭或自签 + 追加证书）、Legacy / CSM 启动、主板不执行 `BootNext`、缺 `BOOTX64.EFI` / `DISPLAY.EFI`、EFI 日志缺 `HANDOFF_READY`、驱动未加载 / 可能 Code 43、RM 只支持 Gen1 / Gen2（换 CPU 直连 x16 主槽 / 不用延长线 / BIOS 设 Auto 或 Gen3）、`REBAR.CFG=1` 但未生效、post-Gen3 FLR 失败、`Display Attached=No`（确认线插在 30HX 的 DP 口）。

> 不刷写 SPI / 熔丝、不改 `BootOrder`、不动驱动文件；日志里的用户名会自动脱敏。

## 注意与已知限制

- 仅在 **ASUS CMP 30HX（`90.16.58.00.21`）+ RainCandy 621.72 修改版驱动 + 微星 H81M-E33** 上完整实测；其它品牌 / 板型 / 驱动 / VBIOS 需自行验证。
- 其它 30HX VBIOS 按结构自动适配，**未逐一实测**；缺锚点会提示 `needs a dedicated adapter`，需提供该卡 `.rom` 适配。
- **修改版驱动是必须的**；RainCandy 621.72 只是建议（完整实测），不是必须；官方原签驱动未跑通（目前仅一例反馈，原因未定位）。
- EFI 阶段 Gen3 里的 Retrain 位轮询在本机两阶段均 `retrain=false`，**实际链路训练由 Windows 任务完成**（约 7–9 秒）；在 RM 只报 Gen1/Gen2 的板子（X99 报告）上效果**尚未实测**。
- ReBAR 8 GiB 实际生效未在本机验证；Secure Boot **开启** + 自签 EFI 未实测；NVDEC / NVENC 只做熔丝影子清理与用户态 DLL 检查，无硬件编解码实测；DVI（J5）未接屏实测。
- 核心频率满载约 1905 MHz 是原厂 boost 上限（`nvidia-smi` 的 `Max Clocks 2100` 只是表项上限；PROG / P-State 时钟表与原厂 ROM 无差异）。
- `nvidia-smi` 的 `PCIe Generation Current: 1` 在这张卡 / 驱动上是误导显示，以 `verify_display.ps1` 带宽或 `CMP30HX-Gen3Set.exe --status` 为准。
- 注册表不要设置 `RmDisableSec2` / `RMDisableAcr` / `RmAllowPrivSecDisabled` / `RmDisableFsp` / `RmDisableGsp`（测试中曾导致蓝屏循环）。
- 不要同时混装其它 30HX 解锁工具（rommel v1.1、Asus v2.3、`CMP30HXmodtoGEN2` 等），EFI / 任务 / BootOrder 会互相冲突；如机器上有旧工具，先跑 `Check-And-Fix.cmd`。
- 资料 / 证据不足的结论在文档中已标为“可能”；完整证据与实验记录见 [`docs/FINDINGS.md`](docs/FINDINGS.md)。

## 文档

| 文档 | 内容 |
|---|---|
| [`CHANGELOG.md`](CHANGELOG.md) | 版本更新记录 |
| [`README.en.md`](README.en.md) | English README |
| [`scripts/README.md`](scripts/README.md) | 安装、卸载、自检、检查修复、救急恢复、功耗 / 链路脚本与参数 |
| [`tools/oneclick/README.md`](tools/oneclick/README.md) | GUI 安装器行为、命令行参数、构建方法 |
| [`tools/gen3set/README.md`](tools/gen3set/README.md) | PCIe Gen3 切换器原理与用法 |
| [`tools/vbiosgrab/README.md`](tools/vbiosgrab/README.md) | Windows 内直接读取 VBIOS |
| [`efi/README.md`](efi/README.md) | EFI 补丁、两级 Gen3 阶段、构建输入、日志与策略文件 |
| [`vbios/README.md`](vbios/README.md) | VBIOS 补丁生成器与参考 SHA-256 |
| [`docs/NOFLR.md`](docs/NOFLR.md) / [`docs/FINDINGS.md`](docs/FINDINGS.md) | NOFLR 交接思路、与 40HX 的区别、实验记录 |
| [`Check-And-Fix.cmd`](Check-And-Fix.cmd) / [`Emergency-Restore.cmd`](Emergency-Restore.cmd) / [`Verify-Release.cmd`](Verify-Release.cmd) | 检查与修复 / 救急恢复 / 发布包校验 |
| [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) | 第三方组件与许可 |

## 与其它 30HX 工具的关系

- **上游思路 / 引擎**：[physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker)（GPL-2.0，通用 UEFI 解锁引擎）、[Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker)（MIT，40HX EFI 与显示解锁思路）、[cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock)（BootNext 持久化思路）。
- **互补 / 互斥**：[rommel193911-sudo/cmp30hx-unlocker](https://github.com/rommel193911-sudo/cmp30hx-unlocker)（不做显示输出）、[ngthaihoc/CMP30HXmodtoGEN2](https://github.com/ngthaihoc/CMP30HXmodtoGEN2)（Gen2 方案，任务与本仓库 Gen3 互斥）。不要混装。

## 来源与致谢 / 许可证

本仓库内容（原创的 30HX NOFLR 交接思路与显示适配，另含 VBIOS 补丁生成器、一键安装 / 恢复、检查修复等工程实现）采用 **GPL-2.0**。第三方组件与许可见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) 与 [`licenses/`](licenses/)。转载或二次打包时请遵循许可证并保留出处；方便的话也欢迎附上本仓库链接。

## 免责声明

- 本项目用于硬件研究与个人使用，属于测试版，使用风险自负。
- 修改引导项或 GPU 注册表存在系统无法启动、黑屏或死机的风险，请保留核显 / 第二张显卡或恢复 U 盘；出问题可运行“恢复原状”、`uninstall_display.ps1` 或 `Emergency-Restore.cmd`。
- 开核可能让功耗、温度升高，跑分变低，或让个别显卡不稳定。
- 未修改 NVIDIA 驱动文件、未刷写 SPI、未烧写熔丝；NVIDIA 的许可、保修与支持条款可能受到影响。
