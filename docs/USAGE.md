# 使用说明（30HX 解锁工具）

本仓库核心发布的是 **DP / DVI 显示输出解锁方案**（EFI 补丁见 [`efi/README.md`](../efi/README.md)，VBIOS 覆盖生成器见 [`vbios/README.md`](../vbios/README.md)）；`CMP30HX-Setup.exe`（「30HX 解锁工具」GUI）是附加的一键安装 / 管理工具。本文是附加工具与脚本的详细说明：环境要求、界面选项、常用命令、Check-And-Fix、救急恢复、清理旧版、已知限制与排错（English: [`USAGE.en.md`](USAGE.en.md)）。主要工作与原理见 [`NOFLR.md`](NOFLR.md)、[`FINDINGS.md`](FINDINGS.md)。

## 1. 环境要求

- Windows 10/11 64 位，管理员权限，UEFI 启动（Secure Boot 默认需关闭，或自签 + 把证书加入 BIOS db）。
- **已安装 30HX 的修改版（魔改）驱动**（必须）：**官方原签驱动未跑通本显示解锁**（解锁状态下设备 Error，可能 Code 43）。**建议**用完整实测通过的 RainCandy 621.72（`32.0.16.2172`，显示为 `NVIDIA CMP 30HX (RainCandy Technology)`、CPU-RM、非 NVIDIA 原签）；其它可用的修改版驱动也可以，行为可能不同。
- **核显或另一张独立显卡**：安装和首次重启期间用它显示，出问题也能靠它恢复。
- 30HX 的 DP 口（J1）接好显示器；解锁前它不出图，可先用核显 / 副卡进系统，重启解锁后再把显示器换到 30HX 的 DP 口（或两块屏同时用）。
- 能联网（首次运行会自动下载 Git / Python / Rust 工具链与 `nv-uefi-unlocker` 输入到 `C:\ProgramData\cmp-display`）；不需要预装，也不需要提前准备 VBIOS 文件。
- 不要与其它 30HX 解锁工具混装（rommel v1.1、Asus v2.3、`CMP30HXmodtoGEN2` 等）：EFI / 任务 / `BootOrder` 会互相冲突。

## 1b. 七彩虹 / 其它品牌 30HX

- 安装器会自动抓取**本卡自己的 VBIOS**（Windows 内 `VbiosGrab`，失败回退 UEFI dumper），再按结构生成覆盖；不依赖 ASUS ROM，不刷写 SPI。
- **七彩虹 30HX**（TU116，`10de:2189`）的实卡样本 VBIOS **`90.16.58.00.27`** 已验证：与 ASUS 参考 ROM 同一套锚点（`bit=0x1b0`、TMDS `0x5225`、DISPLAY `0x4f29`、DP `0x680d`、DCB `0x53a2`、Connector `0x55bb`），77 处编辑、0 warning，生成的覆盖 SHA-256 `de1ef5e7…` 与该卡实机安装生成的 `30hx-display-override-final.rom` 完全一致；完整 dump `76ae2115…`（1,047,040 B）、Option ROM `082e0ae1…`（327,168 B）。说明 **VBIOS 补丁本身已适配**；但该机报告时未接显示器/EDID（`Display Attached=No`），七彩虹卡 DP 实际点亮还需接屏确认。
- 对非参考 HPD 骨架字节与占位 BIT 指针保留了容错回退（会打 warning），其它品牌 / 版本可复用。
- 如果安装日志出现 `needs a dedicated adapter` / `unsupported VBIOS layout`：运行 `python vbios\build_30hx_display_vbios.py <原厂.rom> --diagnose`（只读），把输出（最好连同该卡 `.rom`）发给作者即可补适配。
- 其他品牌、不同 VBIOS 版本同理：结构相同则预期自动适配，差异较大时需要样本做适配。

## 1c. 清理旧版 / 其它工具残留（重装或换版本前推荐）

GUI 工具按钮行的 **清理旧版**、根目录 `Clean-Old.cmd`、`CMP30HX-Setup.exe --clean-old` 或 `scripts\clean_old_tools.ps1`（自动提权）会做一次“先备份、再移除”的彻底清理：

1. 运行 `uninstall_display.ps1` 卸载本工具当前 / 旧版安装（任务、ESP EFI、策略文件、注册表 profile，并恢复快速启动 / ASPM / 功率设置）
2. 备份并移除其它 30HX 解锁工具的计划任务（rommel / `CMP30HXUnlocker`、`CMP30HXmodtoGEN2` Gen2 AIO、Asus UnlockTool、AutoHeal、Guard 等，按任务名特征匹配）
3. 备份固件启动项列表到 `work\backup\old-tools-*\bcd-firmware-before.txt`，再删除残留解锁项（`CMP30HX NOFLR Display`、`CMP30HX Unlock`、`VBIOS-dump` 以及路径在 `\EFI\CMP30HX*` / `\EFI\30HX\` / `\EFI\40HXUNLOCK*` 等下的项；保留 Windows Boot Manager）
4. 备份并移除 ESP 上的旧目录：`\EFI\30HX`、`\EFI\40HX`、`\EFI\CMP30HX*`、`\EFI\CMPUNLOCKER`、`\EFI\30HXG3TEST`、`\EFI\40HXUNLOCK*` 等
5. 备份并移走其它工具在 `C:\ProgramData` 下的目录（如 `CMP30HXUnlocker`）
6. 若残留旧 Gen2 锁速 `RMPcieLinkSpeed=0x80000009`，改回 `5`

- 所有被移除内容先复制到 `C:\ProgramData\cmp-display\work\backup\old-tools-<时间戳>\`（任务 XML、固件启动项列表、ESP 目录、ProgramData 目录），可手工恢复
- **保留**：`C:\ProgramData\cmp-display\vbios.rom`（原厂 VBIOS 备份）、`CMP30HX-SB.cer` / 自签证书、工具与构建缓存（重装不需要重新抓 VBIOS）
- 与“恢复原状（卸载）”的区别：`恢复原状` / `救急恢复` 只处理本工具自己的安装；**清理旧版** 还会处理其它 30HX 解锁工具的残留（旧版单阶段 EFI、rommel、Gen2 AIO 等），适合装过其它工具、从旧版升级或重装前使用
- 清理后需要重新安装（`CMP30HX-Setup.exe` → 开始安装）并重启

## 2. 安装与恢复（GUI「30HX 解锁工具」v1.2.2）

`CMP30HX-Setup.exe`（Release zip 根目录，显示名 **30HX 解锁工具**；仓库不提交二进制，可用 `tools\oneclick\build.ps1` 从源码构建）：

- **标题栏**：关于 / 检查更新（查询 GitHub 最新 Release 并对比 `v1.0.8`）。
- **状态卡片**：设备、驱动 + 签名（NVIDIA 原签 / 修改版 / 无签名）、Display Attached/Active、PCIe 链路（如 `Gen3 x16（max Gen3 / cap Gen3）`）、快速启动 / ASPM、最近自检、计划任务 / 触发器数量；点 **刷新状态** 重读（`scripts\status_summary.ps1 -Compact`，也可手动运行，完整版去掉 `-Compact`）。
- **进度条**：启动读状态时滚动（异步查询，不卡界面）；安装时按构建步骤 `=== n/6` 显示确定进度（0→6%、0b→12%、1/6→22% … 6/6→82%、VBIOS 覆盖 40%、EFI 构建 80%、任务注册 92%、成功 100%）；恢复 / 工具运行滚动，完成后 100% 或隐藏。
- **工具按钮行**：刷新状态 / 跑分·自检 / 检查与修复 / 收集报告 / 救急恢复 / 清理旧版 / 切 Gen3 / 切 Gen2。
- **主按钮**：开始安装（或立即重启）/ 稍后重启 / 打开日志（失败时自动打开日志）/ 恢复原状（卸载）。
- **高级选项 ▾**（默认折叠，两列面板）：
  - **开核：同时解锁 TPC/SM（22 → 24 SM）** — 默认关；勾选时先弹“开核提醒”确认；可能提高功耗 / 温度、跑分变低或个别卡不稳定。
  - **ReBAR：8 GiB（实验性）** — 默认关；写 `\EFI\40HX\REBAR.CFG=1`，需要 BIOS Above 4G Decoding + 空闲 8 GiB 对齐 MMIO，否则 EFI 记 `SKIPPED`；回滚：取消勾选重装或 WinRE 删除 `REBAR.CFG`。
  - **Secure Boot：自签 EFI（高级）** — 默认关；生成 / 复用自签代码签名证书 `CN=CMP30HX-EFI-SelfSign`，签 `BOOTX64.EFI` + `DISPLAY.EFI`，导出 `CMP30HX-SB.cer`；仍需手动进 BIOS → Key Management → Authorized Signatures (db) → Append 追加证书；不自动改 BIOS。
  - **EFI Gen3 阶段（推荐）** — 默认开；`GEN3.CFG=1`：`BOOTX64.EFI`（Gen3 阶段）→ `DISPLAY.EFI`（显示阶段）→ Windows；取消勾选写 `=0`，退回单 EFI（Gen3 只靠 Windows 任务）。
  - **Gen3 稳定性：关快速启动 + ASPM** — 默认开；安装时 `HiberbootEnabled=0`、PCIe ASPM AC/DC=0，原值首次保存到 `power-before-unlock.json`，卸载或 `-NoPowerTweaks` 时恢复。
  - **功耗墙：145 W 开机保持（原厂 125 W）** — 默认关；勾选时安装器调用 `power_mode.ps1 -Limit 145`（立即 `nvidia-smi -pl 145` 并注册 SYSTEM 任务 `CMP30HX-PowerLimit`，开机 +45s 自动 `-Apply` 保持、失败重试）；不勾选时恢复原厂 125 W 并移除该任务（`-NoPowerLimit145`）；命令行对应 `--power145` / `--no-power145` 或 `-PowerLimit145` / `-NoPowerLimit145`。开核 + 145 W 时发热/供电压力更大。
  - **音频：DP/HDMI 声音（实验性）** — 默认关；写 `\EFI\40HX\AUDIO.CFG=1`，显示阶段 EFI 暴露隐藏 HDA 功能（30HX `10DE:1AEB`）并分配 BAR0。已在 ASUS 30HX + MSI H81M-E33 上实测：HDA 控制器 / `NVIDIA High Definition Audio` / `P2710R-PRO (NVIDIA High Definition Audio)` 输出端点正常；**实际播放出声与其他主板未确认**（大体会受根端口窗口布局影响，失败只影响音频；日志在 ESP `\EFI\40HX\HDAEXP.TXT`，常见 `VISIBLE_NO_ROOM` / `VISIBLE_RESOURCE_SKIPPED`）。
  - 选择会记住在 `C:\ProgramData\cmp-display\gui-prefs.ini`（命令行参数可覆盖本次）。
- **打开安装器后不会自动开始安装**（除了 `--uninstall`、`--resume`、拖入 `.rom` 等脚本化场景）。

安装完成后：`BootOrder` 始终是 Windows Boot Manager 第一，EFI 只通过一次性 `BootNext` 运行，由 SYSTEM 任务 `CMP30HX-DisplayBootNext` 每轮重新布防；最新 EFI 日志没有 `HANDOFF_READY` 时停止布防（不会启动循环）。重启后验证：

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
# 期望：VERIFICATION: PASS
```

## 3. 常用命令

| 操作 | 命令 |
|---|---|
| 检查与修复（推荐） | 双击 `Check-And-Fix.cmd`（自动修复 → 桌面两份报告） |
| 救急恢复（WinRE 可用） | 双击 `Emergency-Restore.cmd` 或 GUI“救急恢复” |
| GUI 命令行模式 | `CMP30HX-Setup.exe --status` / `--self-test` / `--collect`（不开窗，需要管理员） |
| 开关选项 | `--tpc` / `--no-tpc`、`--rebar` / `--no-rebar`、`--audio` / `--no-audio`、`--sign-efi` / `--no-sign-efi`、`--efi-gen3` / `--no-efi-gen3`、`--power-tweaks` / `--no-power-tweaks`、`--power145` / `--no-power145`、`--resume` |
| 卸载 | GUI“恢复原状（卸载）”或 `CMP30HX-Setup.exe --uninstall [--yes]`（或 `scripts\uninstall_display.ps1`） |
| 清理旧版 / 其它工具残留 | GUI“清理旧版”、`Clean-Old.cmd` 或 `CMP30HX-Setup.exe --clean-old`（或 `scripts\clean_old_tools.ps1`） |
| 自检 / 跑分 / 烤机 | `verify_display.ps1`；`python scripts\bench_gpu.py`；`python scripts\bench_gpu.py --stress 60 [--json]` |
| 功耗 / 频率 | **145 W 功耗墙开机保持**：GUI 高级选项勾选（或 `scripts\power_mode.ps1 -Limit 145` / 安装器 `-PowerLimit145`）立即 `nvidia-smi -pl 145` 并注册 SYSTEM 任务 `CMP30HX-PowerLimit`（同时保存 `TargetLimitW`；开机+45s 自动 `-Apply` 保持，失败重试到驱动就绪）；`-Limit 125` 或 GUI 取消勾选（`-NoPowerLimit145`）可调回原厂 125 W；`-Status` 查看当前/目标/任务状态，`-Restore` 删任务并还原原值；**VBIOS 覆盖默认输出完整 TU116 表 `585ecb87…`（可用 `--display-only` 退回 `8e958d28…`）**；`scripts\performance_mode.ps1`（锁频 1500–2100） |
| 切 PCIe 目标 | `scripts\set_pcie_gen.ps1 -Gen 2` / `-Gen 3`（Gen3 → Gen2 需重启生效） |
| 收集报告 | GUI“收集报告”或 `scripts\collect_reports.ps1`（桌面 `CMP30HX-报告包-*.zip`） |
| 发布包校验 | `Verify-Release.cmd`（对照 `SHA256SUMS.txt`） |
| 核对驱动签名 | `scripts\status_summary.ps1` 的“驱动签名”行（`nvlddmkm.sys` 签名者） |
| 命令行安装 | `scripts\build_and_install.ps1 -StockVbios <你的.rom>` 或 `-AutoDump`；可选 `-TpcUnlock`、`-Rebar`、`-Audio`（实验性 HDA 音频）、`-SignEfi`、`-NoEfiGen3`、`-NoPowerTweaks` |
| 完整参数 | [`scripts/README.md`](../scripts/README.md) |

## 4. Check-And-Fix（合一）

`Check-And-Fix.cmd` 自动完成 **检查 → 自动修复 → 生成只读诊断报告**（约 10~30 秒，自动申请管理员权限）。修复过程与结果写到桌面 `CMP30HX-检查与修复-日期.txt`，报告写到桌面 `CMP30HX-诊断报告-日期.txt`（`work\report-*.txt` 有备份）。

### 4.1 自动检查并修复

| 检查项 | 自动处理 |
|---|---|
| 残留 ESP 盘符（`Q:/R:/S:/T:/W:/V:/U:` 指向 EFI 分区） | 释放 |
| `\EFI\40HX\TPC.CFG` / `REBAR.CFG` / `AUDIO.CFG` / `GEN3.CFG` 缺失或不对 | 写回默认值（`TPC=0`、`REBAR=0`、`AUDIO=0`、有 `DISPLAY.EFI` 时 `GEN3=1`，旧单 EFI 写 `0`）；已显式 `REBAR.CFG=1` / `AUDIO.CFG=1` 保留 |
| `GEN3.CFG=1` 但缺 `\EFI\30HX\DISPLAY.EFI` | 从 `BOOTX64.EFI` 复制补齐 |
| GPU 显示 profile 17 个注册表键 | 补齐 / 纠正 |
| `RMPcieLinkSpeed=0x80000009`（旧 Gen2 方案 / 越南 Gen2 锁速） | 提示并纠正为 `5` |
| 残留旧键 / 高危键 | 删除 `DevicesConnected`、`RmDisableGsp`、`RmDisableDisplay`、`EdidLock` 及 `RmDisableSec2` 等 |
| `vbios` 覆盖缺失或不一致 | 按安装文件重写 |
| `CMP30HX-DisplayBootNext` / `CMP30HX-Gen3Speed` / `CMP30HX-BootHealth` / `CMP30HX-PowerLimit` 任务 | 缺失重注册、禁用启用（`PowerLimit` 仅在已保存 `TargetLimitW` 时注册）；旧 Gen3 任务补齐 6 个触发器（开机 0/10/45s、登录 5/60s、睡眠唤醒 `Power-Troubleshooter` 事件 1） |
| 冲突第三方任务（Gen2 AIO / rommel / CMP30HXUnlocker / AutoHeal 等） | 禁用（不动本仓库任务） |
| 其它解锁工具残留固件项（如 `CMP30HX Unlock` → `\EFI\CMP30HX\CMP30HX.EFI`） | 先把列表存到 `work\bcd-firmware-before-*.txt` 再删除（保留 `CMP30HX NOFLR Display`、Windows Boot Manager） |
| 其它解锁工具残留 ESP 目录（`\EFI\CMP30HX*`、`\EFI\30HXG3TEST`、`\EFI\CMPUNLOCKER` 等） | 备份到 `work\backup\esp-leftover-*\` 后移除 |
| `BootNext` 没布防 | 重新执行 `display_bootnext_arm.py` |
| PCIe 没到 Gen3 | 立刻 `CMP30HX-Gen3Set.exe --gen 3 --wait 20 --fallback-gen2`：Gen3 不行自动回退 **Gen2 x16（约 6 GB/s）**；Gen2 模式（`set_pcie_gen.ps1 -Gen 2`）保留并按 `--gen 2`；失败时区分 `max=Gen1/cap=Gen1`（插槽/转接卡/BIOS，按 EFI 日志 `LCAP` 提示）与 `max=Gen3/cap=Gen3 但 cur=Gen1`（训练/请求没成功） |
| 驱动 / 显示 / EFI 日志判读 | 30HX 设备状态非 OK（驱动未加载 / 可能 Code 43）、nvidia-smi 无法通信、与实测环境不同的驱动、`Display Active` 非 Enabled、EFI 没交接成功、ReBAR 未生效、媒体 DLL 是否存在等给出提示 |

### 4.2 只读诊断报告

包含：系统 / UEFI 或 Legacy / Secure Boot / `powercfg /a`、快速启动与 PCIe ASPM、`power-before-unlock.json`；显示设备与 `nvidia-smi`（含 BAR1）；GPU 注册表 `vbios` 与全部 RM 键 / 残留键 / 高危键；`ProgramData` 已安装文件与 ESP 内容（`BOOTX64.EFI` 签名、`DISPLAY.EFI`、`TPC/REBAR/GEN3.CFG`）；EFI 日志（最新显示阶段前 30 + 末尾 30 行 + `[检查]` 标记、上一份 Gen3 阶段标记）；`bcdedit` 固件启动项、`CMP30HX-*` 任务、`gen3-set.log` / `display-autostart.log` / `verify-last.txt` / 最近安装日志；**最近 48 小时 WHEA / PCIe 相关系统事件**（最多 10 条）与 `boot-health.log` 最近 10 行；`verify_display.ps1` + `bench_gpu.py`；自动判读。

### 4.3 典型需人工处理项

- **Secure Boot 开启** → 进 BIOS 关闭；或重跑安装器勾选“Secure Boot 自签 EFI”，把 `C:\ProgramData\cmp-display\CMP30HX-SB.cer` 加入 BIOS Authorized Signatures (db) 后重启。
- **Legacy / CSM 启动** → 改纯 UEFI 后重装。
- **主板不执行 `BootNext`（部分老主板常见）** → 重启按启动菜单键手动选 `CMP30HX NOFLR Display` 验证，或 BIOS 里置顶；EFI 从未运行且日志早于本次开机时 `Check-And-Fix` 会提示。
- **ESP 没有 `BOOTX64.EFI` / `DISPLAY.EFI` / 安装文件缺失** → 重跑 `CMP30HX-Setup.exe`（或先跑 `Check-And-Fix.cmd` 补 `DISPLAY.EFI`）。
- **EFI 日志缺 `HANDOFF_READY`** / **post-Gen3 FLR 失败** → 附诊断报告；后者可重装时 `-NoEfiGen3` / 取消勾选“EFI Gen3 阶段”退回单 EFI。
- **30HX 设备状态不是 OK（驱动没加载 / 可能 Code 43）** → 先看设备管理器错误代码；本解锁需要修改版驱动，RainCandy 621.72 只是建议、不是必须；官方原签可能 Code 43。
- **与实测环境不同的驱动** → 修改版即可；DP 不亮或只有 Gen1 时建议对照 RainCandy 621.72。
- **RM 只支持 Gen1 / Gen2** → 只到 Gen2 自动回退 Gen2 x16；想 Gen3 需插 CPU 直连 x16 主槽、不用延长线/转接卡、BIOS PCIe 设 Auto/Gen3；`RMPcieLinkSpeed=0x80000009` 会被纠正。
- **`REBAR.CFG=1` 但未生效** → 可能 BIOS 未开 Above 4G Decoding 或无 8 GiB 对齐空闲 MMIO；不需要就取消勾选。
- **EFI 已运行但 `Display Attached=No` / `Display Active=Disabled`** → 确认显示器线插在 30HX 的 DP 口（机器上还有别的显卡时容易插错）。

> 不刷写 SPI / 熔丝、不改 `BootOrder`、不动驱动文件；日志里的用户名会自动脱敏。

## 5. 救急恢复（不依赖 EFI / 驱动 / Python）

- **GUI“救急恢复”** 或 **`Emergency-Restore.cmd`**（自动提权；WinRE / 安全模式里可运行 `powershell -ExecutionPolicy Bypass -File scripts\emergency_restore.ps1`）。
- 只使用 `schtasks` / `bcdedit` / `mountvol` / `reg` / `powercfg`：删除 `CMP30HX-*` 任务；清 `BootNext` 并删除 `CMP30HX NOFLR Display` 固件项；移除 ESP 上 `\EFI\30HX\BOOTX64.EFI`、`DISPLAY.EFI` 及 `TPC/REBAR/GEN3.CFG`；还原 `backup\reg-before-display.reg` 后移除 profile 值；还原快速启动 / PCIe ASPM 与功率墙原值（如有记录）。
- 保留 `C:\ProgramData\cmp-display\vbios.rom` 与自签证书 / `.cer`。完成后重启回到未解锁状态。

## 6. 数据与日志位置

| 路径 | 内容 |
|---|---|
| `C:\ProgramData\cmp-display\vbios.rom` | 你的原厂 VBIOS 备份（保留） |
| `C:\ProgramData\cmp-display\30hx-display-override-final.rom` | 生成的显示表覆盖（写入注册表 `vbios`，不刷 SPI） |
| `C:\ProgramData\cmp-display\backup\reg-before-display.reg` | 安装前 GPU 注册表备份 |
| `C:\ProgramData\cmp-display\power-before-unlock.json` | 快速启动 / PCIe ASPM 原值 |
| `C:\ProgramData\cmp-display\power-limit-before.json` | 功率墙原值 `OriginalLimitW` + 开机保持目标 `TargetLimitW`（使用 `power_mode.ps1 -Limit` 后才有；`-Restore` 删除） |
| `C:\ProgramData\cmp-display\gui-prefs.ini` | GUI 记住的高级选项 |
| `C:\ProgramData\cmp-display\gen3-set.log` / `display-autostart.log` / `verify-last.txt` | Gen3 任务、BootNext 布防、自检日志 |
| `C:\ProgramData\cmp-display\work\boot-health.log` | 每次开机一行健康记录（EFI 是否运行、`HANDOFF_READY`、显示、链路、SM、OK/CHECK） |
| `C:\ProgramData\cmp-display\work\report-*.txt` / `checkfix-*.txt` / `setup-gui-*.log` | 检查修复报告 / 修复日志 / 安装与工具日志 |

## 7. 注意与已知限制

- **个人测试用，可能有 bug，可能存在解锁失败、无法进系统等问题；使用前请准备好系统恢复工具（核显 / 第二显卡、Windows 安装盘或 WinRE / 恢复 U 盘、VBIOS 备份与 `Emergency-Restore.cmd`）。**
- **HDA 音频（实验性，默认关）**：仅在 ASUS 30HX + MSI H81M-E33 上验证到 HDA 控制器与 NVIDIA High Definition Audio 输出端点出现，实际播放声音与其他主板未确认；失败只影响音频，不生效时可重装取消勾选（写 `AUDIO.CFG=0`）或删该文件。

- 显示解锁端到端仅在 **ASUS CMP 30HX（`90.16.58.00.21`）+ RainCandy 621.72 修改版驱动 + 微星 H81M-E33** 上完整实测；其它品牌 / 板型 / 驱动 / VBIOS 需自行验证。
- **七彩虹 30HX（`90.16.58.00.27`）** 的 VBIOS 覆盖已用其实卡原厂 ROM 验证（同一布局、77 处编辑、0 warning，输出 hash 与实机生成一致）；该机当时未接显示器/EDID，DP 点亮待确认。其它 30HX VBIOS 按结构自动适配、**未逐一实测**；缺锚点会提示 `needs a dedicated adapter`，可先跑 `--diagnose` 提供输出 / `.rom` 适配（详见第 1b 节）。
- **修改版驱动是必须的**；RainCandy 621.72 只是建议（完整实测），不是必须；官方原签驱动未跑通（目前仅一例反馈，原因未定位）。
- EFI Gen3 的 Retrain 位轮询在本机两阶段均 `retrain=false`，**实际链路训练由 Windows 任务完成**：任务先 `SET(2)` 再 `SET(3)` 分步训练，启动前 20 秒每 200ms 重试，本机实测开机 attempt 1 成功到 Gen3 x16。
- ReBAR 8 GiB 实际生效未在本机验证；Secure Boot **开启** + 自签 EFI 未实测；NVDEC / NVENC 只做熔丝影子清理与用户态 DLL 检查，无硬件编解码实测；DVI（J5）未接屏实测。
- 刷新率：2560×1440 8 bpc 下 60 / 75 / 100 / 144 Hz 测试通过（单卡单显示器；144 Hz 已接近带宽上限，长时间可能偶发闪屏，120 Hz 最稳）；165 / 180 Hz 超出 DP1.2 HBR2 带宽余量，可能不稳定。
- 闪屏：空闲 / 打开应用时黑一下（看视频、玩游戏稳定）**可能**是 GPU 省电与加速频率切换时链路短暂失锁（推测，未做寄存器 / 链路级测量）；锁最高性能通常可避免（`performance_mode.ps1`）。
- 核心频率满载约 1905 MHz 是原厂 boost 上限（`nvidia-smi` 的 `Max Clocks 2100` 只是表项上限；PROG / P-State 时钟表与原厂 ROM 无差异，强制 `-lgc 2100,2100` 仍约 1905 MHz，满载约 100 W / 125 W、无降频）；`bench_gpu.py` 可复测。
- `nvidia-smi` 的 `PCIe Generation Current: 1` 在这张卡 / 驱动上是误导显示，以 `verify_display.ps1` 带宽或 `CMP30HX-Gen3Set.exe --status` 为准。
- 注册表不要设置 `RmDisableSec2` / `RMDisableAcr` / `RmAllowPrivSecDisabled` / `RmDisableFsp` / `RmDisableGsp`（测试中曾导致蓝屏循环）。
- 如果机器上装过 `ngthaihoc/CMP30HXmodtoGEN2` 等 Gen2 方案，其任务可能把链路锁回 Gen2（`RMPcieLinkSpeed=0x80000009`），建议先卸载或停用（`Check-And-Fix` 会纠正并提示）。
- 安装器默认关闭快速启动与 PCIe ASPM，只减少 Gen3 掉速，不改变硬件能力上限；`CMP30HX-Gen3Speed` 的 6 个触发器（开机 0/10/45s、登录 5/60s、睡眠唤醒）重叠时按 IgnoreNew 策略跳过；`Gen3Set` 启动后前 20 秒每 200ms 重试（20–45 秒每 500ms，之后每 1 秒），驱动一就绪就立即切换。
- 资料 / 证据不足的结论均标为“可能”；完整证据与实验记录见 [`FINDINGS.md`](FINDINGS.md)。

## 8. 与其它 30HX 工具的关系

- **上游思路 / 引擎**：[physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker)（GPL-2.0，通用 UEFI 解锁引擎）、[Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker)（MIT，40HX EFI 与显示解锁思路）、[cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock)（BootNext 持久化思路）。
- **互补 / 互斥**：[rommel193911-sudo/cmp30hx-unlocker](https://github.com/rommel193911-sudo/cmp30hx-unlocker)（不做显示输出）、[ngthaihoc/CMP30HXmodtoGEN2](https://github.com/ngthaihoc/CMP30HXmodtoGEN2)（Gen2 方案，任务与本仓库 Gen3 互斥）。不要混装。
