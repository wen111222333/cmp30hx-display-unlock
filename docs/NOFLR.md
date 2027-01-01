# NOFLR 交接：思路与和 40HX 方案的区别

本文说明本仓库的 **NOFLR（不做交棒前 PCIe FLR）** 显示解锁思路，以及它和 40HX（TU106）显示解锁方案的不同。实现细节见 [`FINDINGS.md`](FINDINGS.md)、[`../efi/README.md`](../efi/README.md) 与 [`../vbios/README.md`](../vbios/README.md)。

> **重点：本仓库主要围绕 30HX（TU116）上的 NOFLR 交接做适配与整理。** 起点是 40HX（TU106）的 NOFLR 工作（底层 EFI、Booter/TX 资产与总体思路来自上游）；因为 40HX 的 NOFLR 交接直接用在 30HX 上有具体问题（见下），所以做了 30HX 的适配。


## 主要工作（重点）：30HX 的 NOFLR 交接

截至本仓库首次公开（2026-12-30），本仓库的工作主要集中在 **CMP 30HX（TU116）上的 NOFLR 交接**；它是站在 40HX 方案与上游通用解锁引擎之上的 30HX 适配与整理。

它的**开头 / 起点是 40HX（TU106）的 NOFLR 交接**（`Cyridd/cmpunlocker`、`cat3399/cmp40hx-display-unlock`，以及 `nv-uefi-unlocker` 跳过 FLR 的通用思路）。

**问题在于：40HX 的 NOFLR 交接直接用在 30HX 上有两个具体问题：**

1. **不做 FLR 交棒会 Code 43**：40HX/TU106 EFI 的 Booter staging WPR 窗口用 `IMAGE_BYTES = 0x1bfadc8`，窗口为 `[FB-32MiB, FB-1MiB)`；在 30HX/TU116 上这段正好压到 Windows 驱动放置 ACR 代码的落点，残留的 staging WPR 及其保护状态挡住 ACR，同一次开机的 Windows 驱动初始化失败（Code 43）。
2. **VBIOS 的 DP / 时钟表需要按零售 TU116 对照**：30HX 矿卡原厂 VBIOS 与 40HX 矿卡一样，DP `before_lt`、`LEVELS`、PROG/P-State 都被改残（不是可用的“原厂值”）。早期在 30HX 上同时套用 40HX 的 DP `before_lt` + PROG/P-State（旧 build `585ecb87…`）曾观察到 120/144 Hz 偶发黑闪，一度怀疑这些补丁；2027-01-02 对照零售 ASUS GTX 1660 Super（`90.16.42.00.60`）发现 `585ecb87…` 的 DP/时钟/P-State 表与零售 1660 Super 完全一致，并在测试机 2560×1440@179 Hz 短时实测基本不闪、无 TDR（此前闪屏未复现；单卡短时测试）。相反，零售 GTX 1660 Ti 的 `P-State[6]` 有 7 字节不同，套用会让 30HX Code 43，不能混用。

**所以**本仓库做了针对 30HX 的适配，而不是照搬 40HX：

- 把 Booter staging 窗口的 `IMAGE_BYTES` 从 `0x1bfadc8` 缩到 **2 MiB（`0x200000`）**，窗口变为 `[FB-6MiB, FB-1MiB)`，避开 TU116 驱动的 ACR 落点，不做 FLR 也能同一次开机完成初始化；
- 显示解锁只做**最小 5 次特权写**的易失 payload，并在交棒前关回门控；
- VBIOS 覆盖默认**补完整 TU116 表**（显示表：BIT 指针、GPIO、DCB/Connector、TMDS、DP `header[11]` + `LEVELS`、`PADCTL` + DP `before_lt` + PROG/P-State，输出 `585ecb87…`，与零售 GTX 1660 Super 一致，测试机 2560×1440@179 Hz 短时稳定）；`--display-only` 可生成只补显示表的保守版 `8e958d28…`。

这里说的“主要工作 / 创新”指的是 **30HX 这一具体适配实现**，不是“跳过 FLR”这个通用概念本身，也不是 40HX 的原始工作、底层 EFI 或通用工程手段。就我们核对时的公开资料（截至 2026-12-30）：上游 `Cyridd/cmpunlocker`（`dcdf63d` 与 main）和 `physicsdolphin/nv-uefi-unlocker`（`v2.3.0-rc5`）均不含以下内容，公开渠道也没找到 TU116 / CMP 30HX 的 NOFLR 显示解锁实现；如有更早的实现欢迎指出：

1. **30HX 上 NOFLR 交接的关键定位**：把 EFI Booter staging WPR 窗口（`metadata::IMAGE_BYTES`）从 `0x1bfadc8` 缩到 2 MiB（`0x200000`），使其避开 TU116 Windows 驱动的 ACR 落点，从而不做 FLR 也能让驱动在同一次开机完成初始化（`docs/FINDINGS.md` §2，含“0 熔丝覆写、0 门控打开”的最小交接对照）。
2. **最小易失显示解锁 payload**：显示阶段只需 5 次特权写（`DEBUGCTRL_PLM`、`FLOORSWEEP_PLM`、`RESET_PLM=0xff`、`WPR2_HI=0`、`WPR2_LO=0x1ffffe00`），交棒前关回门控，让解锁状态在无 FLR 的情况下带入 Windows。
3. **显示表与完整 TU116 表的 VBIOS 覆盖**：在 NOFLR 交接下验证了完整 TU116 覆盖（默认：显示表 + DP `before_lt` + PROG/P-State，输出 `585ecb87…`，与零售 ASUS GTX 1660 Super 的 DP/时钟/P-State 表一致）和 display-tables-only 保守覆盖（`--display-only`，输出 `8e958d28…`）。默认完整版在测试机 2560×1440@179 Hz 短时实测基本不闪、无 TDR；早期怀疑的 120/144 Hz 闪屏未复现（单卡短时观察，未做寄存器级实测）。零售 GTX 1660 Ti 的 `P-State[6]` 7 字节差异会导致 Code 43，不适用。

其余部分属于工程实现或在上游已有思路上的适配，不作为本仓库的主要主张：结构驱动的 VBIOS 补丁生成器、一键 GUI / 自动读取 VBIOS / 恢复原状、`TPC.CFG` 开核策略（在 nv-uefi-unlocker 的 TPC 开核/策略思路之上）、一次性 `BootNext` + SYSTEM 任务重挂且 `BootOrder` 不动的持久化（BootNext 思路来自 cat3399）、`\EFI\30HX` 与 `CMP30HX NOFLR Display` 等命名。

底层 EFI 来自 `Cyridd/cmpunlocker`（MIT），Booter/TX 资产来自 `physicsdolphin/nv-uefi-unlocker`（GPL-2.0），显示解锁的总体方向参考 `cat3399/cmp40hx-display-unlock`。

## 什么是 NOFLR，为什么需要它

- 通用的 pre-OS 解锁路线（nv-uefi-unlocker / cmpunlocker）在把 GPU 交给 Windows 前会做一次 **PCIe FLR（Function Level Reset）**：清掉 FWSEC / Booter / WPR 等残留，让 Windows 驱动按“干净卡”初始化，避免 Code 43。
- FLR 同时会把 UEFI 阶段建立的**易失显示状态**重置掉：显示引擎、显示熔丝影子（display fuse shadow）、PDISP 都回到初始状态，进入 Windows 后就是 `Display Active: Disabled`，显示器不亮。
- **NOFLR 就是不做这次 FLR**，让解锁后的显示状态直接保留到 Windows 驱动初始化。它不是“少做一步”那么简单：残留的 Booter staging WPR 窗口会与 Windows 驱动自己的 Booter/ACR 冲突，典型表现仍是 Code 43，需要专门解决。

## 本仓库的 NOFLR 做法（CMP 30HX / TU116）

30HX 的 NOFLR 交接是从 **40HX（TU106）的 NOFLR / 显示解锁工作**起步的：不做交棒前 FLR、让易失的显示解锁状态直接带入 Windows，这个思路和基础 EFI 来自 `Cyridd/cmpunlocker` 的 40HX 方案（以及 `cat3399/cmp40hx-display-unlock` 的显示解锁研究）。

但 **40HX 的 NOFLR 交接直接拿到 30HX（TU116）上用会出问题**：

- 40HX 的 Booter staging WPR 窗口（`IMAGE_BYTES = 0x1bfadc8`，窗口 `[FB-32MiB, FB-1MiB)`）会压到 TU116 Windows 驱动的 ACR 落点 → 不做 FLR 就交棒时 Code 43；
- 30HX 矿卡原厂 VBIOS 与 40HX 矿卡一样被阉割了 DP `before_lt`、`LEVELS` 与 PROG/P-State；早期在 30HX 上套用 40HX 的 DP `before_lt` + 时钟表（旧 build `585ecb87…`）曾观察到 120/144 Hz 偶发黑闪，但 2027-01-02 对照零售 ASUS GTX 1660 Super 发现 `585ecb87…` 与零售 1660 Super 的 DP/时钟/P-State 表一致，并在 2560×1440@179 Hz 短时实测基本不闪、无 TDR（此前闪屏未复现）；零售 GTX 1660 Ti 的 P-State[6] 7 字节差异则会导致 Code 43。

所以本仓库在 30HX 上做了针对性的改动：把 `IMAGE_BYTES` 缩到 2 MiB 避开 TU116 的 ACR、只做最小 5 写易失显示解锁；VBIOS 覆盖默认补回与零售 GTX 1660 Super 一致的完整表（`585ecb87…`），需要保守版本时用 `--display-only`（`8e958d28…`）。

1. **EFI**：在 `Cyridd/cmpunlocker`（`dcdf63d`，原 40HX/TU106 EFI）上打补丁适配 TU116，并**关掉 post-fuse PCIe FLR**（`flr.rs` 仅保留日志/参考）。
2. **解决 NOFLR Code 43**（[`FINDINGS.md`](FINDINGS.md) §2）：
   - 仅拆 WPR2、清 SEC2、关回门控，Windows 仍 Code 43；
   - 根因是 EFI Booter 的 staging WPR 窗口：`metadata::IMAGE_BYTES = 0x1bfadc8` 时窗口为 `[FB-32MiB, FB-1MiB)`，正好覆盖 TU116 Windows 驱动放置 ACR 代码的区域，残留的 WPR 及其保护状态挡住了 ACR；
   - 把 `IMAGE_BYTES` 改为 `0x200000`（2 MiB）后窗口变为 `[FB-6MiB, FB-1MiB)`，避开 ACR 落点，Booter 正常完成（`TRANSACTION Ready`），**同一次开机 Windows 驱动即可初始化，不需要 FLR**；已用“0 熔丝覆写、0 门控打开”的最小交接做过对照验证。
3. **显示解锁只做最小易失写**（[`FINDINGS.md`](FINDINGS.md) §3）：显示阶段只需 `DEBUGCTRL_PLM` + `FLOORSWEEP_PLM` 打开、`RESET_PLM=0xff`、`WPR2_HI=0`、`WPR2_LO=0x1ffffe00` 这 5 次特权写，交棒前把门关回；不写 `FUSE_WDATA`、不烧熔丝。
4. **Windows 侧**：CPU-RM legacy 模式（`EnableGpuFirmware=0`、`RmDisableGspLoad=1`、`RMEnableIMP=0` + 官方 RM 显示键），加上注册表 `vbios` 软件覆盖：默认补完整 TU116 表（显示表：BIT 显示表指针、GPIO HPD、DCB/Connector、TMDS、DP `header[11] 0x19→0x28` + 120 字节 `LEVELS`、`PADCTL TX_PU`；再加 DP `before_lt` 三处 + PROG 11 项 + P-State[0/3/6]，输出 `585ecb87…`，与零售 ASUS GTX 1660 Super 的 DP/时钟/P-State 表一致）；`--display-only` 则只补显示表（输出 `8e958d28…`）。
   - **测试记录**：display-tables-only 在 2560×1440 8 bpc 下 60/75/100/144 Hz 通过；默认完整覆盖 `585ecb87…` 在 2027-01-02 的 2560×1440@179 Hz 短时测试中基本不闪、无 TDR（单卡短时观察，未做寄存器级实测）。此前怀疑“改时钟表/DP 脚本导致 120/144 Hz 黑闪”的说法已被新证据修正；零售 GTX 1660 Ti 的 P-State[6] 7 字节差异会让 30HX 报 Code 43，不能混用。见 [`../vbios/README.md`](../vbios/README.md) 与 [`FINDINGS.md`](FINDINGS.md) §5。
5. **持久化**：一次性 `BootNext` + SYSTEM 任务 `CMP30HX-DisplayBootNext` 每轮重新布防，`BootOrder` 保持 Windows Boot Manager 第一；EFI 日志没有 `HANDOFF_READY` 时跳过布防，避免启动循环。
6. **开核（可选，默认关）**：`\EFI\40HX\TPC.CFG` 中的 `CMP30HX_TPC_UNLOCK_V1=1` 才清 TPC 禁用位（22 → 24 SM）；默认写 `=0` 保持原厂 22 SM。

## 与 40HX（TU106）显示解锁方案的区别

| 维度 | 40HX 显示解锁（cat3399 / Cyridd V19 / cmpunlocker） | 本仓库 30HX NOFLR |
|---|---|---|
| 芯片 / 目标 | TU106，`10de:1f0b`，ASUS CG161P | TU116，`10de:2189`，ASUS CMP 30HX |
| UEFI 解锁工作量 | 重：7-Gate PLM（含 `FLOORSWEEP_PLM`、`PMGR_*`）、清 4 个显示熔丝影子、脉冲复位 `PDISP`、重放 RTX 2070 的 `DispPLL` + 66 步 UPHY 校准 + `SW_SYS_CAP` + PMGR/HPD GPIO | 轻：清显示熔丝影子 + 5 次写 payload（`DEBUGCTRL_PLM`、`FLOORSWEEP_PLM`、`RESET_PLM`、WPR2 两条）+ 清理收敛 |
| NOFLR 不触发 Code 43 的关键 | small-WPR / 清理残留的同类思路；此外据 40HX 方案资料，原厂时钟表本身就会导致 Code 43 / Xid 62 | 把 `IMAGE_BYTES` 从 `0x1bfadc8` 缩到 2 MiB，让 Booter staging 窗口避开 TU116 Windows 驱动 ACR 的落点 |
| VBIOS 覆盖范围 | V19 改得深：除显示表外，还修 TMDS/DP 的 SOR_PLL 与驱动电流、以及 `HUBCLK` / `DISPCLK` 时钟曲线（PROG、P-State 3.5） | 默认补完整 TU116 表：显示表（BIT/GPIO/DCB/Connector/TMDS/DP LEVELS/PADCTL）+ DP `before_lt` + PROG + P-State（`585ecb87…`，与零售 ASUS GTX 1660 Super 表一致，2560×1440@179 Hz 短时稳定；零售 1660 Ti 的 P-State[6] 7 字节差异会导致 Code 43）；`--display-only` 可退回只补显示表（`8e958d28…`）；按结构自动定位，支持多版本 ROM |
| 端口声明 | J5 声明为 HDMI-A（解除 DVI 165 MHz 封顶），J1 声明为纯原生 DP（绕开 DP++ 误判） | 补回 30HX 的 DP（J1）与 DVI（J5）表；J5 未接显示器实测 |
| 持久化 | 研究 PoC：一次性 `BootNext` / 在 BIOS 中把启动项置顶 | 一次性 `BootNext` + SYSTEM 任务重挂，`BootOrder` 不动（Windows 永远第一） |
| 开核 | 走 PDISP / Tensor / SS 路线，另有 DEVID swap、ReBAR | 只清 TPC 禁用位（22 → 24 SM），`TPC.CFG` 策略，默认为关、勾选并确认后才开 |
| 交付形态 | 研究文档 + 参考 PoC（作者声明不追求开箱即用一键工具） | 一键 GUI + 自动读取 VBIOS + 恢复原状 + 发布包 |

## 一句话

- 40HX 的显示解锁是“重活”：显示引擎在芯片层被多道门锁死，需要重建 PDISP、DispPLL、UPHY、时钟表与 PHY 模拟表。
- 30HX 的 NOFLR 更偏“巧活”（本仓库的做法）：不做 FLR，只做显示所需的最小易失解锁，用 2 MiB 的 Booter staging 窗口避开 Windows 驱动 ACR，再用完整 TU116 表的 `vbios` 覆盖（默认 `585ecb87…`，可 `--display-only` 回退）+ 官方 RM 键点亮 DP。

## 来源与致谢

- UEFI 层基于 [`Cyridd/cmpunlocker`](https://github.com/Cyridd/cmpunlocker)（MIT），其显示解锁研究承接 [`cat3399/cmp40hx-display-unlock`](https://github.com/cat3399/cmp40hx-display-unlock)；通用 UEFI 解锁引擎与 TX/Booter 资产来自 [`physicsdolphin/nv-uefi-unlocker`](https://github.com/physicsdolphin/nv-uefi-unlocker)（GPL-2.0）。详见 [`../THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md)。
