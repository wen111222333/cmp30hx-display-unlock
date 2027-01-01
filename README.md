# CMP 30HX 显示输出解锁（DP / DVI）+工具

[English README](README.en.md)

本仓库主要发布 NVIDIA CMP 30HX（TU116，`10de:2189`，6 GiB）的**纯软件显示输出（DP / DVI）解锁方案**：UEFI 侧解锁 EFI（NOFLR 显示解锁，附带可选的 Gen3 / TPC / ReBAR / 视频引擎阶段）与结构驱动的 VBIOS 覆盖生成器（补回被矿卡 VBIOS 删掉的显示表）。**不刷写 VBIOS、不写熔丝、不改驱动文件。**

`CMP30HX-Setup.exe`（「30HX 解锁工具」GUI）是**附加的一键安装器工具**，把核心代码和脚本串起来；不用 GUI 也可以直接按 [`efi/README.md`](efi/README.md)、[`vbios/README.md`](vbios/README.md) 和 [`scripts/README.md`](scripts/README.md) 构建 / 调用。

## 核心代码：DP / DVI 显示输出解锁

| 组件 | 说明 |
|---|---|
| `efi/cmpunlocker-30hx-display.patch`（[`efi/README.md`](efi/README.md)） | UEFI 显示解锁补丁：在 UEFI 阶段做 5 次易失特权写，打开显示引擎与显示熔丝影子，**交棒前不做 FLR**（NOFLR），把显示状态直接带进 Windows 驱动；可选两级 Gen3 阶段、NVDEC/NVENC 影子、TPC/ReBAR 开关。`efi/make_payload.py` 生成 5 写 / 4 门 payload |
| `vbios/build_30hx_display_vbios.py`（[`vbios/README.md`](vbios/README.md)） | 结构驱动的 VBIOS 覆盖生成器：解析 BIT token，定位 TMDS / DISPLAY / DP / GPIO HPD / DCB / Connector / PADCTL 表，补显示表并重算 sum8 校验；**默认补完整 TU116 表**（显示表 + DP `before_lt` + PROG/P-State，等同零售 GTX 1660 Super 表，参考输出 `585ecb87…`），`--display-only` 可退回只补显示表（`8e958d28…`）；输出 327,168 字节 Option ROM，供驱动 `vbios` 注册表覆盖（不刷 SPI） |
| 样本验证 | ASUS `90.16.58.00.21` 完整实测（默认完整 TU116 输出 `585ecb87…`，只补显示表 `8e958d28…`）；七彩虹 30HX `90.16.58.00.27` 已用实卡原厂 ROM 验证（同布局、77 处编辑、0 warning，display-only 输出 `de1ef5e7…` 与实机生成一致；完整输出按同布局适配；该卡 DP 点亮待接屏确认） |
| 底层脚本（可选） | `scripts/build_and_install.ps1` 串起从原厂 VBIOS 到安装的完整流程（`-StockVbios` / `-AutoDump`、`-TpcUnlock`、`-Rebar`、`-NoEfiGen3` 等）；`scripts/install_display.ps1` / `uninstall_display.ps1` 安装 / 卸载 EFI、策略文件与注册表覆盖 |

不用 GUI 时的常用命令：

```powershell
# 1) 生成显示表覆盖 ROM（只读检查用 --check，锚点诊断用 --diagnose）
python vbios\build_30hx_display_vbios.py <原厂VBIOS.rom> -o 30hx-display-override-final.rom

# 2) 构建 EFI：应用 efi/cmpunlocker-30hx-display.patch，生成 payload，再用 Rust 构建
#    （依赖与步骤见 efi/README.md），产物为 cmp40-unlock-full.efi

# 3) 安装：ESP EFI、vbios 注册表覆盖、启动项与计划任务（需要管理员）
powershell -ExecutionPolicy Bypass -File scripts\build_and_install.ps1 -StockVbios <原厂VBIOS.rom>
```

原理、证据与和 40HX 的逐项差异：[`docs/NOFLR.md`](docs/NOFLR.md) · [`docs/FINDINGS.md`](docs/FINDINGS.md)

## 主要工作与创新

和 40HX（TU106）的方案相比（底层 EFI、Booter/TX 资产与总体思路来自上游，见文末来源），30HX（TU116）这边的主要不同在于：不做交棒前的 PCIe FLR，而是让 UEFI 阶段建立的易失显示状态直接带进 Windows 驱动。40HX 的 NOFLR 做法不能直接照搬，我们围绕下面的**不同**做了适配，也有一些偏简单直接的小做法：

- **不同：Booter staging 窗口要避开 TU116 的 ACR 落点** — 40HX 用 `IMAGE_BYTES = 0x1bfadc8`（窗口 `[FB-32MiB, FB-1MiB)`）在 30HX 上正好压到 TU116 Windows 驱动的 ACR 落点，残留 WPR 挡住 ACR，同一次开机驱动初始化失败（Code 43）；这里把它缩到 `0x200000`（2 MiB，窗口 `[FB-6MiB, FB-1MiB)`），不做 FLR 也能在同一次开机完成初始化。
- **做法：只做 5 次易失特权写** — 打开 `DEBUGCTRL_PLM` / `FLOORSWEEP_PLM`，写 `RESET_PLM=0xff`、`WPR2_HI=0`、`WPR2_LO=0x1ffffe00`，交棒前把门关回；不写熔丝数据，解锁状态却能在无 FLR 的情况下带入 Windows。
- **不同：VBIOS 默认补完整 TU116 表（与零售 1660 Super 一致），可退回只补显示表** — 30HX 矿卡原厂 VBIOS 的 DP `before_lt`、`LEVELS`、PROG/P-State 都被改残；默认构建补回显示表（BIT 指针、GPIO、DCB/Connector、TMDS、DP `header[11]` + `LEVELS`、`PADCTL`）+ DP `before_lt` + PROG/P-State，输出 `585ecb87…`。2027-01-02 对照零售 ASUS GTX 1660 Super（TU116，`90.16.42.00.60`）确认这些表与零售 1660 Super 一致，并在 2560×1440@179 Hz 下短时实测基本不闪（此前 120/144 Hz 偶发黑闪未复现，单卡短测）；零售 GTX 1660 Ti 仅 `P-State[6]` 有 7 字节不同，直接套用会让 30HX 报 Code 43，不能混用。`--display-only` 仍可生成只补显示表的保守版 `8e958d28…`。
- **做法：两级 EFI 兼顾 Gen3 与 NOFLR 显示** — Gen3 阶段需要 post-Gen3 FLR 清残留，而显示解锁不能做 FLR，于是拆成 `BOOTX64.EFI`（Gen3 阶段）→ `DISPLAY.EFI`（NOFLR 显示阶段，并在门还开着时重写一次 TLS）→ Windows；4 门负载与社区工具相同布局（SHA-256 `56e5addb…`）。
- **配套**：结构驱动的 VBIOS 补丁生成器（核心）；一键 GUI 安装器、Check-And-Fix / 救急恢复 / 清理旧版 / 烤机 / 功耗 / 链路切换 / 开机健康记录等**附加工具**——把上面的思路做成可回滚、可诊断的日常工具。

## 附加工具：CMP30HX-Setup.exe（GUI「30HX 解锁工具」v1.2.2）

`CMP30HX-Setup.exe` 是**附加的一键安装 / 管理工具**（核心解锁代码仍是上面的 EFI 补丁与 VBIOS 覆盖生成器），把核心代码和常用脚本包装成 GUI。**仓库不提交编译后的 EXE**：可从源码用 `tools\oneclick\build.ps1` 构建，或直接使用 Release zip 里按该 tag 源码构建的 `CMP30HX-Setup.exe`（版本常量见 `tools/oneclick/CMP30HXSetup.cs` 的 `GuiVersion` / `ReleaseTag`）：

- 安装 / 恢复：自动抓取本卡 VBIOS 或使用指定 `.rom`，构建覆盖与 EFI，写入 ESP 和注册表；**开始安装** / **恢复原状（卸载）**
- 状态卡片、进度条、**高级选项 ▾**（开核默认关 / ReBAR 默认关 / **音频（实验性）默认关** / Secure Boot 自签默认关 / EFI Gen3 默认开 / Gen3 稳定性默认开 / **功耗墙 145 W 开机保持默认关**，不勾选保持/恢复原厂 125 W）
- 工具按钮：刷新状态 / 跑分·自检 / 检查与修复（`Check-And-Fix.cmd`）/ 收集报告 / 救急恢复（`Emergency-Restore.cmd`，WinRE 可用）/ **清理旧版**（`Clean-Old.cmd`，卸载旧安装并备份清理 rommel / `CMP30HXUnlocker` / Gen2 AIO 等残留）/ 切 Gen3 / 切 Gen2
- 关于 / 检查更新、悬停提示、记住选项（`gui-prefs.ini`）、失败自动打开日志、命令行 `--status` / `--self-test` / `--collect` / `--clean-old`

用附加 GUI 的快速开始：

1. 从 [Releases](https://github.com/wen111222333/cmp30hx-display-unlock/releases/latest) 下载 `cmp30hx-display-unlock.zip`，核对 `SHA256SUMS.txt`（`Verify-Release.cmd` 或 `Get-FileHash`），解压到本地。
2. 管理员运行 `CMP30HX-Setup.exe`（30HX 解锁工具），点 **开始安装**（默认即推荐配置；要改点右上角 **高级选项 ▾**）。
3. 点 **立即重启**。
4. 重启后验证：

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
# 期望：VERIFICATION: PASS
```

**前提**（GUI 与手工安装相同）：Windows 10/11 64 位；**已安装 30HX 的修改版（魔改）驱动**（必须；建议完整实测通过的 RainCandy 621.72，其它修改版也可以；**官方原签驱动未跑通，可能 Code 43**）；核显或第二张显卡（安装 / 首次重启期间显示）；30HX 的 DP 口接显示器；能联网（GUI 首次运行自动下载工具链）。

## 功能简介

| 功能 | 一句话说明 |
|---|---|
| 显示解锁（DP / DVI，核心） | EFI 打开显示引擎与显示熔丝影子，Windows 用 `vbios` 注册表覆盖补回显示表；DP（J1）实测点亮，DVI（J5）未接屏实测 |
| 多品牌 VBIOS（核心） | 按结构自动适配：ASUS `90.16.58.00.21` 完整实测；**七彩虹 30HX（`90.16.58.00.27`）已用实卡原厂 ROM 验证 VBIOS 补丁**（同一布局、77 处编辑、输出 hash 与实机生成一致；该卡 DP 点亮待接屏确认）；安装器自动抓取本卡 VBIOS；缺锚点时 `--diagnose` 输出锚点信息再补适配 |
| PCIe Gen3（两级 EFI，默认开） | EFI 阶段打开 Gen3 能力 + Windows 任务 `CMP30HX-Gen3Speed` 训练链路（先 `SET(2)` 再 `SET(3)` 分步训练；6 个触发器：开机 0/10/45s、登录 5/60s、睡眠唤醒；启动初期每 200ms 重试，失败回退 Gen2） |
| Gen3 稳定性 | 默认关闭快速启动与 PCIe ASPM（原值保存，卸载恢复）；每次开机写 `work\boot-health.log` 健康记录 |
| TPC/SM 开核（可选，默认关） | 勾选或 `-TpcUnlock` 才把 22 SM 解到 24 SM |
| ReBAR 8 GiB（可选，默认关，实验性） | 需要 BIOS Above 4G Decoding + 空闲 8 GiB MMIO，否则 EFI 跳过；本机未验证生效 |
| 音频：DP/HDMI 声音（实验性，默认关） | 上游 HDA 解锁步骤（写 `\EFI\40HX\AUDIO.CFG=1`）；在 ASUS 30HX + H81M-E33 上实测 HDA 控制器 `10DE:1AEB`、`NVIDIA High Definition Audio` 与 `P2710R-PRO (NVIDIA High Definition Audio)` 输出端点正常；实际播放声音与其他主板未确认（失败只影响音频，看 `HDAEXP.TXT`） |
| 视频引擎 | EFI 熔丝阶段清 NVDEC / NVENC / VIDEO 禁用影子（仅检查用户态 DLL，无硬件编解码实测） |
| Secure Boot 自签（可选，高级） | 自签 ESP 上的 EFI 并导出 `CMP30HX-SB.cer`，需手动把证书加入 BIOS db |
| 安装器（附加，GUI v1.2.2「30HX 解锁工具」） | 状态卡片、进度条、高级选项折叠（含音频实验性选项、**145 W 功耗墙开机保持**）、关于 / 检查更新、悬停提示、记住选项、失败自动打开日志、清理旧版 / 其它工具残留、命令行模式；默认使用完整 TU116 VBIOS 覆盖 `585ecb87…` |
| 检查与修复（附加） | `Check-And-Fix.cmd`：自动修复常见问题 + 桌面诊断报告（EFI 日志、驱动、WHEA/PCIe 事件、跑分、自动判读） |
| 收集报告 / 救急恢复 / 清理旧版（附加） | 一键打包报告与日志；`Emergency-Restore.cmd` 不依赖 EFI / 驱动 / Python（WinRE 可用）；清理旧版（GUI「清理旧版」/ `Clean-Old.cmd` / `--clean-old`）卸载旧安装并备份清理其它 30HX 工具残留 |
| 烤机 / 功耗 / 链路（附加） | `bench_gpu.py --stress N [--json]`；`set_pcie_gen.ps1 -Gen 2\|3`；`performance_mode.ps1` 锁频 |
| 功耗墙 145 W 开机保持（附加） | `power_mode.ps1 -Limit 145` 立即 `nvidia-smi -pl 145` 并注册 SYSTEM 任务 `CMP30HX-PowerLimit`（开机 +45s 自动 `-Apply` 保持、失败重试到驱动就绪）；`-Status` / `-Restore` 查看与还原；卸载 / 救急恢复会删任务并还原原值 |

## 重要说明

- 显示解锁端到端仅在 ASUS CMP 30HX（`90.16.58.00.21`）+ RainCandy 621.72 修改版驱动 + 微星 H81M-E33 上完整实测；**七彩虹 30HX（`90.16.58.00.27`）的 VBIOS 补丁已用其实卡导出的原厂 ROM 验证**（布局相同，77 处编辑、0 warning，输出 hash 与实机生成的文件一致），但该机当时未接显示器 / EDID，DP 点亮与其它品牌 / 主板 / 驱动组合仍需自行验证。
- EFI Gen3 的 Retrain 在本机两阶段仍为 `retrain=false`，**实际链路训练由 Windows 任务完成**：先 `SET(2)` 再 `SET(3)` 分步训练，启动前 20 秒每 200ms 重试；2027-01-02 实测开机任务 attempt 1 成功到 Gen3 x16。X99 后续报告也已出现 Gen3 x16，但 DP 仍需接显示器 / 欺骗器确认；ReBAR 8 GiB 生效、Secure Boot 开启 + 自签、硬件编解码、DVI 均未实测。
- VBIOS 完整覆盖 `585ecb87…`（显示表 + DP `before_lt` + PROG/P-State，与零售 ASUS GTX 1660 Super 一致）是**默认构建输出**，在测试机 2560×1440@179 Hz 短时实测基本不闪、无 TDR；零售 GTX 1660 Ti 的 `P-State[6]` 7 字节差异会导致 30HX Code 43，不要套用。需要保守回退时用 `--display-only` 生成只补显示表的 `8e958d28…`。145 W 功耗墙可在 GUI 高级选项勾选（`--power145` / `-PowerLimit145`，默认关=原厂 125 W；勾选后立即应用并注册 `CMP30HX-PowerLimit` 开机任务，取消勾选会还原 125 W）。
- 不要同时混装其它 30HX 解锁工具（rommel v1.1、Asus v2.3、`CMP30HXmodtoGEN2` 等）；装过旧版或其它工具时，先点 GUI「清理旧版」（或运行 `Clean-Old.cmd`）清理残留再全新安装 / 重装；证据不足的结论已标为“可能”。

完整使用说明、GUI / 命令表、Check-And-Fix、已知限制与排错：[`docs/USAGE.md`](docs/USAGE.md)

## 文档

| 文档 | 内容 |
|---|---|
| [`efi/README.md`](efi/README.md) · [`vbios/README.md`](vbios/README.md) | **核心代码**：EFI 补丁 / 构建 / 两级 Gen3 阶段；VBIOS 覆盖生成器 |
| [`docs/NOFLR.md`](docs/NOFLR.md) · [`docs/FINDINGS.md`](docs/FINDINGS.md) | NOFLR 交接思路、与 40HX 方案的区别；实验记录与证据 |
| [`docs/USAGE.md`](docs/USAGE.md) | **附加工具使用说明**：环境要求、GUI 选项、常用命令、Check-And-Fix、救急恢复、已知限制、排错 |
| [`docs/USAGE.en.md`](docs/USAGE.en.md) | Usage (English detailed) |
| [`scripts/README.md`](scripts/README.md) | 脚本参数一览（安装、卸载、检查修复、烤机、功耗、链路、清理旧版） |
| [`tools/oneclick/README.md`](tools/oneclick/README.md) | GUI 安装器行为、命令行、构建方法 |
| [`tools/gen3set/README.md`](tools/gen3set/README.md) · [`tools/vbiosgrab/README.md`](tools/vbiosgrab/README.md) | Gen3 切换器；Windows 内读取 VBIOS |
| [`CHANGELOG.md`](CHANGELOG.md) · [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) | 更新记录；第三方组件与许可 |
| [`README.en.md`](README.en.md) | English README |

## 来源与许可证

上游思路 / 引擎：[physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker)（GPL-2.0）、[Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker)（MIT）、[cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock) 等；第三方组件与许可见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) 与 [`licenses/`](licenses/)。本仓库采用 **GPL-2.0**，转载或二次打包时请遵循许可证并保留出处。

## 免责声明

**个人测试用，可能有 bug，可能存在解锁失败、无法进系统等问题；使用前请准备好系统恢复工具（核显 / 第二张显卡、Windows 安装盘或 WinRE / 恢复 U 盘、VBIOS 备份与 `Emergency-Restore.cmd`）。** 硬件研究 / 个人使用，测试版，风险自负。修改引导项或 GPU 注册表存在无法启动、黑屏风险，请保留核显 / 第二张显卡或恢复 U 盘；出问题可运行“恢复原状”、`uninstall_display.ps1` 或 `Emergency-Restore.cmd`。开核可能提高功耗 / 温度或让个别卡不稳定。未修改 NVIDIA 驱动文件、未刷写 SPI、未烧写熔丝。
