# 更新日志

## v1.0.8 — 2027-01-01
- **功耗墙开机自动保持（`CMP30HX-PowerLimit`）**：`scripts/power_mode.ps1 -Limit 125|145` 现在除立即 `nvidia-smi -pl` 外，还会在 `power-limit-before.json` 写入 `OriginalLimitW` + `TargetLimitW`，并注册 SYSTEM 计划任务 `CMP30HX-PowerLimit`（开机 +45s 运行 `power_mode.ps1 -Apply`，失败每 5 秒重试、最多 24 次直到驱动就绪并确认功率墙生效）；`-Status` 显示当前/默认/最小/最大功率、保存目标和任务状态；`-Restore` 删除任务并还原原值；`uninstall_display.ps1` / `emergency_restore.ps1` 也会移除该任务并还原功率墙；`check_and_fix.ps1` 在已保存 `TargetLimitW` 但任务缺失/被禁用时重注册/启用；实测 `-Limit 145`：功率墙 125→145 W，任务已注册，`-Apply` 输出“功率墙已是 145 W（尝试 1）”。
- **上游 cmpunlocker 跟进 + 实验性 HDA 音频（DP/HDMI 声音，默认关）**：EFI 补丁改基于上游 `Cyridd/cmpunlocker` `01f0bf6e`（2027-01-01，13 个提交，含 opt-in HDA 音频步骤 `AUDIO.CFG` 等），重新生成 `efi/cmpunlocker-30hx-display.patch`（83,743 字节，sha256 `99a8140f…`）；30HX 适配：HDA id 同时接受 40HX `10DE:10F9` 与 TU116 `10DE:1AEB`、资源预检跳过暴露的 fn2/fn3（xHCI / Type-C）、父桥改为沿 GPU 总线路径直接查找（通用全总线扫描在 H81 上误报 Skipped），HDA 步骤仅在显示阶段运行并输出 `\EFI\40HX\HDAEXP.TXT`。参考 EFI 662,528 字节（SHA-256 `752afcf4…`）。安装器 / GUI 新增 `-Audio` / `-NoAudio`（`--audio` / `--no-audio`，高级选项“音频：DP/HDMI 声音（实验性）”，默认关）写 `\EFI\40HX\AUDIO.CFG=1/0`；check_and_fix 补写缺失 `AUDIO.CFG=0` 并保留显式 `=1`；卸载 / 救急恢复删除 `AUDIO.CFG`。**实测（ASUS 30HX + MSI H81M-E33）**：`RESULT: EXPOSED_AND_ASSIGNED`，Windows `High Definition Audio 控制器`（`10DE:1AEB`）OK、`NVIDIA High Definition Audio` OK、输出端点 `P2710R-PRO (NVIDIA High Definition Audio)` 出现（顺带 fn2/fn3 也正常）；开核保持关（`TPC.CFG=0`，`sms=22`）、显示/Gen3 正常。**实际播放声音、其它主板（根端口窗口布局不同可能返回 `VISIBLE_NO_ROOM` / `VISIBLE_RESOURCE_SKIPPED`）、七彩虹 30HX 均未确认**。GUI 版本 v1.2.1（`CMP30HX-Setup.exe` 50,688 字节）。
- **免责声明**：README / README.en / docs/USAGE / GUI“关于”加入“个人测试用，可能有 bug，可能存在解锁失败、无法进系统等问题；使用前请准备好系统恢复工具（核显/第二显卡、Windows 安装盘或 WinRE/恢复 U 盘、VBIOS 备份与 Emergency-Restore.cmd）”。
- **boot_health / Gen1 提示 / 文档一致性修复**：`scripts\boot_health.ps1` 读取同一轮开机 Gen3 阶段 + 显示阶段两份 EFI 日志（不再只看最新一个文件导致 `ran=no/HANDOFF_READY=no/Gen3Stage=no` 误报，实测输出 `Gen3Stage=yes HANDOFF_READY=yes DISPLAY=yes ... OK`）；`check_and_fix.ps1` / `tools\gen3set\Gen3Set.cs` 在 RM 报 `max=Gen1/Gen2` 时先核对本轮 EFI 日志是否含 Gen3 阶段（`FLR=gen3-stage` / `CMPUNLOCKER-GEN3STAGE` / `POST_GEN3`），没有则提示先重装/补齐两级 EFI 并重启，不再直接归因为插槽/芯片组/延长线限制（Firefly-hello 旧单阶段 EFI 案例）；`scripts/README.md` 更新 5 触发器与 `boot_health` 描述；`CMP30HXSetup.cs` 注释改为 `build.ps1` / Release zip 来源。
- **仓库不再提交编译后的 `CMP30HX-Setup.exe`（版本 / 文档 / 源码一致性）**：此前仓库根目录跟踪的 EXE 无法与源码逐字节对应——.NET Framework 自带的 `csc` 不支持 `/deterministic`，每次编译都会写入新的 PE 时间戳、MVID 等（同一源码两次编译 SHA-256 不同）。现改为：EXE 加入 `.gitignore`、不再跟踪；以 `tools/oneclick/CMP30HXSetup.cs` 为唯一来源，新增 `tools/oneclick/build.ps1` 从源码构建并打印大小 / SHA-256 / `GuiVersion` / `ReleaseTag`；Release zip 提供按该 tag 源码构建的 `CMP30HX-Setup.exe`；CI 用 `build.ps1` 重新编译并检查仓库里没有跟踪任何 `CMP30HX-Setup.exe`。文档同步改为“Release zip / `build.ps1` 构建”，并核对 GUI v1.2.0、Release `v1.0.8`、`CHANGELOG` 与文档版本描述一致。
- **修复重启后固件 BootOrder 把无设备项的重复 Windows Boot Manager 排到第一，导致进启动菜单 / 需要手动换启动项才能进系统的问题**：部分 MSI H81（V6.8）固件在 BootNext 启动后会改写 `BootOrder`，把没有设备路径的 `Windows Boot Manager` 项（NVRAM 里 `desc=Windows Boot Manager` 但无 `\EFI\Microsoft\Boot\bootmgfw.efi` 路径）提到最前；`scripts/display_bootnext_arm.py` 每次布防时都会把真正指向 `\EFI\Microsoft\Boot\bootmgfw.efi` 的 Windows Boot Manager 项移到 `BootOrder` 首位，其余项（含无路径重复项）保持相对顺序，并在输出里提示 `(real Windows Boot Manager moved first)`。实测在本机 BootOrder 从 `Boot0002/Boot0001/Boot0004` 纠正为 `Boot0001/Boot0002/Boot0004`。

- **清理旧版 / 其它 30HX 工具残留（GUI v1.2.0）**：新增 `scripts/clean_old_tools.ps1`（根目录 `Clean-Old.cmd`、GUI 工具按钮“清理旧版”、`CMP30HX-Setup.exe --clean-old`）——先运行 `uninstall_display.ps1` 卸载当前/旧版安装，再备份并移除 rommel / `CMP30HXUnlocker` / Gen2 AIO / Asus UnlockTool 等冲突任务、残留固件启动项（含 `CMP30HX NOFLR Display`、`VBIOS-dump`）与 ESP 目录（`\EFI\30HX`、`\EFI\40HX`、`\EFI\CMP30HX*` 等）、移走其它工具的 `C:\ProgramData` 目录（如 `CMP30HXUnlocker`）、把旧 Gen2 残留的 `RMPcieLinkSpeed=0x80000009` 改回 5；所有移除项先备份到 `work\backup\old-tools-*`，保留 `vbios.rom` / 证书 / 缓存。GUI 重建为 v1.2.0（`CMP30HX-Setup.exe` 49,152 字节，SHA-256 `9dea2cb2d77ee17a88d7a550612186a2e8fd06270892e88440664dceb51bd6fb`）。已提权实测：探针任务 `CMP30HXUnlockerProbe`、`C:\ProgramData\CMP30HXUnlocker`、固件项 `CMP30HX NOFLR Display` / `VBIOS-dump`、ESP `\EFI\40HX` 均按预期备份/移除，随后 `build_and_install.ps1` 重装 PASS。
- **多品牌 / 七彩虹 30HX VBIOS 适配（已验证 `90.16.58.00.27` 样本）**：`vbios/build_30hx_display_vbios.py` 按结构自动适配，新增已知样本识别（ASUS `90.16.58.00.21` 与 Colorful `90.16.58.00.27`，只比对 SHA-256、不携带 ROM）、容错回退（GPIO HPD 骨架字节不同于参考 ROM、BIT 指针为非零占位时自动覆盖并打 warning）与只读 `--diagnose` 诊断模式。七彩虹 30HX 实卡完整 dump（`76ae2115…`，1,047,040 B）解析出的 Option ROM（`082e0ae1…`）与 ASUS 参考布局完全一致：77 处编辑、0 warning，输出覆盖 `de1ef5e7…` 与该卡实机安装生成的 `30hx-display-override-final.rom` 一致；该机当时未接显示器/EDID，**七彩虹卡 DP 点亮尚待接屏确认**。

- **ReBAR 8 GiB（可选，默认关，实验性）**：安装器 / GUI 新增 ReBAR 选项（`-Rebar` / `--rebar` 开启，`-NoRebar` / `--no-rebar` 关闭；GUI 勾选时弹出提醒），写 EFI 策略文件 `\EFI\40HX\REBAR.CFG`（`CMP40HX_REBAR_V1=1/0`，默认 `=0`）；EFI 已有上游 cmpunlocker 的 ReBAR 阶段（无需改 EFI），交接前尝试把 BAR1 重定位到 8 GiB 对齐的 64 位 MMIO 窗口，条件不满足时记录 `SKIPPED` 并保留原 BAR；卸载脚本同时删除 `REBAR.CFG`。
- **视频引擎（NVDEC / NVENC）**：EFI 的 FULL 熔丝阶段本来就会清 `OPT_NVDEC_DISABLE` / `OPT_NVENC_DISABLE` / `OPT_VIDEO_21274`；本次补文档、Check-And-Fix 诊断、报告与 `bench_gpu.py` 的 `nvcuvid.dll` / `nvEncodeAPI64.dll` 检查。
- **PCIe Gen2 / Gen3 切换**：新增 `scripts/set_pcie_gen.ps1 -Gen 2|3`（先立即尝试，再把开机任务 `CMP30HX-Gen3Speed` 的目标改成 `--gen 2 --wait 120` 或 `--gen 3 --wait 120 --fallback-gen2`）；`Gen3Set.cs` 的 `--gen 2` 改为精确目标 Gen2（可把已是 Gen3 的链路降级；测试机 RM 对在线 Gen3→Gen2 返回 `0x56`，所以降级在下次重启后生效）；`Check-And-Fix` 保留显式 Gen2 模式、不再强行改回 Gen3，并在 Gen2 模式下按 Gen2 验证。
- **自检 / 跑分**：新增 `scripts/bench_gpu.py`（CUDA driver API + PTX，无额外依赖；FP32 持续算力、SM 数、负载频率/功耗/温度采样、媒体 DLL、BAR1/ReBAR 状态）；`Check-And-Fix` 报告第 8 节自动跑 2 秒，第 9 节加入 ReBAR / BAR1 自动判读；`Check-And-Fix` 的 Gen1 提示会在 EFI 日志 `LCAP` 显示 Gen2/Gen3 能力时指出更像插槽/转接卡/延长线/BIOS 限制。
- `Check-And-Fix`：补写缺失 / 纠正 `\EFI\40HX\REBAR.CFG`（默认 `=0`，显式 `=1` 保留）；读取最新 EFI 日志 `CMPUNLOCKER-REBAR` 与 BAR1，`REBAR.CFG=1` 但 `SKIPPED/FAILED` 或 BAR1 仍很小时列入“需人工”；报告新增 `nvidia-smi -q -d MEMORY`、`REBAR.CFG`、`[检查] REBAR=/REBAR_ON=` 与 `bench_gpu.py` 输出。
- **Secure Boot 自签 EFI（可选，默认关，高级）**：安装器 / GUI 新增自签选项（`-SignEfi` / `--sign-efi` 开启，`-NoSignEfi` / `--no-sign-efi` 关闭；GUI 勾选时弹出提醒）；在本地计算机个人证书存储创建 / 复用自签代码签名证书 `CN=CMP30HX-EFI-SelfSign`（RSA 2048 / SHA-256 / Code Signing EKU），用 `Set-AuthenticodeSignature` 给 ESP 上的 `\EFI\30HX\BOOTX64.EFI` 签名，公钥导出到 `C:\ProgramData\cmp-display\CMP30HX-SB.cer`；不会自动改 BIOS 的 Secure Boot 设置，需手动把 `.cer` 追加到 BIOS Key Management → Authorized Signatures (db)；卸载保留证书与 `.cer`；`Check-And-Fix` 会显示 ESP EFI 签名状态，并在 Secure Boot 开启时给出关闭或自签 + 追加证书指引；报告新增 `BOOTX64.EFI signature` 行与 `CMP30HX-SB.cer` 文件信息。
- **EFI 阶段 Gen3（默认开启，两级 EFI）**：同一个 EFI（`efi/cmpunlocker-30hx-display.patch` 重新生成，76,599 字节，SHA-256 `d4ba02d8ba404141269da2b4713742d109d001c0cae58ec57ecfdc80b08adad0`）嵌入两份负载（显示 5 写 64,000 B + Gen3 4 门 64,000 B，测试构建 624,128 字节，SHA-256 `39a16e719b22840e225e7882508ea6d2b92443248935d1dbedd0e1674379291e`；自签后 625,552 字节，SHA-256 `65b2f4512edb860ad20f55ba57023ca6cbc8fcd117b0d593730c1ccc3889880b`），安装器在 ESP 上放 `\EFI\30HX\BOOTX64.EFI`（阶段 1）和 `\EFI\30HX\DISPLAY.EFI`（阶段 2，同一文件）；`\EFI\40HX\GEN3.CFG`=`CMP40HX_EFI_GEN3_V1=1` 时阶段 1 用 4 门负载（DEBUGCTRL/FLOORSWEEP/XVE_B/XP3G0，`efi/make_payload.py --gen3`，SHA-256 `56e5addb…`）跑上游 cmpunlocker 的 Gen3 策略/TLS 阶段（GPU + 根端口 `LnkCtl2.TLS=3`；随后置根端口 Link Control Retrain 位、最多轮询约 0.6 s 等链路到 Gen3，日志 `CMPUNLOCKER-FUSE: RESULT ... retrain=true/false`，阶段 2 重写策略时同样尝试）+ post-Gen3 FLR（restore_gates 只保留 XVE_B/XP3G 两个策略门不关），再链到 `DISPLAY.EFI`（按自身路径强制显示阶段：NOFLR 显示解锁；若阶段的 Booter 后 XVE_B/XP3G 门仍开着，再写一次 Gen3 策略/TLS）→ Windows；阶段 1 日志不写 `HANDOFF_READY`（写 `CMPUNLOCKER-GEN3STAGE: READY`），避免阶段 2 失败时任务重复布防造成启动循环；`-NoEfiGen3` / GUI 取消勾选写 `GEN3.CFG=0`，退回旧单 EFI 行为（Gen3 只靠 Windows 任务）。`uninstall_display.ps1` 删除 `DISPLAY.EFI` / `GEN3.CFG`；`Check-And-Fix` 补齐/校验 `GEN3.CFG`、缺 `DISPLAY.EFI` 时从 `BOOTX64.EFI` 复制、读取上一份 EFI 日志的 `CMPUNLOCKER-GEN3STAGE` / `POST_GEN3` / `gpu_tls` / `port_tls` 标记并在 FLR 失败时列入需人工；报告增加 `DISPLAY.EFI` / `GEN3.CFG` / Gen3 阶段标记。
- **GUI v1.1.0（改名）**：界面名称改为 **30HX 解锁工具**（窗口标题、深蓝标题栏主标题、关于对话框；标题栏副标题仍写 `CMP 30HX 显示解锁 + PCIe Gen3 · 一键安装 / 恢复 · v1.1.0`）；exe 文件名保持 `CMP30HX-Setup.exe` 不变（安装脚本/卸载/文档引用不变）。其余同 v1.0.9：进度条（启动读状态滚动、安装按 0–6 步确定进度、工具类滚动/隐藏）、关于 / 检查更新 / 悬停提示 / 记住高级选项 / 失败自动打开日志 / 命令行 `--status` `--self-test` `--collect` / 简化布局。已用 csc 编译（47,104 字节，SHA-256 `16e8b4d4d695b70e144314bd0fcc1f401b1934a7d3f61dd171636ffaf14b67d3`）。
- **GPU 烤机 / 监控**：`scripts/bench_gpu.py --stress N [--json] [--interval S]`——持续 FP32 负载 N 秒，统计 SM 频率 / 功耗 / 温度 / 利用率 min-avg-max、降频原因，输出 PASS / WARN / FAIL（实测 8 s：1905/1907/1920 MHz、平均 88 W、47°C、无降频、PASS）；短基准也支持 `--json`。
- **功耗预设**：新增 `scripts/power_mode.ps1 -Status | -Limit 125|145 | -Restore`（首次改前原值保存到 `power-limit-before.json`；`uninstall_display.ps1` / `emergency_restore.ps1` 也会还原）；实测 125 → 145 → 125 W 通过。
- **睡眠唤醒后自动重训 Gen3**：`CMP30HX-Gen3Speed` 增加第 5 个触发器（`Microsoft-Windows-Power-Troubleshooter` 事件 ID 1 / System 日志，同一 `--gen 3 --wait 120 --fallback-gen2` 参数）；`install_display.ps1`、`set_pcie_gen.ps1` 新任务、`Check-And-Fix`（给旧安装补齐）均已加入。
- **开机健康记录**：新增 `scripts/boot_health.ps1` + SYSTEM 任务 `CMP30HX-BootHealth`（开机 +70 s），每次开机往 `work\boot-health.log` 追加一行（EFI 日志是否本次运行、`HANDOFF_READY`、Gen3 阶段、`FUSE_DISPLAY`、`sms=`、驱动、Display Attached/Active、链路代际、OK/CHECK）；实测写入正常。`uninstall_display.ps1` / `emergency_restore.ps1` 删除该任务，`Check-And-Fix` 缺失时重注册。
- **`Check-And-Fix` 增强**：报告第 7 节新增最近 48 小时 WHEA / PCIe 相关系统事件（最多 10 条；Kernel-PnP 仅保留 10DE/PCI 设备）和 `boot-health.log` 最近 10 行，第 9 节自动判读（有事件时提示可能 Gen3 信号不稳）；旧安装补齐唤醒触发器与 BootHealth 任务。
- **工程 / 文档**：新增英文 `README.en.md`（中文 README 顶部互链）、`.github/workflows/ci.yml`（push/PR：Python 语法、PowerShell 语法、GUI csc 编译、README 本地链接检查）、`Verify-Release.cmd` / `scripts/verify_release.ps1`（核对 zip 与 `SHA256SUMS.txt`，实测一致）；`README.md` / `scripts/README.md` / `tools/oneclick/README.md` 同步。
- 新增 **`scripts/emergency_restore.ps1` / `Emergency-Restore.cmd`（救急恢复）**：不依赖 EFI / 驱动 / Python（WinRE / 安全模式可用；内置 `schtasks` / `bcdedit` / `mountvol` / `reg` / `powercfg`）——删 `CMP30HX-*` 任务、移除 ESP `\EFI\30HX\BOOTX64.EFI` + `DISPLAY.EFI` + `TPC/REBAR/GEN3.CFG`、清 `BootNext` 并删除 `CMP30HX NOFLR Display` 固件项、还原 `backup\reg-before-display.reg` 后移除我们的 profile 值、还原快速启动 / PCIe ASPM 原值；保留 `vbios.rom` 与自签证书。
- 新增 **`scripts/collect_reports.ps1`（收集报告）**：把最新桌面报告、`work` 报告与 `setup-gui-*.log`、`gen3-set.log`、`display-autostart.log`、`verify-last.txt`、`power-before-unlock.json`、实时 `status-summary.txt`、`nvidia-smi.csv` 打包成桌面 `CMP30HX-报告包-*.zip`。安装器复制两个脚本到 `C:\ProgramData\cmp-display\`。
- 新增 `scripts/status_summary.ps1`（只读状态一览；默认完整输出，`-Compact` 输出 4–5 行摘要给 GUI 状态卡片使用；也可手动运行），安装器复制到 `C:\ProgramData\cmp-display\`，卸载删除；文档 `README.md` / `scripts/README.md` / `tools/oneclick/README.md` 同步。
- EFI 阶段 Gen3 测试（2027-01-01，测试机 H81，共重启 4 次）：① 初版阶段 1 成功（`LCAP=00453d03 gpu_tls=true port_tls=true`、`POST_GEN3 Ok`、`READY`），但阶段 2 自己的 Booter 把易失策略重置回 Gen2（阶段 2 `LCAP=00453d02 gpu_tls=false`）；② 去掉阶段 1 FLR 后阶段 2 因 WPR2 未清在入口 `TRANSACTION Fresh ... Err(NOT_READY)` 中止（驱动 Code 43，退回固件启动 Windows，无循环）；③ 恢复阶段 1 FLR 并只保留 XVE_B/XP3G 门开着，阶段 2 看到门开着（`before=ffffffff`）但“门开着”判断误用了 `bad()`（`0xffffffff` 被判为坏值）导致策略未写；④ 修正判断后：阶段 1 `LCAP=00453d03 gpu_tls=true port_tls=true POST_GEN3 Ok READY`，阶段 2 `FUSE_DISPLAY ran=true`、`RESULT LCAP=00453d03 gpu_tls=true port_tls=true`、`HANDOFF_READY Full`，驱动/显示正常。**注意**：本机 `gen3-set.log` 当次开机仍是 `cur=Gen1 x16 → SET_PCIE_SPEED(3) → Gen3 x16`（约 7 秒），即 EFI 阶段已把 GPU/根端口公告为 Gen3 能力，但链路训练仍由 Windows 任务触发；在 RM 只报 Gen1/Gen2 的 X99 机器上是否因此能训练/允许 Gen3，**尚未实测**（需新版到那台机器验证）。⑤ 加入 EFI 重训（Retrain 位轮询）后的构建（624,128 字节，02:54 重启）实测：阶段 1 / 阶段 2 均为 `LCAP=00453d03 gpu_tls=true port_tls=true retrain=false`、`POST_GEN3 Ok`、`READY` / `HANDOFF_READY Full`，Display Active=Enabled、24 SM、ReBAR 保持关闭（SKIPPED）；`gen3-set.log` 仍是 `cur=Gen1 x16 → SET_PCIE_SPEED(3) → Gen3 x16`（第 7 次尝试成功，约 9 秒），`verify_display.ps1` PASS（H2D/D2H 12.1/12.6 GB/s）、`bench_gpu.py` 5.32 TFLOPS（1905 MHz / 97.6 W）。即 Retrain 位在本机两阶段都没能于 0.6 s 内把链路拉到 Gen3（`retrain=false`），实际训练仍由 Windows 任务完成。
- 其他测试（2027-01-01，测试机 ASUS 30HX 24 SM / 621.72 / H81M-E33）：`bench_gpu.py` FP32 约 5.25 TFLOPS（满载 1905–1920 MHz、约 95–100 W / 125 W）、`nvcuvid.dll` / `nvEncodeAPI64.dll` 存在、BAR1 64 MiB；`set_pcie_gen.ps1 -Gen 2` / `-Gen 3` 与 `check_and_fix.ps1` 提升权限实测通过（Gen2 模式在线降级被 RM 以 `0x56` 拒绝 → 提示重启生效；已恢复默认 Gen3 任务）；自签实测通过（生成 / 复用证书 `CN=CMP30HX-EFI-SelfSign`，Code Signing EKU，PE 签名者主题与指纹一致，签名后 EFI 624128 → 625552 字节（旧单 EFI 构建曾为 545792 → 547216 字节）；`Get-AuthenticodeSignature` 返回 `UnknownError` 属预期：证书未加入 Windows 信任存储，固件按 BIOS db 验证）。**ReBAR 8 GiB 实际生效未在测试机验证**（H81M-E33 未开 Above 4G / 无 8 GiB 窗口）；**未在 Secure Boot 开启状态下实测自签 EFI 启动**（测试机 Secure Boot 一直关闭）；GUI 仅编译验证。
- 不打包第三方 exe（rommel193911 的 CMP 30HX Unlocker Manager 未随包分发）；自签只做签名 + 导出 `.cer`，不自动改 BIOS db / Secure Boot 开关。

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
- **Gen3 稳定性（减少“有的开机行、有的开机不行”）**：`CMP30HX-Gen3Speed` 触发器从 2 个增加为 4 个（开机、开机+45s、登录+15s、登录+60s，同一 `--gen 3 --wait 120 --fallback-gen2` 参数；`Check-And-Fix` 会给旧安装补齐延迟触发器，`set_pcie_gen.ps1` 新建任务时也用 4 个）；安装器默认关闭快速启动（`HiberbootEnabled=0`）与 PCIe ASPM（AC/DC=0），原值首次保存到 `C:\ProgramData\cmp-display\power-before-unlock.json`，卸载（`uninstall_display.ps1`）或 `install_display.ps1 -NoPowerTweaks`（`build_and_install.ps1 -NoPowerTweaks`）时恢复。
- `Check-And-Fix` 增强：`RMPcieLinkSpeed=0x80000009`（旧 Gen2 方案/越南 Gen2 锁速）会明确提示并纠正为 5；Gen3 失败时区分 “RM 能力 max=Gen3/cap=Gen3 但 cur=Gen1”（训练/请求没成功）与 “max=Gen1/cap=Gen1”（插槽/转接卡/BIOS 限制；按 EFI 日志 LCAP 给出更具体提示）；报告第 1 节列出 HiberbootEnabled、power-before-unlock.json 与 PCIe ASPM 当前值，第 9 节自动判读 RMPcieLinkSpeed 异常值；README / `scripts/README.md` / `tools/gen3set/README.md` / `tools/oneclick/README.md` 同步。
- 驱动措辞：本解锁需要**修改版（魔改）驱动**；**RainCandy 621.72 只是建议（完整实测通过），不是必须**，其它可用的修改版驱动也可以；官方原签驱动仍未跑通（可能 Code 43 / 设备 Error）。README 快速开始 / 已知限制 / 需人工清单、`scripts/check_and_fix.ps1` 提示、`scripts/README.md`、`tools/oneclick/README.md` 已同步。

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
