<div align="center">

# CMP 30HX 显示解锁 + PCIe 3.0

**把 CMP 30HX 矿卡变成能正常接显示器的显卡**
不刷 BIOS · 不改硬件 · 一键安装 · 随时还原

![Platform](https://img.shields.io/badge/Windows-10%20%2F%2011-0078D6?logo=windows&logoColor=white)
![GPU](https://img.shields.io/badge/GPU-TU116%20%C2%B7%2010de%3A2189-76B900?logo=nvidia&logoColor=white)
![Version](https://img.shields.io/badge/version-v1.0.0-2ea44f)
![License](https://img.shields.io/badge/License-GPL--2.0-blue)
![Status](https://img.shields.io/badge/Status-test%20build-orange)

**[⬇️ 下载最新版](https://github.com/wen111222333/cmp30hx-display-unlock/releases/latest)** · [更新日志](CHANGELOG.md) · [问题反馈](https://github.com/wen111222333/cmp30hx-display-unlock/issues)

</div>

> 📦 专注 CMP 30HX（TU116，`10de:2189`）的显示输出解锁（DP / DVI）+ 一键安装 + VBIOS 自动适配。

> ⚠️ **个人测试版**：只在一张 ASUS CMP 30HX（VBIOS `90.16.58.00.21`）上完整实测，不代表所有品牌 / 主板 / 驱动都能用；其他 VBIOS 只是按结构自动适配，没有逐一实测。有风险，出问题自己承担。不刷 BIOS、不改硬件，装好后可随时“恢复原状”。

---

## ✨ 能做什么

| | 效果 |
|---|---|
| 🖥️ **显示输出** | 接显卡 **DP 口** 就能亮，2560×1440 日常 120 Hz 最稳（144 Hz 可试） |
| ⚡ **PCIe 3.0** | 开机自动切到 **Gen3 x16**，带宽约 12 GB/s |
| 🧩 **开核（可选）** | 22 → **24 SM**，默认**关**；自己勾选并确认后才会开 |
| 🛡️ **不伤卡** | 不刷闪存、不写熔丝，点“恢复原状”即可回原样 |

---

## 🚀 三步安装

> 准备：从本页 [Releases](https://github.com/wen111222333/cmp30hx-display-unlock/releases/latest) 下载最新的 `cmp30hx-display-unlock.zip`（网盘或别处转载的可能不是最新版，顺手核对一下发布页的 SHA-256）；Windows 10/11 64 位、已装 NVIDIA 驱动、能上网、显示器接 30HX 的 DP 口。
> 不用装 Git / Python / Rust / GPU-Z，也不用自己准备 VBIOS 文件。

1. **解压** 压缩包到一个文件夹（不要在压缩包里直接双击）。
2. 双击 **`CMP30HX-Setup.exe`** → 权限框点“是” →（如勾选了开核会弹“开核提醒”）→ 等绿色 **“安装完成”**（首次约 1~3 分钟）。
3. 点 **“立即重启”**。重启后显示器就会亮，PCIe 自动 3.0。

没有 VBIOS 文件也没关系：安装器会直接从显卡读取。

### 🖱 界面选项

| 选项 | 说明 |
|---|---|
| **开核：同时解锁 TPC/SM**（右上角，默认不勾选） | 默认按原厂 **22 SM** 安装。想要 22 → 24 SM 才勾选；勾选后安装前会弹 **“开核提醒”** 确认，点“否”本次仍按 22 SM 安装。开核可能功耗/温度升高、跑分变低或个别卡不稳定，取消勾选重装即可关掉 |
| **恢复原状（卸载）**（右下角） | 一键移除 EFI、启动项、计划任务和注册表设置，VBIOS 备份保留，可随时再装 |
| **打开日志文件** | 出问题时点它，把日志发给作者看 |

### ✅ 确认成功

管理员 PowerShell 运行：

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\cmp-display\verify_display.ps1
```

看到 `VERIFICATION: PASS` 即全部正常。

> `nvidia-smi` 里的 `PCIe Generation Current: 1` 是这张卡的误导显示，跑在 Gen3 也显示 1，别拿它判断。

---

## ❓ 常见问题

<details>
<summary><b>VBIOS 版本不是 90.16.58.00.21（比如 90.16.58.00.2E）能装吗？</b></summary>

新版会按 VBIOS 结构自动适配，同布局可直接用。若日志提示 `… needs a dedicated adapter`，说明结构不同，请把该卡 `.rom`（GPU-Z 点 Save BIOS，或 `VbiosGrab.exe --out xxx.rom`）发给作者加适配。
</details>

<details>
<summary><b>一定要先准备原厂 VBIOS 文件吗？</b></summary>

不用。安装器会自动找；找不到会直接从显卡里读（需要时重启一次自动抓取，装好自动继续）。
</details>

<details>
<summary><b>空闲 / 打开应用时黑一下马上恢复（看视频、玩游戏不闪）？</b></summary>

GPU 省电频率和加速频率切换时显示链路短暂失锁。把显卡锁在最高性能即可：

- NVIDIA 控制面板 → 管理 3D 设置 → 电源管理模式 = **首选最大性能**；或
- 管理员运行 `powershell -ExecutionPolicy Bypass -File .\scripts\performance_mode.ps1`（开机任务锁频，`-Disable` 可撤销；待机功耗约 26 W → 35 W）。
</details>

<details>
<summary><b>高刷新率（120 / 144 / 165 / 180 Hz）会闪吗？</b></summary>

2560×1440 下建议 **120 Hz**（最稳），144 Hz 可试，颜色深度 8 bpc，关 Adaptive-Sync / HDR。165 / 180 Hz 已超出 DP1.2 HBR2 带宽余量，会偶发黑一下，不建议用。
</details>

<details>
<summary><b>开核后跑分反而低了？</b></summary>

多出的 2 个 SM 在同一功耗墙下抢电降频。默认就是不开核（原厂 22 SM）；如果勾选过，取消勾选重装一次即可，或用 Afterburner 把 Power Limit 拉到 145 W。
</details>

<details>
<summary><b>PCIe 3.0 没成功？</b></summary>

看 `C:\ProgramData\cmp-display\gen3-set.log` 最后几行：`limited to PCIe Gen2` 表示主板插槽/延长线只支持 2.0；`NvAdminDevice not available` 表示驱动还没起来（新版会等 120 秒、登录后再试）。判断是否成功用 `verify_display.ps1`（Gen3 ≈ 12 GB/s，Gen2 ≈ 6.5，Gen1 ≈ 3.2）。
</details>

<details>
<summary><b>安装失败 / 卡住 / 会不会刷坏显卡？</b></summary>

点“打开日志文件”看最后几行。常见原因：没联网、杀毒拦截临时驱动（会自动改用重启抓取）、VBIOS 不是 30HX。全程不写闪存、不写熔丝，重启只会回到 Windows，不会变砖。
</details>

---

## 🧭 与其它 30HX 工具的关系

本仓库专注 **30HX 的显示输出解锁**（矿卡原厂 VBIOS 删空了显示表），并把所需环节做成一键包；底层 UEFI 解锁引擎来自社区的开源项目，与其它 30HX 工具是互补关系：

| 项目 | 侧重 | 与本仓库的关系 |
|---|---|---|
| **本仓库** | 30HX 显示解锁（DP/DVI）+ 一键安装 + VBIOS 自动适配 + 高刷/闪屏修复 | 本仓库内容 |
| [physicsdolphin/nv-uefi-unlocker](https://github.com/physicsdolphin/nv-uefi-unlocker) | 通用 UEFI 解锁引擎（SS / ReBAR / GPC-TPC） | 底层引擎，本仓库 UEFI 层基于它 |
| [Cyridd/cmpunlocker](https://github.com/Cyridd/cmpunlocker) | CMP 40HX 解锁（PCIe / 开核 / 显示） | EFI 补丁与显示解锁思路来源 |
| [cat3399/cmp40hx-display-unlock](https://github.com/cat3399/cmp40hx-display-unlock) | CMP 40HX 显示解锁研究 | BootNext 持久化思路来源 |
| [rommel193911-sudo/cmp30hx-unlocker](https://github.com/rommel193911-sudo/cmp30hx-unlocker) | 30HX 的 PCIe Gen3 / ReBAR / NVDEC / 动态开核（单文件） | 互补：它不做显示输出，显示解锁用本仓库 |

详见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。

---

## 🔧 技术细节（不想看可跳过）

<details>
<summary><b>原理 / 目录 / 命令行 / 致谢</b></summary>

**原理**：UEFI 小工具（`EFI\30HX\BOOTX64.EFI`）临时打开显示引擎和显示熔丝影子后进 Windows；注册表 `vbios` 覆盖里补回显示表让驱动点亮 DP；开机任务把 PCIe 切到 Gen3。不改显卡闪存。

**目录**

| 路径 | 内容 |
|---|---|
| `CMP30HX-Setup.exe` / `OneClick-Install.cmd` | 图形安装器 / 控制台版 |
| `scripts/` | 安装、卸载、自检、构建脚本 |
| `vbios/build_30hx_display_vbios.py` | 结构驱动的 VBIOS 补丁生成器 |
| `efi/` | UEFI 补丁与 `vbiosdump/` |
| `tools/` | `oneclick`（GUI）、`gen3set`、`vbiosgrab` |
| `docs/FINDINGS.md` | 实验记录与验证证据 |

**命令行**

```powershell
# 一键构建 + 安装（已有 VBIOS）
powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -StockVbios <你的.rom>
# 自动从显卡抓取 VBIOS
powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -AutoDump
# 开核（可选；不传就是默认的 22 SM）
powershell -ExecutionPolicy Bypass -File .\scripts\build_and_install.ps1 -StockVbios <你的.rom> -TpcUnlock
# 恢复原状
powershell -ExecutionPolicy Bypass -File .\scripts\uninstall_display.ps1
```

**不要做**：不要手动设置 `RmDisableSec2` / `RMDisableAcr` / `RmAllowPrivSecDisabled` / `RmDisableFsp` / `RmDisableGsp`（会导致蓝屏循环）。

**已验证**：ASUS CMP 30HX + 驱动 621.72 + 微星 H81，Gen3 x16、2560×1440@120/144 Hz 通过自检；其它板型/驱动/VBIOS 需自行验证。

**致谢与许可**：本仓库原创部分（30HX 显示解锁 EFI 补丁、VBIOS 补丁生成器、一键安装/还原工具）采用 GPL-2.0；UEFI 层与显示解锁思路参考 Cyridd/cmpunlocker、physicsdolphin/nv-uefi-unlocker、cat3399/cmp40hx-display-unlock 等，详见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。转载或二次打包请保留本仓库链接并注明来源。

</details>
