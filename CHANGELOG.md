# 更新日志

## v1.0.7 — 2026-12-31

- `Check-And-Fix`（`scripts/check_and_fix.ps1`）增强：自动处理其它解锁工具残留——删除残留固件启动项（`CMP30HX Unlock` → `\EFI\CMP30HX\CMP30HX.EFI` 等，删除前先把固件启动项列表存到 `work\bcd-firmware-before-*.txt`），备份并移除残留 ESP 目录（`\EFI\CMP30HX*`、`\EFI\30HXG3TEST`、`\EFI\CMPUNLOCKER` 等，到 `work\backup\esp-leftover-*`）；新增驱动 / 显示状态 / EFI 日志判读（改名或与实测环境不同的驱动警告、`Display Attached/Active`、EFI 日志 `profile` / `HANDOFF_READY` / `FLR=off`）；RM 报告只支持 Gen1/Gen2 时给出换主插槽 / BIOS / 驱动提示。
- 修复诊断报告漏打印最新 EFI 日志内容的问题：报告现在包含最新 EFI 日志前 30 行 + 末尾 30 行 + `[检查]` 标记（`HANDOFF_READY`、`HANDOFF_OUT`、`FLR=off`、`CMPUNLOCKER-TPC`、`CMPUNLOCKER-DISPLAY`、`CMP30HX-GEN3`）。
- `CMP30HX-Gen3Set.exe` 新增 `--fallback-gen2`（并修复 `--gen 2` 目标判断）：`--gen 3` 达不到 Gen3（RM 报只支持 Gen2，或等待超时仍没到 Gen3）时自动回退设置 **Gen2 x16（约 6 GB/s）**；`--gen 2` 可显式设 Gen2。开机任务 `CMP30HX-Gen3Speed` 改为 `--gen 3 --wait 120 --fallback-gen2`（旧任务参数会被自动更新；CMP30HX-Gen3Set.exe 过旧时 Check-And-Fix 会用仓库源码自动重新编译）；`Check-And-Fix` 立即尝试时也用 `--fallback-gen2`，Gen3 不可用会显示“已回退到 Gen2”，只到 Gen1 时给出插槽/BIOS/驱动提示。
- 文档：README / `scripts/README.md` / `tools/gen3set/README.md` 同步上述能力与“需人工”清单。
- 修正驱动相关措辞：实测环境的 621.72（32.0.16.2172）是**修改版驱动**（RainCandy，显示为 CMP 30HX，非 NVIDIA 原签，CPU-RM 模式），本工具并不要求“官方驱动”；Check-And-Fix / README 的提示改为“检测到与实测环境不同的驱动”（例如改名成 GTX 1660 SUPER 的 621.47 修改版），并说明不同修改版驱动的显示 / 链路行为可能不同，建议用与实测相同的驱动版本对照。
- Check-And-Fix / 诊断报告新增驱动未加载检测：30HX 设备状态非 OK（可能为 Code 43）或 nvidia-smi 无法通信时，明确提示“驱动未正常加载，nvidia-smi / NvAdminDevice 不可用，Gen3/Gen2 设不了，但 EFI 解锁可能已成功”，并建议换回能用的驱动或重装实测同款 621.72 修改版驱动；修复日志 3b 与报告第 9 节自动判读都会显示。
- 文档明确写出：**本解锁需要修改版（魔改）驱动**（实测为 RainCandy 621.72，显示 `NVIDIA CMP 30HX (RainCandy Technology)`，Atheros 改签，CPU-RM）；**官方原签驱动未跑通**（解锁状态下可能 Code 43 / 设备 Error、nvidia-smi 无法通信），README 快速开始、已知限制、需人工清单与 Check-And-Fix 提示均已注明。
- 措辞：资料 / 证据不足的结论统一改为“可能”（README、docs/NOFLR.md、vbios/README.md、efi/README.md、scripts/README.md、tools/oneclick/README.md、tools/gen3set/README.md 与 Check-And-Fix 提示）：官方原签驱动未跑通改为“可能 Code 43 / 设备 Error（目前仅一例反馈，原因未定位）”；165/180 Hz 改为“可能不稳定”；144 Hz 补充“单卡短测、长时间可能偶发闪屏、120 Hz 最稳”；改时钟表闪屏改为“可能”（单卡 A/B 观察）；闪屏原因改为“可能 / 推测，未做寄存器级测量”；其它 VBIOS 自动适配改为“可能可直接用（未逐一实测）”；40HX 方案相关结论标注“据 40HX 方案资料”；高危注册表键的蓝屏循环改为“测试中曾导致”。
- `Check-And-Fix` 提示同步：“常见 Code 43 / Code 10” → “可能为 Code 43 / Code 10”；“官方原签驱动在解锁状态下会 Code 43” → “可能 Code 43（设备 Error）”；“官方原签驱动未跑通（会 Code 43）” → “（可能 Code 43 / 设备 Error）”。
- 文档修正：`tools/gen3set/README.md` 开机任务参数补上 `--fallback-gen2`；`tools/oneclick/README.md` 要求同步为“需 30HX 修改版（魔改）驱动”。

## v1.0.6 — 2026-12-31

- README / docs/NOFLR.md：把“原创部分（30HX 的 NOFLR 交接）”提到最前作为重点——docs/NOFLR.md 顶部加重点提示并把“原创部分（重点）”作为第一节；README 的 NOFLR 小节改为 原创贡献（重点）→ 起点与背景 → 为什么不能直接照搬（对照表 + 证据注）→ 文档链接。
- 文档：为“照搬 40HX 的时钟表 / DP 脚本补丁会导致 120/144 Hz 偶发闪屏、30HX 原厂时钟表可用”的结论补充证据说明（README 表注 + docs/NOFLR.md 三处）：来自同一张 30HX 的 A/B 观察（旧 build 585ecb87… 周期黑闪无 TDR，回退 8e958d28… 后 60/75/100/144 Hz 稳定），**未逐项隔离具体表项（PROG / P-State / before_lt）、未做寄存器 / 链路级实测、仅单卡单显示器，可能未经严格测试**。

## v1.0.5 — 2026-12-31

- README 排版整理（仅文档）：“检查与修复（合一）”改为 三步使用 / 自动检查并修复 / 只读诊断报告 / 只能人工处理 的表格化结构；“NOFLR 交接”改为 起点 → 为什么不能直接照搬到 30HX（对照表）→ 本仓库对 30HX 的适配（原创部分）→ 文档链接。

## v1.0.4 — 2026-12-31

- 文档：`docs/NOFLR.md` 与 README 明确说明——30HX 的 NOFLR 交接起自 40HX（TU106）的 NOFLR / 显示解锁工作（`Cyridd/cmpunlocker`、`cat3399/cmp40hx-display-unlock`，以及 `nv-uefi-unlocker` 跳过 FLR 的思路）；**因为 40HX 的 NOFLR 交接直接用在 30HX 上有两个具体问题**（① Booter staging 窗口 `IMAGE_BYTES = 0x1bfadc8` 压到 TU116 驱动 ACR 落点导致 Code 43；② 照搬 40HX 的 PROG / P-State 时钟表与 DP `before_lt` 脚本补丁导致 120/144 Hz 闪屏），**所以**本仓库做了针对 30HX 的适配（2 MiB Booter staging 窗口、最小 5 写 payload、只补显示表不碰时钟表）。

## v1.0.3 — 2026-12-31

- 把“检查”和“修复”合并成单一工具 `Check-And-Fix.cmd` / `scripts/check_and_fix.ps1`：一次运行完成 检查 → 自动修复 → 生成完整只读诊断报告（`CMP30HX-诊断报告-*.txt`），修复日志在 `CMP30HX-检查与修复-*.txt`；移除单独的 `Collect-Report.cmd` / `scripts/collect_report.ps1`。
- 安装器只复制 `check_and_fix.ps1` 到 `C:\ProgramData\cmp-display\`（不再复制 `collect_report.ps1`），卸载时清除。

## v1.0.2 — 2026-12-31

- 新增只读诊断工具 `Collect-Report.cmd` / `scripts/collect_report.ps1`：一键收集系统/UEFI/Secure Boot、显卡与驱动、GPU 注册表 profile、已安装文件、ESP 上的 EFI / `TPC.CFG` / EFI 日志（对照本次开机时间判断 EFI 有没有运行）、`bcdedit` 启动项、计划任务、`gen3-set.log` 等日志，并跑一次 `verify_display.ps1`；报告写到桌面 `CMP30HX-诊断报告-*.txt`。安装器会把脚本复制到 `C:\ProgramData\cmp-display\`。
- 新增检查与修复工具 `Check-And-Fix.cmd` / `scripts/check_and_fix.ps1`：检查后自动修复能在 Windows 内安全处理的问题——释放残留 ESP 盘符、补写 `TPC.CFG=0`、补齐/纠正 GPU 显示 profile 注册表键与 `vbios` 覆盖（并移除残留旧键/高危键）、重新注册/启用 `CMP30HX-DisplayBootNext` / `CMP30HX-Gen3Speed` 任务、禁用冲突第三方任务（Gen2 AIO / rommel / CMP30HXUnlocker / AutoHeal 等）、重新布防 `BootNext`、立刻用 `CMP30HX-Gen3Set.exe --gen 3 --wait 20` 尝试拉起 Gen3；最后自动生成诊断报告。Secure Boot、Legacy 启动、主板不执行 BootNext、EFI/安装文件缺失等只能人工处理的项目会明确列出。

## v1.0.1 — 2026-12-31

- GUI：打开 `CMP30HX-Setup.exe` 后不再自动开始安装；新增左下角“开始安装”按钮，打开后即可直接点右下角“恢复原状（卸载）”，不必先等安装跑完（issue #4）。`--uninstall`、`--resume`（抓取 VBIOS 后自动续装）或拖入 `.rom` 时仍自动开始。
- 修复：`display_autostart.ps1` 在 ESP 上还没有 `\EFI\40HX\LOGS` 目录时（全新安装）可能多挂 `R:/S:/T:` 盘符的问题；现在找不到日志会立即释放自己挂的盘符。

## v1.0.0 — 2026-12-31

首个正式整理的测试版发布。

### 显示解锁
- CMP 30HX（TU116，`10de:2189`）Windows 下 DP / DVI 显示输出解锁；不刷 BIOS、不改硬件。
- VBIOS 补丁改为**按结构自动适配**：自动读取本卡 VBIOS，定位显示表生成补丁；同布局的其他版本（如 `90.16.58.00.2E`）可直接用。
- 只补显示表，不再改显示时钟表 —— 修复 120 / 144 Hz 偶发闪屏（2560×1440 下 120 Hz 最稳）。
- 无需 GPU-Z / 无需提前准备 VBIOS：安装器在 Windows 内直接读取显卡 VBIOS（失败时回退为重启一次由 UEFI 小工具抓取，装好自动续装）。

### 开核（可选）
- 新增“开核：同时解锁 TPC/SM”选项（**默认关**，原厂 22 SM）；想从 22 → 24 SM 才勾选，勾选后安装前弹“开核提醒”确认；点“否”仍按原厂 22 SM 安装。
- 命令行开启：`-TpcUnlock` / `--tpc`；`-NoTpcUnlock` / `--no-tpc` 保留兼容（现在是默认行为）。

### PCIe 3.0
- 开机任务最多等 120 秒、登录后再试一次；Gen2 启动时先降 Gen1 再设 Gen3；硬件只支持 Gen2 时给出原因提示。

### 恢复与清理
- 新增“恢复原状（卸载）”按钮与 `--uninstall`：移除 EFI、启动项、计划任务、注册表设置、`TPC.CFG`、锁频任务，保留 VBIOS 备份。
- **修复**：安装 / 卸载 / 开机任务挂载 EFI 系统分区后不释放盘符的问题（不再在“此电脑”里留下 Q: 盘，也不再和其它解锁工具抢挂载）。

### 其它
- 新增 `scripts/performance_mode.ps1`：锁最大性能，缓解空闲 / 打开应用时黑一下（GPU 频率切换导致）。
- README 重写为简洁版；安装器标题显示版本号 v1.0.0；子目录说明同步更新；脚本改为带 BOM 的 UTF-8（修复部分系统中文提示乱码）。
- `verify_display.ps1` 加 `-PresentOnly`，不再把换过插槽 / TDR 留下的幽灵设备误报成 `Unknown`（社区测试反馈）。
