// CMP 30HX display unlock - "double-click and go" GUI installer.
//
// Put CMP30HX-Setup.exe in the repository root (next to OneClick-Install.cmd).
// Double-click it: UAC prompt (manifest requireAdministrator) -> it looks for a
// stock CMP 30HX VBIOS dump (*30hx*.rom / *90.16.58*.rom, or a previously
// captured C:\ProgramData\cmp-display\vbios.rom) next to the exe, in the
// user's Desktop / Documents / Downloads.  If none is found it does NOT ask for
// a file: scripts\build_and_install.ps1 -AutoDump captures the VBIOS from the
// card inside Windows, GPU-Z style (tools\vbiosgrab: temporary signed driver
// reads the GPU BAR0 flash window, no reboot) and continues the install.
// Only if that is blocked does it fall back to installing VBIOSDUMP.EFI on the
// ESP + one-shot BootNext; after that reboot a one-shot AtLogon task relaunches
// this installer (--resume) to finish.  Output is streamed into the window;
// exit code 42 means "VBIOS dump scheduled, reboot"; exit code 0 offers
// "Reboot now" / "Reboot later".
//
// Restore: the "恢复原状（卸载）" button at the bottom right (or running
// "CMP30HX-Setup.exe --uninstall [--yes]") runs scripts\uninstall_display.ps1
// with the same live log: removes the boot EFI, one-shot BootNext entry,
// scheduled tasks and the registry display profile (keeps the VBIOS backup),
// then offers to reboot.  A failed/partial install can be rolled back the same way.
//
// Build (Windows built-in .NET Framework 4 C# compiler, no SDK):
//   C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /optimize+ ^
//     /target:winexe /win32manifest:app.manifest ^
//     /r:System.Windows.Forms.dll /r:System.Drawing.dll ^
//     /out:..\..\CMP30HX-Setup.exe CMP30HXSetup.cs
//
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Text;
using System.Windows.Forms;

static class Program
{
    [STAThread]
    static void Main(string[] args)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new MainForm(args));
    }
}

class MainForm : Form
{
    TextBox logBox;
    Label statusLabel;
    Button btnInstall;
    Button btnReboot;
    Button btnLater;
    Button btnOpenLog;
    Button btnRestore;
    CheckBox chkTpc;
    CheckBox chkRebar;
    CheckBox chkSign;
    CheckBox chkEfiGen3;
    string repoDir;
    string vbios;
    string logFile;
    Process proc;
    bool running;
    bool restoring;
    bool autoRestore;
    bool skipConfirm;
    bool startTpc;
    bool startRebar;
    bool startSign;
    bool startEfiGen3 = true;
    bool autoResumed;
    int exitCode = -1;
    StreamWriter logWriter;

    public MainForm(string[] args)
    {
        repoDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
        // Arguments:
        //   <file.rom>          stock VBIOS dump
        //   --resume            passed by the one-shot AtLogon task after the VBIOS auto-dump boot
        //   --uninstall         start directly in "restore original state" mode
        //   --yes               skip the restore confirmation dialog
        //   --tpc               opt in to the optional TPC/SM core unlock (开核; default OFF)
        //   --no-tpc            keep the TPC/SM core unlock OFF (default; kept for compatibility)
        //   --rebar             opt in to the experimental 8 GiB ReBAR (default OFF)
        //   --no-rebar          keep ReBAR OFF (default)
        //   --sign-efi          opt in to Secure Boot self-signing (default OFF)
        //   --no-sign-efi       keep the EFI unsigned (default)
        //   --efi-gen3          EFI-stage Gen3 chain BOOTX64.EFI -> DISPLAY.EFI (default ON)
        //   --no-efi-gen3       disable the EFI Gen3 stage (Gen3 via Windows task only)
        if (args != null)
        {
            foreach (string a in args)
            {
                if (a == "--uninstall" || a == "--restore") autoRestore = true;
                else if (a == "--yes") skipConfirm = true;
                else if (a == "--no-tpc") startTpc = false;
                else if (a == "--tpc") startTpc = true;
                else if (a == "--no-rebar") startRebar = false;
                else if (a == "--rebar") startRebar = true;
                else if (a == "--no-sign-efi") startSign = false;
                else if (a == "--sign-efi") startSign = true;
                else if (a == "--no-efi-gen3") startEfiGen3 = false;
                else if (a == "--efi-gen3") startEfiGen3 = true;
                else if (a == "--resume") autoResumed = true;
                else if (File.Exists(a)) vbios = a;
            }
        }

        Text = "CMP 30HX 显示解锁 一键安装 / 恢复";
        ClientSize = new Size(820, 560);
        StartPosition = FormStartPosition.CenterScreen;
        MinimumSize = new Size(700, 460);
        BackColor = Color.White;
        Font = new Font("Microsoft YaHei UI", 9.5f);
        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

        Label title = new Label();
        title.Text = "CMP 30HX 显示解锁 + PCIe Gen3 一键安装 v1.0.4";
        title.Font = new Font("Microsoft YaHei UI", 13.5f, FontStyle.Bold);
        title.AutoSize = true;
        title.Location = new Point(18, 10);
        Controls.Add(title);

        // Optional TPC/SM core unlock (开核). Default OFF (stock 22 SM); the user
        // must tick the box (or pass --tpc) to unlock 24 SM. Unchecked writes
        // EFI\40HX\TPC.CFG = 0.
        chkTpc = new CheckBox();
        chkTpc.Text = "开核：同时解锁 TPC/SM";
        chkTpc.AutoSize = false;
        chkTpc.Size = new Size(240, 24);
        chkTpc.Location = new Point(560, 4);
        chkTpc.Anchor = AnchorStyles.Top | AnchorStyles.Right;
        chkTpc.Font = new Font("Microsoft YaHei UI", 9f);
        chkTpc.Checked = startTpc;
        Controls.Add(chkTpc);

        // Optional experimental 8 GiB ReBAR (default OFF). The user must tick
        // the box (or pass --rebar); unchecked writes EFI\40HX\REBAR.CFG = 0.
        chkRebar = new CheckBox();
        chkRebar.Text = "ReBAR：8 GiB（实验性）";
        chkRebar.AutoSize = false;
        chkRebar.Size = new Size(240, 24);
        chkRebar.Location = new Point(560, 28);
        chkRebar.Anchor = AnchorStyles.Top | AnchorStyles.Right;
        chkRebar.Font = new Font("Microsoft YaHei UI", 9f);
        chkRebar.Checked = startRebar;
        Controls.Add(chkRebar);

        // Optional Secure Boot self-signing (default OFF): signs the ESP EFI with
        // a self-signed code-signing cert and exports CMP30HX-SB.cer; the user must
        // append the cert to BIOS Authorized Signatures (db) before enabling
        // Secure Boot.
        chkSign = new CheckBox();
        chkSign.Text = "Secure Boot：自签 EFI（高级）";
        chkSign.AutoSize = false;
        chkSign.Size = new Size(240, 24);
        chkSign.Location = new Point(560, 52);
        chkSign.Anchor = AnchorStyles.Top | AnchorStyles.Right;
        chkSign.Font = new Font("Microsoft YaHei UI", 9f);
        chkSign.Checked = startSign;
        Controls.Add(chkSign);

        // EFI-stage Gen3 (default ON): BOOTX64.EFI = Gen3 stage -> DISPLAY.EFI = display stage.
        chkEfiGen3 = new CheckBox();
        chkEfiGen3.Text = "EFI Gen3 阶段（推荐）";
        chkEfiGen3.AutoSize = false;
        chkEfiGen3.Size = new Size(240, 24);
        chkEfiGen3.Location = new Point(560, 76);
        chkEfiGen3.Anchor = AnchorStyles.Top | AnchorStyles.Right;
        chkEfiGen3.Font = new Font("Microsoft YaHei UI", 9f);
        chkEfiGen3.Checked = startEfiGen3;
        Controls.Add(chkEfiGen3);

        Label sub = new Label();
        sub.Text = "不改 BIOS、不写熔丝。自动找/抓 VBIOS 并安装；装好后可随时点右下角“恢复原状”还原（保留 VBIOS 备份）。";
        sub.AutoSize = true;
        sub.ForeColor = Color.DimGray;
        sub.Location = new Point(20, 104);
        Controls.Add(sub);

        statusLabel = new Label();
        statusLabel.Text = "准备中...";
        statusLabel.Font = new Font("Microsoft YaHei UI", 10.5f, FontStyle.Bold);
        statusLabel.AutoSize = true;
        statusLabel.Location = new Point(20, 126);
        statusLabel.ForeColor = Color.FromArgb(0, 90, 0);
        Controls.Add(statusLabel);

        logBox = new TextBox();
        logBox.Multiline = true;
        logBox.ReadOnly = true;
        logBox.ScrollBars = ScrollBars.Both;
        logBox.WordWrap = false;
        logBox.Font = new Font("Consolas", 9f);
        logBox.BackColor = Color.FromArgb(250, 250, 250);
        logBox.Location = new Point(20, 148);
        logBox.Size = new Size(780, 340);
        logBox.Anchor = AnchorStyles.Top | AnchorStyles.Bottom | AnchorStyles.Left | AnchorStyles.Right;
        Controls.Add(logBox);

        btnInstall = new Button();
        btnInstall.Text = "开始安装";
        btnInstall.Size = new Size(130, 38);
        btnInstall.Location = new Point(20, 504);
        btnInstall.Anchor = AnchorStyles.Bottom | AnchorStyles.Left;
        btnInstall.Click += delegate { StartFlow(); };
        Controls.Add(btnInstall);

        btnReboot = new Button();
        btnReboot.Text = "立即重启";
        btnReboot.Size = new Size(130, 38);
        btnReboot.Location = new Point(20, 504);
        btnReboot.Anchor = AnchorStyles.Bottom | AnchorStyles.Left;
        btnReboot.Visible = false;
        btnReboot.Click += OnReboot;
        Controls.Add(btnReboot);

        btnLater = new Button();
        btnLater.Text = "稍后重启";
        btnLater.Size = new Size(110, 38);
        btnLater.Location = new Point(160, 504);
        btnLater.Anchor = AnchorStyles.Bottom | AnchorStyles.Left;
        btnLater.Visible = false;
        btnLater.Click += delegate { Close(); };
        Controls.Add(btnLater);

        btnOpenLog = new Button();
        btnOpenLog.Text = "打开日志文件";
        btnOpenLog.Size = new Size(130, 38);
        btnOpenLog.Location = new Point(280, 504);
        btnOpenLog.Anchor = AnchorStyles.Bottom | AnchorStyles.Left;
        btnOpenLog.Visible = false;
        btnOpenLog.Click += delegate
        {
            try { Process.Start("notepad.exe", logFile); } catch { }
        };
        Controls.Add(btnOpenLog);

        btnRestore = new Button();
        btnRestore.Text = "恢复原状（卸载）";
        btnRestore.Size = new Size(150, 38);
        btnRestore.Location = new Point(650, 504);
        btnRestore.Anchor = AnchorStyles.Bottom | AnchorStyles.Right;
        btnRestore.Click += delegate { StartRestore(); };
        Controls.Add(btnRestore);

        // Do not start installing just because the window opened: users who only
        // want to restore an existing install must be able to click 恢复原状 first
        // (issue #4). Auto-start only for the scripted flows: --uninstall,
        // --resume (after the VBIOS dump reboot) or a dropped/passed .rom file.
        Shown += delegate
        {
            if (autoRestore) StartRestore();
            else if (autoResumed || vbios != null) StartFlow();
            else
            {
                statusLabel.Text = "准备就绪：确认选项后点左下角“开始安装”，或点右下角“恢复原状（卸载）”。";
                statusLabel.ForeColor = Color.FromArgb(0, 90, 0);
            }
        };
        FormClosing += delegate(object s, FormClosingEventArgs e)
        {
            if (running)
            {
                e.Cancel = true;
                statusLabel.Text = "正在操作，请等待完成（不要关闭窗口）...";
            }
        };
    }

    void AppendLog(string line)
    {
        if (logBox.TextLength > 400000) logBox.Text = logBox.Text.Substring(200000);
        logBox.AppendText(line + "\r\n");
        try { if (logWriter != null) { logWriter.WriteLine(line); logWriter.Flush(); } } catch { }
    }

    static string FindRepoBuilder(string dir)
    {
        string p = Path.Combine(dir, @"scripts\build_and_install.ps1");
        if (File.Exists(p)) return p;
        try
        {
            DirectoryInfo parent = Directory.GetParent(dir);
            if (parent != null)
            {
                p = Path.Combine(parent.FullName, @"scripts\build_and_install.ps1");
                if (File.Exists(p)) return p;
            }
        }
        catch { }
        return null;
    }

    string AutoFindVbios()
    {
        List<string> dirs = new List<string>();
        dirs.Add(repoDir);
        try { DirectoryInfo p = Directory.GetParent(repoDir); if (p != null) dirs.Add(p.FullName); } catch { }
        string profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        dirs.Add(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory));
        dirs.Add(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments));
        dirs.Add(Path.Combine(profile, "Downloads"));
        string[] patterns = { "*30hx*.rom", "*30hx*.bin", "*90.16.58*.rom" };
        List<string> cands = new List<string>();
        foreach (string d in dirs)
        {
            if (string.IsNullOrEmpty(d) || !Directory.Exists(d)) continue;
            foreach (string pat in patterns)
            {
                try
                {
                    foreach (string f in Directory.GetFiles(d, pat, SearchOption.AllDirectories))
                    {
                        string name = Path.GetFileName(f).ToLowerInvariant();
                        if (name.Contains("override") || name.Contains("final") || name.Contains("var") ||
                            name.Contains("mod") || name.Contains("backup") || name.Contains("cmpunlocker") ||
                            name.Contains("gen2") || name.Contains("patched")) continue;
                        if (!cands.Contains(f)) cands.Add(f);
                    }
                }
                catch { }
                if (cands.Count > 0) break;
            }
            if (cands.Count > 0) break;
        }
        if (cands.Count == 1) return cands[0];
        // more than one: prefer "stock" in the name
        if (cands.Count > 1)
        {
            foreach (string c in cands) if (Path.GetFileName(c).ToLowerInvariant().Contains("stock")) return c;
        }
        if (cands.Count > 0) return null;
        // VBIOS previously captured from the card by VBIOSDUMP.EFI
        string savedRaw = @"C:\ProgramData\cmp-display\vbios.rom";
        if (File.Exists(savedRaw)) return savedRaw;
        return null;
    }

    void StartFlow()
    {
        string builder = FindRepoBuilder(repoDir);
        if (builder == null)
        {
            statusLabel.Text = "找不到 scripts\\build_and_install.ps1";
            statusLabel.ForeColor = Color.Firebrick;
            AppendLog("请把 CMP30HX-Setup.exe 放在本仓库根目录（和 OneClick-Install.cmd 同一个文件夹）再运行。");
            AppendLog("当前目录: " + repoDir);
            return;
        }
        if (vbios == null || !File.Exists(vbios))
        {
            vbios = AutoFindVbios();
            if (vbios != null) AppendLog("自动找到原厂 VBIOS: " + vbios);
        }
        // 开核提醒：勾选“开核”时安装前确认一次（--no-tpc 不勾选、--resume 续装、--yes 跳过不弹）。
        if (chkTpc.Checked && !skipConfirm && !autoResumed)
        {
            DialogResult tpc = MessageBox.Show(this,
                "你勾选了“开核：同时解锁 TPC/SM”。\r\n\r\n" +
                "• 会把显卡从原厂 22 个 SM 解锁到 24 个 SM（多 2 个）；\r\n" +
                "• 可能带来：功耗/温度升高、跑分反而变低、个别卡不稳定或花屏；\r\n" +
                "• 不想开核请点“否”，本次会按原厂 22 SM 安装；\r\n" +
                "• 装好后随时可以重新运行本安装器改选。\r\n\r\n" +
                "确认开启开核并继续安装？",
                "开核提醒", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2);
            if (tpc != DialogResult.Yes) chkTpc.Checked = false;
        }
        // ReBAR 提醒（实验性，默认关）：勾选时安装前确认一次。
        if (chkRebar.Checked && !skipConfirm && !autoResumed)
        {
            DialogResult rb = MessageBox.Show(this,
                "你勾选了“ReBAR：8 GiB（实验性）”。\r\n\r\n" +
                "• 只对 30HX 的 BAR1 做 8 GiB 重定位（EFI 阶段，易失；不改 BIOS、不刷写）；\r\n" +
                "• 需要 BIOS 打开 Above 4G Decoding，并有 8 GiB 对齐的空闲 64 位 MMIO 空间，否则 EFI 会跳过（保持原 BAR）；\r\n" +
                "• 属于实验功能，可能与部分主板/驱动不兼容；万一开启后系统进不去，可在 WinRE 里删除 ESP 的 \\EFI\\40HX\\REBAR.CFG 或重跑安装器取消勾选；\r\n" +
                "• 不想要 ReBAR 请点“否”，本次不启用。\r\n\r\n" +
                "确认启用 ReBAR 并继续安装？",
                "ReBAR 提醒", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2);
            if (rb != DialogResult.Yes) chkRebar.Checked = false;
        }
        // Secure Boot 自签提醒（默认关）：勾选时安装前确认一次。
        if (chkSign.Checked && !skipConfirm && !autoResumed)
        {
            DialogResult sg = MessageBox.Show(this,
                "你勾选了“Secure Boot：自签 EFI（高级）”。\r\n\r\n" +
                "• 安装器会生成一张自签代码签名证书（本地计算机\\个人，CN=CMP30HX-EFI-SelfSign），用它给 ESP 上的显示 EFI 签名，并导出公钥证书到 C:\\ProgramData\\cmp-display\\CMP30HX-SB.cer；\r\n" +
                "• 仅签名还不够：必须进 BIOS → Key Management → Secure Boot → Authorized Signatures (db) → Append，把这个 .cer 加进去（菜单灰色时通常要先清 PK / 进入 Setup Mode），然后才能开启 Secure Boot；\r\n" +
                "• 不同主板菜单名不同；证书追加后不要从 Windows 证书存储里删掉它（重签会复用它）；\r\n" +
                "• 不会自动改 BIOS 的 Secure Boot 设置；不勾选则保持未签名（Secure Boot 需关闭）。\r\n\r\n" +
                "确认启用 Secure Boot 自签并继续安装？",
                "Secure Boot 自签提醒", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2);
            if (sg != DialogResult.Yes) chkSign.Checked = false;
        }
        bool autoDump = (vbios == null || !File.Exists(vbios));

        string work = @"C:\ProgramData\cmp-display\work";
        try { Directory.CreateDirectory(work); } catch { }
        logFile = Path.Combine(work, "setup-gui-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".log");
        try { logWriter = new StreamWriter(logFile, false, new UTF8Encoding(false)); } catch { logWriter = null; }

        statusLabel.Text = "正在构建并安装，请稍候（首次可能需要几分钟下载工具链）...";
        statusLabel.ForeColor = Color.FromArgb(0, 70, 160);
        AppendLog("CMP 30HX 一键安装  " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
        if (autoDump)
        {
            AppendLog("VBIOS: 未找到现成文件，将自动从显卡抓取（Windows 内直接读取，通常无需重启；若被系统拦截才回退为重启一次抓取）");
        }
        else
        {
            AppendLog("VBIOS: " + vbios);
        }
        AppendLog("开核 (TPC/SM): " + (chkTpc.Checked ? "ON（解锁非缺陷 TPC）" : "OFF（默认，保持原厂熔丝配置）"));
        AppendLog("ReBAR 8 GiB (实验性): " + (chkRebar.Checked ? "ON（需要 BIOS Above 4G Decoding + 8 GiB 对齐 MMIO）" : "OFF（默认）"));
        AppendLog("Secure Boot 自签 EFI: " + (chkSign.Checked ? "ON（装好后需把 CMP30HX-SB.cer 加入 BIOS Authorized Signatures (db)）" : "OFF（默认，EFI 未签名，Secure Boot 需关闭）"));
        AppendLog("EFI Gen3 阶段: " + (chkEfiGen3.Checked ? "ON（BOOTX64.EFI = Gen3 阶段 -> DISPLAY.EFI = 显示阶段 -> Windows）" : "OFF（只用 Windows 任务设 Gen3）"));
        AppendLog("日志 : " + logFile);
        AppendLog("");

        string tpcArg = chkTpc.Checked ? " -TpcUnlock" : " -NoTpcUnlock";
        string rebarArg = chkRebar.Checked ? " -Rebar" : " -NoRebar";
        string signArg = chkSign.Checked ? " -SignEfi" : " -NoSignEfi";
        string efiGen3Arg = chkEfiGen3.Checked ? "" : " -NoEfiGen3";
        string extraArgs;
        if (autoDump)
        {
            // One-shot dump: the script builds VBIOSDUMP.EFI, arms BootNext and
            // registers a one-shot AtLogon task that relaunches this exe with --resume.
            // Carry the 开核 choice over to the resumed run with --no-tpc.
            string resumeArgs = "--resume" + (chkTpc.Checked ? " --tpc" : " --no-tpc") + (chkRebar.Checked ? " --rebar" : " --no-rebar") + (chkSign.Checked ? " --sign-efi" : " --no-sign-efi") + (chkEfiGen3.Checked ? " --efi-gen3" : " --no-efi-gen3");
            extraArgs = " -AutoDump -ResumeExe '" + Application.ExecutablePath.Replace("'", "''") +
                        "' -ResumeArgs '" + resumeArgs + "'" + tpcArg + rebarArg + signArg + efiGen3Arg;
        }
        else
        {
            extraArgs = " -StockVbios '" + vbios.Replace("'", "''") + "'" + tpcArg + rebarArg + signArg + efiGen3Arg;
        }
        string psCmd = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" +
                       builder.Replace("'", "''") + "'" + extraArgs;

        restoring = false;
        btnInstall.Enabled = false;
        btnRestore.Enabled = false;
        btnReboot.Visible = false;
        btnLater.Visible = false;
        btnOpenLog.Visible = false;
        StartProcess(psCmd);
    }

    string FindScript(string rel)
    {
        string p = Path.Combine(repoDir, rel);
        if (File.Exists(p)) return p;
        try
        {
            DirectoryInfo parent = Directory.GetParent(repoDir);
            if (parent != null)
            {
                p = Path.Combine(parent.FullName, rel);
                if (File.Exists(p)) return p;
            }
        }
        catch { }
        return null;
    }

    void StartRestore()
    {
        if (running) return;
        string script = FindScript(@"scripts\uninstall_display.ps1");
        if (script == null)
        {
            statusLabel.Text = "找不到 scripts\\uninstall_display.ps1";
            statusLabel.ForeColor = Color.Firebrick;
            AppendLog("请把 CMP30HX-Setup.exe 放在本仓库根目录（和 OneClick-Install.cmd 同一个文件夹）再运行。");
            return;
        }
        if (!skipConfirm)
        {
            DialogResult r = MessageBox.Show(this,
                "恢复原状（卸载显示解锁）将：\r\n\r\n" +
                "  • 移除开机运行的解锁 EFI 与一次性启动项（BootNext）\r\n" +
                "  • 删除计划任务 CMP30HX-DisplayBootNext / CMP30HX-Gen3Speed（及残留的 CMP30HX-DumpResume）\r\n" +
                "  • 还原显卡注册表显示 profile（vbios 覆盖等），并移除 EFI 分区上的 TPC.CFG / REBAR.CFG 策略文件\r\n" +
                "  • 自签证书（CMP30HX-SB.cer 与本地证书存储）会保留，方便以后重签\r\n\r\n" +
                "你自己的 VBIOS 备份（C:\\ProgramData\\cmp-display\\vbios.rom）会保留，之后仍可一键重新安装。\r\n" +
                "恢复后需要重启电脑才会回到未解锁状态。继续恢复？",
                "CMP 30HX 恢复原状", MessageBoxButtons.YesNo, MessageBoxIcon.Warning);
            if (r != DialogResult.Yes) return;
        }
        try { if (logWriter != null) { logWriter.Close(); logWriter = null; } } catch { }
        string work = @"C:\ProgramData\cmp-display\work";
        try { Directory.CreateDirectory(work); } catch { }
        logFile = Path.Combine(work, "setup-gui-restore-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".log");
        try { logWriter = new StreamWriter(logFile, false, new UTF8Encoding(false)); } catch { logWriter = null; }

        restoring = true;
        btnInstall.Enabled = false;
        btnRestore.Enabled = false;
        btnReboot.Visible = false;
        btnLater.Visible = false;
        btnOpenLog.Visible = false;
        statusLabel.Text = "正在恢复原状（移除 EFI、启动项、计划任务和注册表 profile），请稍候...";
        statusLabel.ForeColor = Color.FromArgb(160, 90, 0);
        AppendLog("");
        AppendLog("CMP 30HX 恢复原状  " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
        AppendLog("日志 : " + logFile);
        AppendLog("");
        string psCmd = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" + script.Replace("'", "''") + "'";
        StartProcess(psCmd);
    }

    void StartProcess(string psCmd)
    {
        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = "powershell.exe";
        psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -Command \"" + psCmd.Replace("\"", "\\\"") + "\"";
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.RedirectStandardInput = true;
        psi.StandardOutputEncoding = Encoding.UTF8;
        psi.StandardErrorEncoding = Encoding.UTF8;
        proc = new Process();
        proc.StartInfo = psi;
        proc.EnableRaisingEvents = true;
        proc.OutputDataReceived += delegate(object s, DataReceivedEventArgs e)
        {
            if (e.Data != null) BeginInvoke(new Action<string>(AppendLog), e.Data);
        };
        proc.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e)
        {
            if (e.Data != null) BeginInvoke(new Action<string>(AppendLog), e.Data);
        };
        proc.Exited += delegate { BeginInvoke(new Action(OnProcessExit)); };
        running = true;
        proc.Start();
        proc.BeginOutputReadLine();
        proc.BeginErrorReadLine();
    }

    void OnProcessExit()
    {
        running = false;
        try { exitCode = proc.ExitCode; } catch { exitCode = -1; }
        btnInstall.Enabled = true;
        btnRestore.Enabled = true;
        // 开始安装 takes the same bottom-left slot as 立即重启: hide it whenever
        // 立即重启 is shown, show it again on failure / after restore.
        btnInstall.Visible = !((restoring && exitCode == 0) || (!restoring && (exitCode == 0 || exitCode == 42)));
        if (restoring && exitCode == 0)
        {
            statusLabel.Text = "恢复完成！重启后回到未解锁状态（之后可随时再双击本安装器重新解锁）。";
            statusLabel.ForeColor = Color.FromArgb(0, 120, 0);
            AppendLog("");
            AppendLog("========== RESTORE COMPLETE ==========");
            AppendLog("已移除解锁 EFI、一次性启动项、计划任务和显卡注册表 profile；VBIOS 备份仍保留。");
            AppendLog("点“立即重启”让显卡回到未解锁状态。");
            btnOpenLog.Visible = true;
            btnLater.Text = "稍后重启";
            btnLater.Visible = true;
            btnReboot.Visible = true;
            btnReboot.Focus();
        }
        else if (restoring)
        {
            statusLabel.Text = "恢复失败 (exit " + exitCode + ")，请查看日志。";
            statusLabel.ForeColor = Color.Firebrick;
            AppendLog("");
            AppendLog("========== RESTORE FAILED (exit " + exitCode + ") ==========");
            btnOpenLog.Visible = true;
            btnLater.Text = "关闭";
            btnLater.Visible = true;
        }
        else if (exitCode == 42)
        {
            statusLabel.Text = "已安排重启自动抓取 VBIOS：重启后会自动继续安装（请重新登录 Windows）。";
            statusLabel.ForeColor = Color.FromArgb(160, 90, 0);
            AppendLog("");
            AppendLog("========== VBIOS DUMP SCHEDULED (exit 42) ==========");
            AppendLog("下一步：点“立即重启”。开机前会先运行一次 VBIOSDUMP.EFI 从显卡读取 VBIOS");
            AppendLog("（只读，不刷写），随后进入 Windows；登录后本安装器会自动重新打开并继续安装。");
            AppendLog("如果登录后没有自动弹出，请再双击一次本安装器即可。");
            btnOpenLog.Visible = true;
            btnLater.Text = "稍后重启";
            btnLater.Visible = true;
            btnReboot.Visible = true;
            btnReboot.Focus();
        }
        else if (exitCode == 0)
        {
            statusLabel.Text = "安装完成！重启后生效：显示解锁（DP）+ PCIe Gen3 x16。";
            statusLabel.ForeColor = Color.FromArgb(0, 120, 0);
            AppendLog("");
            AppendLog("========== INSTALL COMPLETE ==========");
            AppendLog("重启后可用以下命令自检：");
            AppendLog("  powershell -ExecutionPolicy Bypass -File C:\\ProgramData\\cmp-display\\verify_display.ps1");
            btnOpenLog.Visible = true;
            btnLater.Text = "稍后重启";
            btnLater.Visible = true;
            btnReboot.Visible = true;
            btnReboot.Focus();
        }
        else
        {
            statusLabel.Text = "安装失败 (exit " + exitCode + ")，请查看日志。";
            statusLabel.ForeColor = Color.Firebrick;
            AppendLog("");
            AppendLog("========== INSTALL FAILED (exit " + exitCode + ") ==========");
            AppendLog("常见原因：没有联网（Git/Python3/Rust 工具链会自动下载，需要网络）、VBIOS 不是 CMP 30HX，或该 VBIOS 布局暂不支持（看上面日志里的锚点提示，例如 TMDS/DP table not found）。");
            btnOpenLog.Visible = true;
            btnLater.Text = "关闭";
            btnLater.Visible = true;
        }
        try { if (logWriter != null) { logWriter.Close(); logWriter = null; } } catch { }
    }

    void OnReboot(object sender, EventArgs e)
    {
        try
        {
            Process.Start(new ProcessStartInfo("shutdown.exe", "/r /t 5 /c \"CMP 30HX display unlock installed\"") { WindowStyle = ProcessWindowStyle.Hidden });
            statusLabel.Text = "5 秒后重启...";
            btnReboot.Enabled = false;
            btnLater.Enabled = false;
        }
        catch (Exception ex)
        {
            MessageBox.Show("无法执行重启: " + ex.Message + "\n请手动重启。", Text, MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }
}
