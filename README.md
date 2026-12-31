# CMP 30HX 显示解锁 + PCIe 3.0 一键安装

**一句话**：把 CMP 30HX 矿卡变成能正常接显示器用的显卡——**不刷 BIOS、不改硬件**，重启后自动恢复原样。

以 ASUS CMP 30HX（TU116，`10de:2189`，VBIOS `90.16.58.00.21`，6 GB）实测通过；
其它 30HX 如果 VBIOS 结构相同（新版会自动适配），也能用。

---

## 它能做什么

| 项目 | 效果 |
|---|---|
| **显示输出** | 显示器接显卡 **DP 口** 就能亮（2560×1440，60/75/100/144 Hz 稳定；165/180 Hz 超出 DP1.2 带宽余量会闪） |
| **PCIe 3.0** | 开机自动把显卡从 Gen1/Gen2 切到 **Gen3 x16**（速度约 12 GB/s） |
| **开核（可选，默认开）** | 把 22 个 SM 解锁到 **24 个 SM**（多出 2 个，算力略高；不想开可取消勾选） |
| **不伤卡** | 不刷闪存、不写熔丝、不改 BIOS；拔掉设置/点“恢复原状”就回原样 |

> 矿卡改装有风险，出问题自己承担；本工具**只做软件层解锁**，不会把显卡刷坏。

---

## 怎么用（三步）

**准备**：Windows 10/11 64 位、已装 NVIDIA 驱动、能上网、显示器接在 30HX 的 DP 口上。
（不用装 Git、Python、Rust，也不用装 GPU-Z，更不用自己准备 VBIOS 文件。）

1. 下载压缩包，**解压到一个文件夹**（不要在压缩包里直接双击）。
2. 双击文件夹里的 **`CMP30HX-Setup.exe`** → 弹出权限框点“是”。
   - 窗口里会滚动日志，第一次大约 1~3 分钟（会自动下载缺的工具）。
   - **没有现成 VBIOS 文件也没关系**：安装器会像 GPU-Z 一样直接从显卡读取。
3. 显示绿色“**安装完成**”后，点 **“立即重启”**。重启后接在 30HX DP 口上的显示器就会亮，PCIe 也会自动到 3.0。

就这么多。之后想再装/改选项，重复第 2、3 步即可。

### 界面上那几个选项

- **开核：同时解锁 TPC/SM**（右上角，默认勾选）
  勾选 = 开核（22→24 SM），安装开始前会弹一次 **“开核提醒”** 让你确认（点“否”本次就按原厂 22 SM 装）。
  开核可能让功耗/温度升高、跑分反而变低、个别卡不稳定或花屏；不想开核或遇到问题，取消勾选再装一次即可（回到原厂 22 SM）。随时能改。
- **恢复原状（卸载）**（右下角）
  点它 → 确认 → 点“立即重启”，就移除所有解锁（EFI、启动项、计划任务、注册表设置），显卡回到未解锁状态。
  自己的 VBIOS 备份会留着，以后随时能再装。
- **打开日志文件**：出问题时点它，把日志发给别人帮忙看。

### 怎么确认成功了？

- 显示器能亮、分辨率正常、设备管理器里显卡没有黄色感叹号；
- 想更确定：按 `Win+X` → 打开“终端/管理员 PowerShell”，运行：
  ```powershell
  powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
  ```
  看到 `VERIFICATION: PASS` 就是全部正常。

> ⚠️ **`nvidia-smi` 里显示 `PCIe Generation Current: 1` 是正常的误导**，这张卡/这个驱动永远显示 1，就算真的跑到 Gen3 也是 1。不要拿它判断 3.0 有没有成功。

---

## 常见问题

**Q：一定要先准备原厂 VBIOS 文件吗？**
不用。安装器会自动找；找不到就自动从显卡里读出来（需要时重启一次由小工具抓取，装好会自动继续）。

**Q：我的 30HX VBIOS 版本不是 `90.16.58.00.21`（比如 `90.16.58.00.2E`）能装吗？**
新版已改成“按 VBIOS 结构自动适配”：同布局的会直接成功。
如果日志最后出现 `… needs a dedicated adapter` 之类的提示，说明这份 VBIOS 结构不同，需要把它的 `.rom`（GPU-Z 点 Save BIOS 保存，或 `VbiosGrab.exe --out xxx.rom`）发给作者加适配。

**Q：安装失败 / 卡住怎么办？**
点“打开日志文件”，看最后几行，或把日志发出来。常见原因：
没联网；杀毒软件拦了临时驱动（安装器会自动改用重启抓取，不用担心）；VBIOS 不是 30HX 的；系统太新、驱动被禁止加载。

**Q：高刷新率（120/144/165/180 Hz）会闪屏吗？**
实测 2560×1440 下 60/75/100/144 Hz 稳定（8 bpc，建议关 Adaptive-Sync）；165/180 Hz 已经用掉 DP1.2 HBR2 带宽的 92%/98%，余量不够会黑一下再恢复，属于硬件带宽上限，不是坏了。日常建议最高 144 Hz（稳妥用 120 Hz）。

**Q：空闲时、打开应用时屏幕会黑一下又恢复（看视频/玩游戏不闪）？**
这是 GPU 省电切换（空闲 300 MHz ↔ 加速频率）瞬间显示链路短暂失锁，不是坏了。把显卡锁在最高性能即可：
NVIDIA 控制面板 → 管理 3D 设置 → 电源管理模式 = **首选最大性能**；或管理员运行
`powershell -ExecutionPolicy Bypass -File .\scripts\performance_mode.ps1`（注册 `CMP30HX-MaxPerf` 开机任务执行 `nvidia-smi -lgc 1500,2100`，卸载脚本 `-Disable` 可撤销；待机功耗约从 26 W 升到 35 W）。
锁性能后 120/144 Hz 稳定；165/180 Hz 仍偶发闪是带宽上限（见上一条）。

**Q：为什么开了之后跑分反而低了？**
多半是因为开核后多出来的 2 个 SM 在同一个 125 W 功耗墙下会抢电、降频；也可能显卡现在带着显示器了。
可以：① 取消勾选“开核”重装一次再跑；② 用 MSI Afterburner 把 Power Limit 拉到 145 W。

**Q：PCIe 3.0 怎么没成功？**
先看 `C:\ProgramData\cmp-display\gen3-set.log` 最后几行：
- 出现 `limited to PCIe Gen2`：主板插槽/延长线本身只有 PCIe 2.0，硬件做不到 3.0；
- 出现 `NvAdminDevice not available`：驱动还没起来，新版会等 120 秒、登录后再试一次；
- 装了别的 30HX 解锁工具（旧任务 `CMP30HX-PCIe-Speed`）可能抢着改，本安装器会自动禁用它；
- 判断是否成功用 `verify_display.ps1`（Gen3 带宽约 12 GB/s，Gen2 约 6.5，Gen1 约 3.2），别看 nvidia-smi。

**Q：会不会刷坏显卡 / 以后怎么还原？**
全程不写显卡闪存、不写熔丝。卸载：双击 `CMP30HX-Setup.exe` → 点右下角“恢复原状（卸载）” → 重启。
即使程序崩了，电脑重启后也只会回落到 Windows，不会变砖。

---

## 更技术一点的内容（不想看可以跳过）

- **原理简述**：开机前 UEFI 小工具（`EFI\30HX\BOOTX64.EFI`）临时打开显示引擎和显示熔丝影子，然后进入 Windows；Windows 用注册表里的 `vbios` 覆盖和显示配置让驱动正常点亮 DP；开机后系统任务把 PCIe 切到 Gen3。
- **为什么 VBIOS 要改**：矿卡原厂 VBIOS 把显示相关的表删空了，所以要把一张参考 1660 SUPER 的显示表补回去（只在 Windows 用的 `vbios` 覆盖里改，不写回显卡）。
- **目录**：
  - `CMP30HX-Setup.exe`：双击用的图形安装器；`OneClick-Install.cmd`：控制台版
  - `scripts/`：安装、卸载、自检、构建脚本（`build_and_install.ps1`、`install_display.ps1`、`uninstall_display.ps1`、`verify_display.ps1` 等）
  - `vbios/build_30hx_display_vbios.py`：按结构自动适配的 VBIOS 补丁生成器
  - `efi/`：UEFI 解锁补丁（`cmpunlocker-30hx-display.patch` 等）和抓取 VBIOS 的 `vbiosdump/`
  - `tools/`：`oneclick`（GUI 源码）、`gen3set`（PCIe Gen3 切换）、`vbiosgrab`（Windows 内直读 VBIOS）
  - `docs/`：详细实验记录（`FINDINGS.md`）和验证证据
- **命令行**：
  ```powershell
  # 一键构建 + 安装（已有 VBIOS 文件）
  powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -StockVbios <你的.rom>
  # 没有 VBIOS 文件：自动从显卡抓取
  powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -AutoDump
  # 不开核
  powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -StockVbios <你的.rom> -NoTpcUnlock
  # 恢复原状
  powershell -ExecutionPolicy Bypass -File .\scripts\uninstall_display.ps1
  ```
- **不要做的事**：不要手动设置 `RmDisableSec2` / `RMDisableAcr` / `RmAllowPrivSecDisabled` / `RmDisableFsp` / `RmDisableGsp`（会导致蓝屏循环）。
- **已验证范围**：仅在一张 ASUS CMP 30HX + 驱动 621.72 + 微星 H81 主板上完整实测；其它板型/驱动/VBIOS 可能不同，需自行验证。
- **致谢与许可**：GPL-2.0；参考了 Cyridd/cmpunlocker、physicsdolphin/nv-uefi-unlocker、cat3399/cmp40hx-display-unlock 等项目，详见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。
