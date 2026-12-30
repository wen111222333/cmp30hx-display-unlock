# CMP 30HX (TU116) 无 FLR 显示输出解锁

GitHub: <https://github.com/wen111222333/cmp30hx-display-unlock>

**ASUS CMP 30HX（TU116-100，`10de:2189`，6 GiB，VBIOS `90.16.58.00.21`）在 Windows 下解锁 DisplayPort 显示输出的纯软件方案。**

- **零 SPI 刷写、零 OTP 熔丝写入**（`FUSE_WDATA=0`），不改 `nvlddmkm.sys`
- 不修改 `bootmgfw.efi` / BCD / `\EFI\Boot\bootx64.efi`
- 每次开机通过一次性 `BootNext` 运行 EFI：解锁 GPU/显示状态后链入 Windows，**不做 FLR**，Windows 驱动同轮初始化成功
- **静默启动**：EFI 默认关闭屏幕控制台输出（日志仍写入 ESP `\EFI\40HX\LOGS\`；需要调试时给启动项加 `--console`）
- 软件 `vbios` 注册表覆盖（327,168 字节 Option ROM）+ 驱动显示 profile 键

> 这是个人实验项目，不是 NVIDIA / ASUS 官方支持的操作。请在能承担风险、且有核显/恢复手段的机器上使用。自备 VBIOS 备份与恢复路径。

## 实测结果

测试机：MSI H81M-E33（BIOS V6.8）/ i3-4160 / Windows 10 22H2 19045 /
NVIDIA 驱动 **621.72**（`32.0.16.2172`），CPU-RM（legacy）模式
（`EnableGpuFirmware=0` + `RmDisableGspLoad=1`），第二屏接 Intel HD 4400。

| 项目 | 结果 |
|---|---|
| 30HX 设备状态 | **OK**，无 Code 43 |
| `nvidia-smi` | `Display Attached: Yes` / **`Display Active: Enabled`** |
| NVAPI 输出 | `allOut=0xf00 conn=0x400 active=0x400`，Out `0x400` EDID OK（256 B，`P2710R-PRO`） |
| 显示路径 | 30HX **DP（J1）**驱动 `P2710R-PRO` **2560×1440@120 Hz**，主屏（`DP_EXT`，pclk 497.75 MHz，实时扫描线） |
| 核显 | 继续带 `H24F8` 1920×1080@120 Hz 副屏 |
| DVI（J5/TMDS） | VBIOS 表已包含 TMDS/连接器配置，**未接显示器实测** |
| 启动 | 重启自动生效（SYSTEM 任务重挂 `BootNext`），已连续多轮重启验证 |
| PCIe 链路 | **Gen3 x16（8.0 GT/s）**：SYSTEM 开机任务 `CMP30HX-Gen3Speed`（`CMP30HX-Gen3Set.exe --gen 3 --wait 120`）经 RM `BUS_SET_PCIE_SPEED(3)` 训练；RM `BUS_GET_INFO_V2` `cur=Gen3 x16 / max=Gen3 x16 / cap=Gen3`；CUDA 锁页内存实测 H2D **12.1–12.5 GB/s** / D2H **12.5–12.7 GB/s**，256 MiB 往返校验 PASS |

> **PCIe 链路说明**：EFI 结束时的 `LCAP=00453d02`、`gpu_tls=false` 是驱动加载前的状态；EFI 不写 Gen3
> payload 门/策略。驱动以 `RMPcieLinkSpeed=5` 加载后，RM 看到 `cap=Gen3 / max=Gen3`，但**开机时链路默认停在
> Gen1 x16（或 Gen2 x16）**；随后 SYSTEM 任务 `CMP30HX-Gen3Speed` 运行 `C:\ProgramData\cmp-display\CMP30HX-Gen3Set.exe --gen 3 --wait 120`
> （源码 `tools/gen3set/Gen3Set.cs`，安装器用 Windows 自带 `csc.exe` 编译），带等待重试地发 RM
> `NV2080_CTRL_CMD_BUS_SET_PCIE_SPEED(3)`：从 Gen1 发起时返回 `status=0x0`，链路训练到 Gen3 x16
> （实测 12.1–12.6 GB/s）。若链路已经掉到 Gen2，该调用可能返回 `0x40 NV_ERR_INVALID_STATE`
> （非管理员 `0x1B` 权限不足）；重启后任务会再次执行。之前测试中的“Gen3/Gen2 时有时无”就是这个旧版
> 第三方任务 `CMP30HX-PCIe-Speed`（`CMP30HXUnlocker.exe --set-gen 3 --wait 30`）的成败所致，现已由本仓库
> 自己的 `CMP30HX-Gen3Speed` + `CMP30HX-Gen3Set.exe` 取代（安装器会同时禁用旧任务）。
> `nvidia-smi -q` 在本卡/本驱动上永远显示 `PCIe Generation Current: 1 / Device Max: 1`（Gen3/Gen2/Gen1 时都这样，
> 误导性）；用 `scripts/pcie_bw_test.py` 或 `CMP30HX-Gen3Set.exe --status` 判断。

> **有人报“PCIe 3.0 不成功”时先看这里**：
> 1. 不要用 `nvidia-smi -q` 的 `PCIe Generation Current` 判断（本卡/本驱动永远显示 1，Gen3 时也是 1）。
>    管理员 PowerShell 运行 `C:\ProgramData\cmp-display\CMP30HX-Gen3Set.exe --status`，看是否 `cur=Gen3 x16 max=Gen3 x16 cap=Gen3`；
>    或运行 `verify_display.ps1` 看 CUDA 带宽：**Gen3 ≈ 12 GB/s，Gen2 ≈ 6.5–6.8 GB/s，Gen1 ≈ 3.2 GB/s**。
> 2. 看 `C:\ProgramData\cmp-display\gen3-set.log` 最后几行：
>    - `max=Gen2 / cap=Gen2` 并提示 `this slot/chipset/riser is limited to PCIe Gen2`：主板插槽/芯片组/CPU/延长线只有 PCIe 2.0，
>      硬件上做不到 Gen3（软件无解；把卡换到 CPU 直连的 Gen3 x16 插槽，别用 Gen2 延长线/拆分卡）；
>    - `status=0x1b`：权限不足（任务必须由 SYSTEM/管理员运行）；
>    - `NvAdminDevice not available` / `CMP 30HX not found in RM yet`：NVIDIA 驱动还没就绪或没正常加载（先确认显示解锁已生效）；
>      新版任务会等最多 120 秒，并在登录后再试一次；
>    - `speedChangesDisabled=true`：驱动禁止改速（确认注册表 `RMPcieLinkSpeed=5` 已写入）；
>    - 同时装过别的 30HX 解锁器（旧版 `CMP30HX Unlocker v1.1` 的 `CMP30HX-PCIe-Speed` 任务）会抢改链路，确保它已禁用/删除（本安装器会自动禁用）；
>    - 旧版 Gen3Set 在个别主板（开机链路先停在 Gen2）可能设不上去；新版会先降 Gen1 再设 Gen3、失败时恢复 Gen2，并在硬件只支持 Gen2 时直接给出明确提示。
>      让对方用最新压缩包重装一次再看 `gen3-set.log`；还把日志最后几行发出来即可判断。

验证摘录见 [`docs/evidence/final-verify.txt`](docs/evidence/final-verify.txt)、
[`docs/evidence/pcie-gen3-verify.txt`](docs/evidence/pcie-gen3-verify.txt)。

## 仓库结构

```
CMP30HX-Setup.exe        双击即用 GUI 安装/恢复程序（tools/oneclick/CMP30HXSetup.cs 编译）
OneClick-Install.cmd     双击控制台版一键安装（调 scripts/oneclick_install.ps1）
efi/                     EFI 源码补丁与构建脚本
  cmpunlocker-30hx-display.patch   相对 Cyridd/cmpunlocker dcdf63d 的补丁
  make_payload.py                  生成 5 写 TU116 V67 payload（sha 46d7e34c…）
  extract_booter_from_btl1.py      从 nv-uefi-unlocker 包提取 TU116 Booter
  extract_fwsec.py                 从自己的 VBIOS 提取 FWSEC
  vbiosdump/                       VBIOSDUMP.EFI 源码：开机前经 GPU BAR0 PROM 窗口自动抓 VBIOS（uefi-rs）
  README.md                        构建步骤
vbios/
  build_30hx_display_vbios.py      从自己的原厂 VBIOS 生成显示覆盖 ROM
  README.md                        补丁内容 / 校验和 / 已知限制
scripts/
  oneclick_install.ps1             双击一键安装的 PowerShell 包装（提权 + 自动找/抓 VBIOS + 构建安装 + 重启询问）
  build_and_install.ps1            自动装工具并构建 EFI；无 VBIOS 时自动安排一次性抓取（-AutoDump）
  install_display.ps1              一键安装（ESP EFI + ROM + 注册表 + 计划任务 + BootNext）
  uninstall_display.ps1            回滚
  display_autostart.ps1            SYSTEM 开机任务包装脚本
  display_bootnext_arm.py          重挂一次性 BootNext
  uefi_boot_helper.py              NVRAM BootNext/BootOrder 助手
  verify_display.ps1               安装后/重启后自检（设备/显示/PCIe Gen3 带宽）
  pcie_bw_test.py                  CUDA 锁页内存带宽/校验脚本（判断实际 PCIe 代际）
tools/
  oneclick/CMP30HXSetup.cs         双击 GUI 安装程序源码（+ app.manifest，csc 编译为根目录 CMP30HX-Setup.exe）
  gen3set/Gen3Set.cs               PCIe Gen3 链路设置器（RM BUS_SET_PCIE_SPEED，csc 编译，SYSTEM 开机任务）
  vbiosgrab/                       像 GPU-Z 一样在 Windows 内直接抓 VBIOS（VbiosGrab.cs + 已签名 inpoutx64.sys，MIT）
docs/
  FINDINGS.md                      根因与实验结论（WPR 落点、payload、ROM 校验和等）
  evidence/final-verify.txt        最终验证输出
  evidence/pcie-gen3-verify.txt    PCIe Gen3 x16 链路验证（RM + CUDA 带宽）
licenses/                          第三方许可证
```

## 快速开始

### 方式 0：双击即用（小白推荐）

前提：联网、NVIDIA 驱动，显卡是 ASUS CMP 30HX `90.16.58.00.21`。
**不用预装 Git / Python 3 / Rust，也不用 GPU-Z**：缺失的工具会从网络自动下载；
找不到原厂 VBIOS 文件时，安装器会自动从显卡抓取（见下面步骤 3）。

**推荐：双击仓库根目录的 `CMP30HX-Setup.exe`**（图形界面，SmartScreen 提示时点“更多信息 → 仍要运行”）
1. UAC 点“是”。标题右侧有 **开核：同时解锁 TPC/SM** 勾选项（默认勾选）：勾选时 EFI 会把非缺陷
   TPC 解锁到 24 SM；不想开核就取消勾选，保持原厂熔丝配置（写入 `\EFI\40HX\TPC.CFG=1/0`）。
   之后随时可以重新运行安装器改选
2. 程序会自动在 exe 同目录/上级目录/桌面/文档/下载里找 `*30hx*.rom` / `*90.16.58*.rom`，
   以及之前自动抓取保存的 `C:\ProgramData\cmp-display\vbios.rom`（找到就直接用，不用选）
3. 没找到任何 VBIOS 文件时**不会弹文件框、也不用重启**：安装器会像 GPU-Z 一样在 Windows 内直接抓取——
   临时加载一个已签名的小驱动 `inpoutx64.sys`（MIT，注册为一次性内核服务 `Cmp30hxVbiosGrab`，读完立刻停止并删除），
   映射 GPU 的 BAR0 闪存窗口（BAR0 + `0x300000`）只读 1 MiB 原始 VBIOS 到 `C:\ProgramData\cmp-display\vbios.rom`，
   然后直接继续构建安装。只有该方式被系统安全策略拦截/失败时，才自动回退为“重启抓取”：
   窗口提示“已安排重启自动抓取 VBIOS”并退出（代码 42）→ 点 **立即重启** → 开机前运行一次 `VBIOSDUMP.EFI`
   （一次性 `BootNext`，不改启动顺序、不刷写）→ 登录后一次性登录任务自动重新打开本安装器继续安装
   （如果没自动弹出，再双击一次即可）
4. 窗口里实时显示构建/安装日志，约 1 分钟（首次会下载 Rust 工具链/输入，可能几分钟）
   成功构建后，验证过的原厂 Option ROM 会保存到 `C:\ProgramData\cmp-display\vbios.rom`，
   以后重装/换驱动不再需要原厂 `.rom` 文件，也不会再抓取
5. 完成后变绿显示 **安装完成**，点 **立即重启** 即可；失败会显示原因和“打开日志文件”
6. 重启后自检：
   `powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1`
   （看到 `VERIFICATION: PASS` 即成功）

也可以把 GPU-Z 导出的 `.rom` 直接拖到 `CMP30HX-Setup.exe` 图标上跳过自动查找/自动抓取。
GUI 日志：`C:\ProgramData\cmp-display\work\setup-gui-*.log`。

**恢复原状（卸载）**：随时再次双击 `CMP30HX-Setup.exe`，点右下角 **恢复原状（卸载）**（或运行
`CMP30HX-Setup.exe --uninstall`），确认后自动移除解锁 EFI、一次性启动项（`BootNext`）、计划任务
`CMP30HX-DisplayBootNext` / `CMP30HX-Gen3Speed`（及残留的抓取任务/驱动服务）并还原显卡注册表显示
profile，完成后点 **立即重启** 即回到未解锁状态。你自己的 VBIOS 备份（`C:\ProgramData\cmp-display\vbios.rom`）
和工具缓存会保留，之后可随时再一键安装、不必重新抓取。命令行等价：`scripts\uninstall_display.ps1`。

备选：双击 **`OneClick-Install.cmd`**（控制台版，同样自动找/抓 VBIOS、提权、构建安装并询问是否重启；日志 `oneclick-*.log`）。
控制台版没有自动续装任务：抓取重启后需要再运行一次 `OneClick-Install.cmd`。

### 方式 A：命令行一键构建 + 安装

前提：Windows 管理员权限、能联网；有 NVIDIA 驱动（提供 GSP 固件源）和一张 30HX。
**Git（PortableGit）、Python 3（3.12.10 嵌入式包）、Rust 工具链（`stable-x86_64-pc-windows-gnu` +
`x86_64-unknown-uefi`）缺失时都会自动下载安装**到 `C:\ProgramData\cmp-display` / 用户目录，无需预装。

```powershell
# 方式 1：用现成的原厂 VBIOS（90.16.58.00.21 完整 dump / 327,168 B Option ROM / 1 MiB 原始抓取 dump 都行）
powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 `
    -StockVbios <path>\30hx-stock-90.16.58.00.21.rom

# 方式 2：没有 VBIOS 文件，自动从显卡抓取（先在 Windows 内直接抓，无需重启；
#         仅当被系统拦截时才回退为装好 VBIOSDUMP.EFI 并退出 42，重启后再运行一次本命令即可）
powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -AutoDump
```

脚本自动完成：校验 VBIOS 并生成 override ROM → 提取 TU116 FWSEC → 下载
`nv-uefi-unlocker v2.3.0-rc5` 并跑 `make-usbroot.ps1 -Family 16` 取 Booter →
生成 5 写 payload → clone `Cyridd/cmpunlocker @ dcdf63d` 并打补丁 → `cargo build`
→ 调用 `install_display.ps1` + 自检。工作目录 `C:\ProgramData\cmp-display\build`
（约 115 MB，含源码、crate 缓存与 nv-uefi-unlocker 输入）。可选参数：
`-WorkDir`、`-BooterBtl1 <已下载的 booter_load_tu11x.bin>`、`-SkipInstall`（只构建）、
`-SkipVerify`、`-ForceRebuild`、`-AutoDump`（无 VBIOS 文件时自动抓取）、
`-NoTpcUnlock`（不开核，保持原厂 TPC/SM 配置；默认开核 = 24 SM）。
本机实测全流程约 60 秒（不含首次 Rust 工具链下载）。

### 方式 B：手动构建 + 安装

1. 备份你自己的 CMP 30HX 原厂 VBIOS（`90.16.58.00.21` 完整 1,047,040 B dump、
   其中 327,168 B Option ROM 副本，或 `VBIOSDUMP.EFI` 抓出的 1 MiB 原始 dump）。
2. 按 [`efi/README.md`](efi/README.md) 打补丁并构建
   `cmp40-unlock-full.efi`（需要自备 TU116 Booter / FWSEC / payload，仓库不含
   NVIDIA 固件二进制）。
3. 管理员 PowerShell 运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install_display.ps1 `
    -EfiPath <path>\cmp40-unlock-full.efi `
    -StockVbios <path>\30hx-stock-90.16.58.00.21.rom
```

4. 重启；显示器接 **30HX 的 DisplayPort（J1）**。
5. 重启后自检（设备 OK / `Display Active: Enabled` / PCIe Gen3 x16 带宽）：

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
```

6. 回滚：`scripts\uninstall_display.ps1` 后重启。

安装器做的事：复制 EFI 到 `<ESP>\EFI\30HX\BOOTX64.EFI`；用你的原厂 VBIOS
生成 `30hx-display-override-final.rom`（sha `585ecb87…`）；备份并设置 GPU
类键（`vbios` + 显示/RM 键，都是可删除的注册表值）；注册 SYSTEM 启动任务
`CMP30HX-DisplayBootNext` 重挂一次性 `BootNext`（`BootOrder` 保持 Windows
Boot Manager 优先）；安装完自动跑一次自检（`-SkipVerify` 可跳过；首次安装未
重启前 FAIL 属正常）。

**启动失败保护**：SYSTEM 任务每次启动会读 ESP 上最新的 EFI 日志
（`\EFI\40HX\LOGS\L*.LOG`）：若没有 `HANDOFF_READY`（EFI 失败/中止），本次
**不挂** `BootNext` 并记录 `SKIP arm`，避免坏 EFI 每次开机循环；修复后手动
`python C:\ProgramData\cmp-display\display_bootnext_arm.py` 或重跑安装器即可。
同时只保留最新 20 份 EFI 日志。

## 工作原理（简述）

1. **EFI（纯易失）**：FWSEC → TU116 Booter → 5 写 payload
   （`DEBUGCTRL_PLM`、`FLOORSWEEP_PLM` 开门、`RESET_PLM=0xff`、
   `WPR2_HI=0`、`WPR2_LO=0x1ffffe00`；`0xD27→0x1CDD→exit` 短终端）→
   主机复位 SEC2 + 清 DMEM → TU116 显示 stage（清显示 fuse 影子、唤醒 PDISP、
   DispPLL/SW_SYS_CAP/UPHY/HPD/AUX/J5）→ 链入 Windows。
2. **关键修复**：把 Booter 元数据 `IMAGE_BYTES` 从 `0x1bfadc8` 缩到 `2 MiB`，
   让 Booter 暂存 WPR 窗口从 `[FB-32MiB, FB-1MiB)` 移到 `[FB-6MiB, FB-1MiB)`，
   避开 Windows 驱动 ACR 代码落点 —— 这是无 FLR 下 Code 43 的根因。
3. **软件 VBIOS 覆盖**：补齐被矿卡 VBIOS 砍掉的显示表（BIT/GPIO/DCB/Connector/
   TMDS/DP/PADCTL/PROG/P-State）并修正 **30HX ROM 实际使用的校验块**
   （`0xF1FF` / `0x2B7FF` / `0x4DFFF`）。`0x75B5/0x75D6` 两条时钟曲线保持
   原厂值（改了会导致 621.72 Code 43）。
4. **Windows 注册表**：`vbios` 覆盖 + 40HX 风格显示 profile
   （`EnableGpuFirmware=0`、`RmDisableGspLoad=1`、`RMEnableIMP=0`、
   `RMDisableOptimalPowerForPadlinkPll=1`、`RMI2cValidatedPortMask=0x3ff` 等）。
5. **开机持久化**：板载固件在 BootNext 启动后会改写 BootOrder，故 EFI 槽不进
   BootOrder，由 SYSTEM 启动任务每次进系统后重挂一次性 `BootNext`。
6. **PCIe Gen3**：另一个 SYSTEM 开机任务 `CMP30HX-Gen3Speed` 运行
   `CMP30HX-Gen3Set.exe --gen 3 --wait 120`，等驱动就绪后经 `\\.\NvAdminDevice`
   的 RM escape 发 `NV2080_CTRL_CMD_BUS_SET_PCIE_SPEED(3)`，把链路从 Gen1
   训练到 Gen3 x16（`status=0x0`）；失败时在 `--wait` 秒内每秒重试，并写入
   `C:\ProgramData\cmp-display\gen3-set.log`。
7. **VBIOS 自动抓取**（没有现成 VBIOS 文件时）：这块 CMP 30HX（3D controller）的
   PCI ROM BAR 被硬件屏蔽（配置空间 `0x30` 写全 1 读回 `0`），固件也不填
   `EFI_PCI_IO_PROTOCOL.RomImage/RomSize`；但 GPU 内部闪存窗口在 Windows 下也能读到
   （和 GPU-Z 同类做法）：
   - **首选（Windows 内，无需重启）**：`tools/vbiosgrab/VbiosGrab.cs` 编译成 `VbiosGrab.exe`，
     从设备 PnP 资源列表取 GPU 的 BAR0，把已签名的 `inpoutx64.sys`（InpOut32，MIT）临时注册为
     内核服务 `Cmp30hxVbiosGrab`，经它映射 BAR0 + `0x300000`（`NV_PROM_DATA(i)`，偏移取自
     open-gpu-kernel-modules `kern_vbios_tu102.c`）只读 1 MiB 原始 VBIOS（开头即 `55 AA …`，
     前 `0x4FE00` 字节 sha256 为 `107fab88…`），写到 `C:\ProgramData\cmp-display\vbios.rom`，
     随后停止并删除服务。实测驱动加载/读取/卸载约 1–2 秒。
   - **回退（被系统拦截/失败时）**：`efi/vbiosdump`（`VBIOSDUMP.EFI`）在开机前 UEFI 里打开 GPU
     memory decode，从同一个 BAR0 + `0x300000` 窗口读 1 MiB 写到 `\EFI\30HX\VBIOS_RAW.ROM` 并恢复
     配置空间；安装器用一次性 `BootNext` 运行它（`BootOrder` 不变、不刷写），进 Windows 后导入
     `vbios.rom` 再走正常构建；GUI 版会注册一次性登录任务（`CMP30HX-DumpResume`，`--resume`）自动续装。
   - `build_30hx_display_vbios.py` 接受上述 1 MiB 原始 dump（截取前 `0x4FE00`）；每次成功构建还会把
     验证过的原厂 Option ROM 存回 `vbios.rom`（`--save-stock`），之后重装无需原文件也不再抓取。
8. **开核（TPC/SM 解锁，可选）**：EFI 的熔丝影子阶段默认把每个 GPC 里**非缺陷、非 CP 禁用**的 TPC
   打开（`safe = disable & (defective | disable_cp)`，本卡从 18 SM 解锁到 24 SM）。安装器通过
   `\EFI\40HX\TPC.CFG` 控制：`CMP30HX_TPC_UNLOCK_V1=1` 开启（默认，文件缺失也按开启）、`=0` 关闭
   （EFI 跳过清 `OPT_TPC_GPCx_DISABLE`，保持原厂熔丝配置；其余显示解锁/视频引擎等不变）。GUI 的
   “开核：同时解锁 TPC/SM” 勾选框、命令行 `-NoTpcUnlock` 和 `--no-tpc` 都会写入对应值；随时重跑安装器
   即可切换，恢复原状时 `TPC.CFG` 会被删除。

详细根因、实验过程与排错见 [`docs/FINDINGS.md`](docs/FINDINGS.md)。

## 安全红线 / 限制

- 不要使用 `RmDisableSec2` / `RMDisableAcr` / `RmAllowPrivSecDisabled` /
  `RmDisableFsp` / `RmDisableGsp`（之前测试导致 BSOD 循环，需拔卡恢复）。
- 不要在持久注册表里放实验性高风险键；本方案只使用已验证的显示 profile 键。
- 仅在一张 ASUS CMP 30HX（TU116-100，VBIOS `90.16.58.00.21`）上实测；
  其它板型/BIOS/驱动版本需自行验证。
- **多 VBIOS 适配**：`vbios/build_30hx_display_vbios.py` 已改成**按结构定位**（解析 BIT token 找 TMDS/DISPLAY/DP 表，
  用占位符/签名/邻接关系找 GPIO、DCB、Connector、DP 脚本、PADCTL、PROG 时钟、P-State 表；不再要求整包哈希等于
  `90.16.58.00.21`），同布局的其他 30HX VBIOS 会自动生成对应的 override（校验块按 PCIR 镜像 + `VN` 段头重新计算）；
  你的 `90.16.58.00.21` 输出仍严格等于 `585ecb87…`。EFI 的 FWSEC 也改为按 0x9df0 大小校验（从该卡自己的 VBIOS 提取）。
  若某份 30HX VBIOS 的表格布局差异太大，脚本会明确报出找不到的锚点（例如 `TMDS table not found ... needs a dedicated adapter`），
  不会写出坏镜像；把该 VBIOS 的 `.rom` 发来即可针对性加适配。
- 驱动 621.72 的 GSP 模式未用于显示路径；本方案固定 CPU-RM（legacy）。
- 仅 DP 输出经实体显示器验证；DVI 只做了 VBIOS 表补全，未实测。
- 若 EFI 异常，固件会回落到 `BootOrder` 中的 Windows Boot Manager；也可在启动
  菜单选 Windows Boot Manager，或运行 `uefi_boot_helper.py --cancel-next`。

## 相关项目（GitHub 上的 30HX 解锁工作）

截至 2026-12-30 在 GitHub 搜索 `CMP 30HX` / `CMP30HX` / `30HX unlock` / `TU116 unlock` 的结果。
社区项目大多做**算力 / 视频引擎 / Gen3 / ReBAR** 解锁；**专门做 30HX 显示输出（DP/HDMI）解锁**的目前只有本仓库。

| 项目 | 做什么 | 与本仓库的关系 |
|---|---|---|
| [rommel193911-sudo/cmp30hx-unlocker](https://github.com/rommel193911-sudo/cmp30hx-unlocker) | “CMP 30HX Unlocker v1.1”：易失 UEFI 解锁 + Windows GUI 工具：PCIe 3.0 x16、NVDEC0/NVENC0、可选 8 GiB ReBAR、可选 24 SM TPC；不刷 VBIOS/OTP | 不做显示解锁。其 `CMP30HXUnlocker.exe --set-gen 3 --wait 30` 开机任务机制与本仓库 `CMP30HX-Gen3Speed`（`tools/gen3set/Gen3Set.cs`）相同；安装器会禁用它的旧任务 `CMP30HX-PCIe-Speed` |
| [pw066750-dotcom/cmp30hx-tu116-unlock](https://github.com/pw066750-dotcom/cmp30hx-tu116-unlock) | ASUS CMP 30HX TU116 易失 fuse-shadow 实验：24 SM、NVDEC/NVENC、Gen2；明确注明 *display not unlocked* | 前作；本仓库在其基础上继续做显示解锁 |
| [ngthaihoc/CMP30HXmodtoGEN2](https://github.com/ngthaihoc/CMP30HXmodtoGEN2) | 仿 CMP40HX-Unlock，将 30HX 改到/限制在 Gen2 以兼容驱动 | 与显示解锁无关 |
| [e1magic/cmp30hx-cmp40hx-cmp50hx-unlock](https://github.com/e1magic/cmp30hx-cmp40hx-cmp50hx-unlock) | 30HX/40HX/50HX 的 PLM/SPEED/PCIe Gen2 解锁实验 | 实验性，非显示 |
| [zhanbalao/CMP30HX-on-linux](https://github.com/zhanbalao/CMP30HX-on-linux) | Linux 下 30HX 解锁脚本（参考 NVIDIA-patcher 思路） | 非 Windows 显示 |
| [dartraiden/NVIDIA-patcher](https://github.com/dartraiden/NVIDIA-patcher) | 矿卡通用补丁（P106/P104/CMP 等）；issue #638 含 30HX 视频引擎 fuse-shadow 资料 | 本仓库视频引擎影子寄存器清法的来源 |
| [1922708082/90HX-Studio](https://github.com/1922708082/90HX-Studio) | CMP 全系（30HX/40HX/50HX/70HX/90HX/170HX）综合工具：UEFI/驱动/型号伪装/风扇/省电/恢复 | 综合工具，不含 30HX 显示表解锁 |
| [physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker) | 通用 UEFI pre-driver 解锁器；`tu11x` 家族资源（其 README 注明 TU11x 路线是 RE-derived、未 field-proven） | 本仓库 Booter 资产与 V67 payload 语法的来源 |
| [Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker) | CMP 40HX（TU106）解锁：Rust EFI、`40hxcore` RM escape 工具、Gen3 任务 | 本仓库 EFI 补丁的基线；`tools/gen3set` 的 RM escape 协议参考其 MIT 代码 |
| [cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock) | CMP 40HX 显示输出解锁研究（显示 fuse 影子、注册表显示 profile 等） | 本仓库 30HX 显示/NOFLR 方案与 VBIOS 覆盖表的研究基础 |

## 许可与致谢

Top-level license: GPL-2.0（与旧仓库一致，见 `LICENSE`）。详见
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)：本项目基于
[Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker)（MIT）的 Rust EFI、
[physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker)
的 V67 语法/资产链路、[cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock)
与 [cat3399 等作者的 40HX 显示研究](https://github.com/cat3399/cmp40hx-display-unlock)、
以及本机前作 `cmp30hx-tu116-unlock`。

---

### English abstract

Pure-software DisplayPort unlock for the ASUS CMP 30HX (TU116, `10de:2189`,
VBIOS `90.16.58.00.21`) on Windows without SPI flashing, OTP writes or driver
binary patching. A Rust UEFI payload (built on Cyridd/cmpunlocker) unlocks the
fuse shadows / display engine and hands off to Windows **without a PCIe FLR**;
the NOFLR Code 43 root cause was fixed by shrinking the Booter staging WPR
window (`IMAGE_BYTES` 2 MiB instead of the 29 MiB GSP image size). A software
`vbios` registry override restores the gutted display tables (with the correct
30HX block checksums), and a SYSTEM startup task re-arms the one-shot BootNext
each boot. Verified: 30HX DP drives a P2710R-PRO at 2560x1440@120 Hz as
primary; `Display Active: Enabled`. DVI tables are patched but untested.
The EFI itself does not touch PCIe Gen3 policy registers; after the driver
loads with `RMPcieLinkSpeed=5`, RM reports `cap=Gen3 / max=Gen3` and the link
idles at Gen1 x16. A SYSTEM boot task (`CMP30HX-Gen3Speed`, running
`CMP30HX-Gen3Set.exe --gen 3 --wait 120`, source `tools/gen3set/Gen3Set.cs`)
then asks RM (`NV2080_CTRL_CMD_BUS_SET_PCIE_SPEED`) for Gen3: from Gen1 the
call returns `status=0x0` and the link trains to PCIe 3.0 x16 - RM
`BUS_GET_INFO_V2` `cur=Gen3 x16 / max=Gen3 x16`, CUDA pinned copies 12.1-12.7
GB/s H2D/D2H with a 256 MiB round-trip PASS. (`SET_PCIE_SPEED(3)` from an
already-Gen2 link can return `0x40 INVALID_STATE`; the task retries for 30 s
and runs again on the next boot.) See `docs/evidence/pcie-gen3-verify.txt` and
`docs/FINDINGS.md` section 9.

No GPU-Z is required: when no stock VBIOS file is found, the installer first
captures the VBIOS inside Windows, GPU-Z style: `tools/vbiosgrab` temporarily
loads the signed MIT-licensed `inpoutx64.sys` as service `Cmp30hxVbiosGrab`,
maps the GPU's BAR0 flash window (`NV_PROM_DATA`, BAR0 + `0x300000`; the card's
PCI ROM BAR is hardwired to zero and the firmware leaves `RomImage/RomSize`
empty), copies 1 MiB to `C:\ProgramData\cmp-display\vbios.rom`, and stops and
deletes the service again - no reboot. Only if that is blocked does it fall
back to `VBIOSDUMP.EFI` (`efi/vbiosdump`, Rust UEFI app): one-shot `BootNext`,
exit code 42, a one-shot AtLogon task (`CMP30HX-DumpResume`) reopens the GUI
after the dump boot. Every successful build also saves the validated stock
Option ROM to `vbios.rom`, so later reinstalls need neither a VBIOS file nor a
capture. Nothing is written to flash or fuses.
