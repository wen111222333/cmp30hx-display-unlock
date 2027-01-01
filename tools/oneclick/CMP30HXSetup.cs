// CMP 30HX display unlock - "double-click and go" GUI installer.
//
// Place the built CMP30HX-Setup.exe next to OneClick-Install.cmd (Release zip
// root, or the repository root after running tools\oneclick\build.ps1; the
// compiled EXE is not committed to git).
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
//   powershell -ExecutionPolicy Bypass -File tools\oneclick\build.ps1
// or directly:
//   C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /optimize+ ^
//     /target:winexe /win32manifest:app.manifest ^
//     /r:System.Windows.Forms.dll /r:System.Drawing.dll ^
//     /out:..\..\CMP30HX-Setup.exe CMP30HXSetup.cs
// (the in-box csc is not deterministic: PE timestamp/MVID differ per build)
//
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

static class Program
{
    [DllImport("kernel32.dll")]
    static extern bool AttachConsole(int dwProcessId);

    static string FindCliFile(string repoRel, string installedName)
    {
        string dir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
        foreach (string baseDir in new string[] { dir, Path.Combine(dir, "scripts") })
        {
            string p = Path.Combine(baseDir, repoRel.Replace('/', Path.DirectorySeparatorChar));
            if (File.Exists(p)) return p;
            p = Path.Combine(baseDir, installedName);
            if (File.Exists(p)) return p;
        }
        string inst = Path.Combine(@"C:\ProgramData\cmp-display", installedName);
        if (File.Exists(inst)) return inst;
        return null;
    }

    static int RunPsCommand(string psCmd)
    {
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = "powershell.exe";
            psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -Command \"[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; " + psCmd.Replace("\"", "\\\"") + "\"";
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.StandardOutputEncoding = Encoding.UTF8;
            psi.StandardErrorEncoding = Encoding.UTF8;
            using (Process p = Process.Start(psi))
            {
                string o = p.StandardOutput.ReadToEnd();
                string e = p.StandardError.ReadToEnd();
                p.WaitForExit();
                if (!string.IsNullOrEmpty(o)) Console.Out.Write(o);
                if (!string.IsNullOrEmpty(e)) Console.Error.Write(e);
                return p.ExitCode;
            }
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine("CLI failed: " + ex.Message);
            return 1;
        }
    }

    static int RunCli(string mode)
    {
        AttachConsole(-1);
        if (mode == "--status")
        {
            string ss = FindCliFile("scripts/status_summary.ps1", "status_summary.ps1");
            if (ss == null) { Console.Error.WriteLine("status_summary.ps1 not found"); return 1; }
            return RunPsCommand("& '" + ss.Replace("'", "''") + "'");
        }
        if (mode == "--self-test")
        {
            string verify = FindCliFile("scripts/verify_display.ps1", "verify_display.ps1");
            string bench = FindCliFile("scripts/bench_gpu.py", "bench_gpu.py");
            if (bench == null) { Console.Error.WriteLine("bench_gpu.py not found"); return 1; }
            string cmd = "";
            if (verify != null) cmd += "& '" + verify.Replace("'", "''") + "'; ";
            cmd += "$py = 'python'; $pf = 'C:\\ProgramData\\cmp-display\\python-path.txt'; if (Test-Path -LiteralPath $pf) { $x = ((Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Select-Object -First 1) + '').Trim(); if ($x -and (Test-Path -LiteralPath $x)) { $py = $x } }; & $py '" + bench.Replace("'", "''") + "'";
            return RunPsCommand(cmd);
        }
        if (mode == "--collect")
        {
            string cr = FindCliFile("scripts/collect_reports.ps1", "collect_reports.ps1");
            if (cr == null) { Console.Error.WriteLine("collect_reports.ps1 not found"); return 1; }
            return RunPsCommand("& '" + cr.Replace("'", "''") + "'");
        }
        if (mode == "--clean-old")
        {
            string co = FindCliFile("scripts/clean_old_tools.ps1", "clean_old_tools.ps1");
            if (co == null) { Console.Error.WriteLine("clean_old_tools.ps1 not found"); return 1; }
            return RunPsCommand("& '" + co.Replace("'", "''") + "'");
        }
        return 1;
    }

    [STAThread]
    static void Main(string[] args)
    {
        if (args != null)
        {
            foreach (string a in args)
            {
                if (a == "--status" || a == "--self-test" || a == "--collect" || a == "--clean-old")
                {
                    Environment.ExitCode = RunCli(a);
                    return;
                }
            }
        }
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
    Button btnRefresh;
    Button btnBench;
    Button btnCheckFix;
    Button btnGen3;
    Button btnGen2;
    Button btnCollect;
    Button btnEmergency;
    Button btnCleanOld;
    TextBox infoBox;
    CheckBox chkPower;
    CheckBox chkTpc;
    Panel advPanel;
    Button btnAdv;
    bool advShown;
    ToolTip tip;
    ProgressBar progBar;
    bool statusQuerying;
    bool progIsMarquee;
    Button btnAbout;
    Button btnUpdate;
    CheckBox chkRebar;
    CheckBox chkAudio;
    CheckBox chkSign;
    CheckBox chkEfiGen3;
    CheckBox chkPowerLimit;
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
    bool startAudio;
    bool startSign;
    bool startEfiGen3 = true;
    bool startPowerTweaks = true;
    bool startPowerLimit145 = false;
    bool autoResumed;
    int exitCode = -1;
    const string ReleaseTag = "v1.0.8";
    const string GuiVersion = "v1.2.2";
    StreamWriter logWriter;
    string opMode = "install";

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
        //   --power145          145 W power limit with boot persistence (default OFF, stock 125 W)
        //   --no-power145       keep/restore stock 125 W (remove CMP30HX-PowerLimit)
        LoadPrefs();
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
                else if (a == "--no-audio") startAudio = false;
                else if (a == "--audio") startAudio = true;
                else if (a == "--no-sign-efi") startSign = false;
                else if (a == "--sign-efi") startSign = true;
                else if (a == "--no-efi-gen3") startEfiGen3 = false;
                else if (a == "--efi-gen3") startEfiGen3 = true;
                else if (a == "--power-tweaks") startPowerTweaks = true;
                else if (a == "--no-power-tweaks") startPowerTweaks = false;
                else if (a == "--power145") startPowerLimit145 = true;
                else if (a == "--no-power145") startPowerLimit145 = false;
                else if (a == "--resume") autoResumed = true;
                else if (File.Exists(a)) vbios = a;
            }
        }

        Text = "30HX 解锁工具";
        ClientSize = new Size(920, 680);
        StartPosition = FormStartPosition.CenterScreen;
        MinimumSize = new Size(820, 600);
        BackColor = Color.FromArgb(243, 245, 249);
        Font = new Font("Microsoft YaHei UI", 9.5f);
        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

        // ---- header banner ----
        Panel header = new Panel();
        header.Dock = DockStyle.Top;
        header.Height = 64;
        header.BackColor = Color.FromArgb(31, 78, 121);
        Controls.Add(header);

        Label title = new Label();
        title.Text = "30HX 解锁工具";
        title.Font = new Font("Microsoft YaHei UI", 16f, FontStyle.Bold);
        title.ForeColor = Color.White;
        title.AutoSize = true;
        title.BackColor = Color.Transparent;
        title.Location = new Point(18, 8);
        header.Controls.Add(title);

        Label ver = new Label();
        ver.Text = "CMP 30HX 显示解锁 + PCIe Gen3  ·  一键安装 / 恢复  ·  " + GuiVersion;
        ver.Font = new Font("Microsoft YaHei UI", 9f);
        ver.ForeColor = Color.FromArgb(198, 220, 242);
        ver.AutoSize = true;
        ver.BackColor = Color.Transparent;
        ver.Location = new Point(22, 38);
        header.Controls.Add(ver);

        Label sub = new Label();
        sub.Text = "不改 BIOS · 不写熔丝 · 自动找/抓 VBIOS · 随时恢复原状";
        sub.Font = new Font("Microsoft YaHei UI", 8.5f);
        sub.ForeColor = Color.FromArgb(198, 220, 242);
        sub.AutoSize = true;
        sub.BackColor = Color.Transparent;
        sub.Anchor = AnchorStyles.Top | AnchorStyles.Right;
        sub.Location = new Point(ClientSize.Width - 410, 40);
        header.Controls.Add(sub);

        btnUpdate = MakeFlatButton("检查更新", 76, 24, Color.FromArgb(31, 78, 121), Color.FromArgb(225, 238, 250), Color.FromArgb(96, 140, 180));
        btnUpdate.Font = new Font("Microsoft YaHei UI", 8f);
        btnUpdate.Location = new Point(ClientSize.Width - 20 - 76, 8);
        btnUpdate.Anchor = AnchorStyles.Top | AnchorStyles.Right;
        btnUpdate.Click += delegate { CheckForUpdates(); };
        header.Controls.Add(btnUpdate);

        btnAbout = MakeFlatButton("关于", 56, 24, Color.FromArgb(31, 78, 121), Color.FromArgb(225, 238, 250), Color.FromArgb(96, 140, 180));
        btnAbout.Font = new Font("Microsoft YaHei UI", 8f);
        btnAbout.Location = new Point(ClientSize.Width - 20 - 76 - 6 - 56, 8);
        btnAbout.Anchor = AnchorStyles.Top | AnchorStyles.Right;
        btnAbout.Click += delegate { ShowAbout(); };
        header.Controls.Add(btnAbout);

        // ---- status line + advanced toggle ----
        statusLabel = new Label();
        statusLabel.Text = "准备中...";
        statusLabel.Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold);
        statusLabel.AutoSize = false;
        statusLabel.AutoEllipsis = true;
        statusLabel.Location = new Point(20, 78);
        statusLabel.Size = new Size(740, 24);
        statusLabel.ForeColor = Color.FromArgb(0, 90, 0);
        statusLabel.BackColor = Color.Transparent;
        Controls.Add(statusLabel);

        // thin progress bar: marquee while working / reading status, determinate for install steps
        progBar = new ProgressBar();
        progBar.Minimum = 0; progBar.Maximum = 100; progBar.Value = 0;
        progBar.Style = ProgressBarStyle.Continuous;
        progBar.Size = new Size(880, 6);
        progBar.Location = new Point(20, 104);
        progBar.Visible = false;
        Controls.Add(progBar);

        btnAdv = MakeFlatButton("高级选项 ▾", 112, 28, Color.White, Color.FromArgb(55, 65, 81), Color.FromArgb(203, 213, 225));
        btnAdv.Font = new Font("Microsoft YaHei UI", 8.5f);
        btnAdv.Click += delegate
        {
            advShown = !advShown;
            btnAdv.Text = advShown ? "收起高级选项 ▴" : "高级选项 ▾";
            LayoutContent();
            SavePrefs();
        };
        Controls.Add(btnAdv);

        advPanel = new Panel();
        advPanel.BackColor = Color.White;
        advPanel.BorderStyle = BorderStyle.FixedSingle;
        advPanel.Visible = false;
        Controls.Add(advPanel);

        // ---- advanced options (same defaults / flags as before) ----
        chkTpc = new CheckBox();
        chkTpc.Text = "开核：同时解锁 TPC/SM（22 → 24 SM）";
        chkTpc.AutoSize = false;
        chkTpc.Size = new Size(300, 24);
        chkTpc.Location = new Point(14, 10);
        chkTpc.Font = new Font("Microsoft YaHei UI", 9f);
        chkTpc.Checked = startTpc;
        advPanel.Controls.Add(chkTpc);

        chkRebar = new CheckBox();
        chkRebar.Text = "ReBAR：8 GiB（实验性）";
        chkRebar.AutoSize = false;
        chkRebar.Size = new Size(300, 24);
        chkRebar.Location = new Point(14, 38);
        chkRebar.Font = new Font("Microsoft YaHei UI", 9f);
        chkRebar.Checked = startRebar;
        advPanel.Controls.Add(chkRebar);

        chkSign = new CheckBox();
        chkSign.Text = "Secure Boot：自签 EFI（高级）";
        chkSign.AutoSize = false;
        chkSign.Size = new Size(300, 24);
        chkSign.Location = new Point(14, 66);
        chkSign.Font = new Font("Microsoft YaHei UI", 9f);
        chkSign.Checked = startSign;
        advPanel.Controls.Add(chkSign);

        chkEfiGen3 = new CheckBox();
        chkEfiGen3.Text = "EFI Gen3 阶段（推荐）";
        chkEfiGen3.AutoSize = false;
        chkEfiGen3.Size = new Size(300, 24);
        chkEfiGen3.Location = new Point(326, 10);
        chkEfiGen3.Font = new Font("Microsoft YaHei UI", 9f);
        chkEfiGen3.Checked = startEfiGen3;
        advPanel.Controls.Add(chkEfiGen3);

        chkPower = new CheckBox();
        chkPower.Text = "Gen3 稳定性：关快速启动 + ASPM（推荐）";
        chkPower.AutoSize = false;
        chkPower.Size = new Size(400, 24);
        chkPower.Location = new Point(326, 38);
        chkPower.Font = new Font("Microsoft YaHei UI", 9f);
        chkPower.Checked = startPowerTweaks;
        advPanel.Controls.Add(chkPower);

        chkAudio = new CheckBox();
        chkAudio.Text = "音频：DP/HDMI 声音（实验性）";
        chkAudio.AutoSize = false;
        chkAudio.Size = new Size(400, 24);
        chkAudio.Location = new Point(326, 66);
        chkAudio.Font = new Font("Microsoft YaHei UI", 9f);
        chkAudio.Checked = startAudio;
        advPanel.Controls.Add(chkAudio);

        chkPowerLimit = new CheckBox();
        chkPowerLimit.Text = "功耗墙：145 W 开机保持（原厂 125 W）";
        chkPowerLimit.AutoSize = false;
        chkPowerLimit.Size = new Size(400, 24);
        chkPowerLimit.Location = new Point(14, 94);
        chkPowerLimit.Font = new Font("Microsoft YaHei UI", 9f);
        chkPowerLimit.Checked = startPowerLimit145;
        advPanel.Controls.Add(chkPowerLimit);

        // ---- status card ----
        infoBox = new TextBox();
        infoBox.Multiline = true;
        infoBox.ReadOnly = true;
        infoBox.ScrollBars = ScrollBars.Vertical;
        infoBox.WordWrap = false;
        infoBox.Font = new Font("Microsoft YaHei UI", 9f);
        infoBox.BackColor = Color.White;
        infoBox.BorderStyle = BorderStyle.FixedSingle;
        infoBox.Text = "正在读取当前状态...";
        Controls.Add(infoBox);

        // ---- log ----
        logBox = new TextBox();
        logBox.Multiline = true;
        logBox.ReadOnly = true;
        logBox.ScrollBars = ScrollBars.Both;
        logBox.WordWrap = false;
        logBox.Font = new Font("Consolas", 9f);
        logBox.BackColor = Color.White;
        logBox.BorderStyle = BorderStyle.FixedSingle;
        Controls.Add(logBox);

        // ---- primary actions ----
        btnInstall = MakeFlatButton("开始安装", 132, 40, Color.FromArgb(37, 99, 235), Color.White, Color.FromArgb(37, 99, 235));
        btnInstall.Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold);
        btnInstall.Click += delegate { StartFlow(); };
        Controls.Add(btnInstall);

        btnReboot = MakeFlatButton("立即重启", 132, 40, Color.FromArgb(22, 163, 74), Color.White, Color.FromArgb(22, 163, 74));
        btnReboot.Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold);
        btnReboot.Visible = false;
        btnReboot.Click += OnReboot;
        Controls.Add(btnReboot);

        btnLater = MakeFlatButton("稍后重启", 92, 40, Color.White, Color.FromArgb(55, 65, 81), Color.FromArgb(203, 213, 225));
        btnLater.Visible = false;
        btnLater.Click += delegate { Close(); };
        Controls.Add(btnLater);

        btnOpenLog = MakeFlatButton("打开日志", 100, 40, Color.White, Color.FromArgb(55, 65, 81), Color.FromArgb(203, 213, 225));
        btnOpenLog.Visible = false;
        btnOpenLog.Click += delegate { try { Process.Start("notepad.exe", logFile); } catch { } };
        Controls.Add(btnOpenLog);

        btnRestore = MakeFlatButton("恢复原状（卸载）", 150, 40, Color.White, Color.FromArgb(185, 28, 28), Color.FromArgb(252, 165, 165));
        btnRestore.Font = new Font("Microsoft YaHei UI", 9.5f, FontStyle.Bold);
        btnRestore.Click += delegate { StartRestore(); };
        Controls.Add(btnRestore);

        // ---- utility row ----
        btnRefresh = MakeUtil("刷新状态", 82); btnRefresh.Click += delegate { RefreshStatus(); }; Controls.Add(btnRefresh);
        btnBench = MakeUtil("跑分/自检", 90); btnBench.Click += delegate { StartBench(); }; Controls.Add(btnBench);
        btnCheckFix = MakeUtil("检查与修复", 96); btnCheckFix.Click += delegate { StartCheckFix(); }; Controls.Add(btnCheckFix);
        btnCollect = MakeUtil("收集报告", 88); btnCollect.Click += delegate { StartCollect(); }; Controls.Add(btnCollect);
        btnEmergency = MakeFlatButton("救急恢复", 88, 32, Color.White, Color.FromArgb(180, 83, 9), Color.FromArgb(252, 211, 77));
        btnEmergency.Font = new Font("Microsoft YaHei UI", 8.5f);
        btnEmergency.Click += delegate { StartEmergencyRestore(); };
        Controls.Add(btnEmergency);
        btnCleanOld = MakeFlatButton("清理旧版", 82, 32, Color.White, Color.FromArgb(55, 65, 81), Color.FromArgb(203, 213, 225));
        btnCleanOld.Font = new Font("Microsoft YaHei UI", 8.5f);
        btnCleanOld.Click += delegate { StartCleanOld(); };
        Controls.Add(btnCleanOld);
        btnGen3 = MakeUtil("切 Gen3", 68); btnGen3.Click += delegate { SwitchGen(3); }; Controls.Add(btnGen3);
        btnGen2 = MakeUtil("切 Gen2", 68); btnGen2.Click += delegate { SwitchGen(2); }; Controls.Add(btnGen2);

        // ---- events ----
        Shown += delegate
        {
            LayoutContent();
            RefreshStatus();
            if (autoRestore) StartRestore();
            else if (autoResumed || vbios != null) StartFlow();
            else
            {
                statusLabel.Text = "准备就绪：点“开始安装”，右上角“高级选项”可调整开核 / ReBAR / 自签 / EFI Gen3 / 省电 / 145 W 功耗墙。";
                statusLabel.ForeColor = Color.FromArgb(0, 90, 0);
            }
        };
        Resize += delegate { LayoutContent(); };
        tip = new ToolTip();
        tip.SetToolTip(chkTpc, "开核：22 → 24 SM（需确认，可能提高功耗/温度，个别卡不稳定）");
        tip.SetToolTip(chkRebar, "实验性 8 GiB ReBAR：需要 BIOS Above 4G Decoding 和空闲 8 GiB MMIO 窗口");
        tip.SetToolTip(chkSign, "自签 Secure Boot EFI：装好后需把 CMP30HX-SB.cer 加入 BIOS Authorized Signatures (db)");
        tip.SetToolTip(chkEfiGen3, "两级 EFI：BOOTX64.EFI（Gen3 阶段）→ DISPLAY.EFI（显示阶段）→ Windows");
        tip.SetToolTip(chkPower, "安装时关闭快速启动与 PCIe ASPM（原值保存，卸载时恢复）");
        tip.SetToolTip(chkAudio, "实验性：写入 EFI\\40HX\\AUDIO.CFG=1，由显示阶段 EFI 暴露隐藏的 HDA 音频功能并分配 BAR（30HX 未实机验证，部分板卡可能不支持）");
        tip.SetToolTip(chkPowerLimit, "145 W 功耗墙（原厂 125 W）：安装时立即应用并注册 SYSTEM 任务 CMP30HX-PowerLimit（开机 +45s 自动保持）；不勾选则恢复原厂 125 W；开核 + 145 W 发热/供电压力更大");
        tip.SetToolTip(btnAdv, "展开/收起高级选项（开核 / ReBAR / 自签 / EFI Gen3 / 省电 / 145 W 功耗墙）");
        tip.SetToolTip(btnInstall, "开始安装（首次运行可能需要联网下载工具链）");
        tip.SetToolTip(btnRestore, "恢复原状：移除 EFI、任务、注册表 profile，并还原省电与功率设置");
        tip.SetToolTip(btnRefresh, "重新读取状态（status_summary.ps1 -Compact）");
        tip.SetToolTip(btnBench, "运行 verify_display.ps1 + bench_gpu.py（也可以命令行 bench_gpu.py --stress 60 烤机）");
        tip.SetToolTip(btnCheckFix, "运行 Check-And-Fix：自动修复 + 生成桌面诊断报告");
        tip.SetToolTip(btnCollect, "把桌面报告与日志打包成桌面 CMP30HX-报告包-*.zip");
        tip.SetToolTip(btnEmergency, "救急恢复：不依赖 EFI / 驱动 / Python 的应急回滚（WinRE 也可用）");
        tip.SetToolTip(btnCleanOld, "清理旧版 / 其它 30HX 工具残留：卸载旧安装 + 备份并清理 rommel / CMP30HXUnlocker / Gen2 等残留");
        tip.SetToolTip(btnGen3, "把 PCIe 目标设为 Gen3（失败自动回退 Gen2）");
        tip.SetToolTip(btnGen2, "把 PCIe 目标设为 Gen2（从 Gen3 降级需重启生效）");
        tip.SetToolTip(btnAbout, "关于 / 版本 / 帮助");
        tip.SetToolTip(btnUpdate, "检查 GitHub 最新 Release");
        FormClosing += delegate(object s, FormClosingEventArgs e)
        {
            if (running)
            {
                e.Cancel = true;
                statusLabel.Text = "正在操作，请等待完成（不要关闭窗口）...";
            }
            else { SavePrefs(); }
        };
    }

    static Button MakeFlatButton(string text, int w, int h, Color back, Color fore, Color border)
    {
        Button b = new Button();
        b.Text = text;
        b.Size = new Size(w, h);
        b.FlatStyle = FlatStyle.Flat;
        b.FlatAppearance.BorderSize = 1;
        b.FlatAppearance.BorderColor = border;
        b.BackColor = back;
        b.ForeColor = fore;
        b.Font = new Font("Microsoft YaHei UI", 9f);
        b.Cursor = Cursors.Hand;
        b.UseVisualStyleBackColor = false;
        return b;
    }

    static Button MakeUtil(string text, int w)
    {
        Button b = MakeFlatButton(text, w, 32, Color.White, Color.FromArgb(55, 65, 81), Color.FromArgb(203, 213, 225));
        b.Font = new Font("Microsoft YaHei UI", 8.5f);
        return b;
    }

    static string PrefsPath()
    {
        return @"C:\ProgramData\cmp-display\gui-prefs.ini";
    }

    void LoadPrefs()
    {
        try
        {
            string p = PrefsPath();
            if (!File.Exists(p)) return;
            foreach (string raw in File.ReadAllLines(p))
            {
                string ln = raw.Trim();
                if (ln.Length == 0 || ln.StartsWith("#")) continue;
                string[] kv = ln.Split(new char[] { '=' }, 2);
                if (kv.Length != 2) continue;
                string k = kv[0].Trim().ToLowerInvariant();
                string v = kv[1].Trim();
                bool b = (v == "1" || v.ToLowerInvariant() == "true");
                if (k == "adv") advShown = b;
                else if (k == "tpc") startTpc = b;
                else if (k == "rebar") startRebar = b;
                else if (k == "audio") startAudio = b;
                else if (k == "sign") startSign = b;
                else if (k == "efigen3") startEfiGen3 = b;
                else if (k == "power") startPowerTweaks = b;
                else if (k == "power145") startPowerLimit145 = b;
            }
        }
        catch { }
    }

    void SavePrefs()
    {
        try
        {
            string dir = @"C:\ProgramData\cmp-display";
            Directory.CreateDirectory(dir);
            StringBuilder sb = new StringBuilder();
            sb.AppendLine("# CMP30HX-Setup GUI preferences (auto-saved; CLI flags override for that run)");
            sb.AppendLine("adv=" + (advShown ? "1" : "0"));
            sb.AppendLine("tpc=" + (chkTpc.Checked ? "1" : "0"));
            sb.AppendLine("rebar=" + (chkRebar.Checked ? "1" : "0"));
            sb.AppendLine("audio=" + (chkAudio.Checked ? "1" : "0"));
            sb.AppendLine("sign=" + (chkSign.Checked ? "1" : "0"));
            sb.AppendLine("efigen3=" + (chkEfiGen3.Checked ? "1" : "0"));
            sb.AppendLine("power=" + (chkPower.Checked ? "1" : "0"));
            sb.AppendLine("power145=" + (chkPowerLimit.Checked ? "1" : "0"));
            File.WriteAllText(PrefsPath(), sb.ToString(), new UTF8Encoding(false));
        }
        catch { }
    }

    void OpenLogSafe()
    {
        try { if (!string.IsNullOrEmpty(logFile) && File.Exists(logFile)) Process.Start("notepad.exe", logFile); } catch { }
    }

    void ShowAbout()
    {
        string text =
            "30HX 解锁工具 — CMP 30HX 显示解锁 + PCIe Gen3 一键安装 / 恢复\r\n" +
            "安装器 " + GuiVersion + "  ·  发布 " + ReleaseTag + "\r\n\r\n" +
            "仓库 / Releases：\r\nhttps://github.com/wen111222333/cmp30hx-display-unlock\r\n\r\n" +
            "要点：\r\n" +
            "• 个人测试用，可能有 bug，可能存在解锁失败、无法进系统等问题；使用前请准备好系统恢复工具（核显/第二显卡、Windows 安装盘或 WinRE/恢复 U 盘、VBIOS 备份、Emergency-Restore.cmd）。\r\n" +
            "• 不刷写 VBIOS / 熔丝、不改驱动文件；显示解锁需要修改版（魔改）驱动（建议 RainCandy 621.72，其它修改版也可以），官方原签驱动未跑通。\r\n" +
            "• 开核 / ReBAR / 自签 EFI / EFI Gen3 阶段 / Gen3 稳定性 / 145 W 功耗墙收在“高级选项”里，默认使用推荐配置（功耗墙默认原厂 125 W）。\r\n" +
            "• 命令行：CMP30HX-Setup.exe --status | --self-test | --collect | --clean-old | --uninstall [--yes] | --resume\r\n" +
            "• 救急恢复：窗口“救急恢复”按钮，或根目录 Emergency-Restore.cmd（WinRE 可用）。\r\n" +
            "• 文档：README.md / README.en.md / docs/NOFLR.md / CHANGELOG.md\r\n\r\n" +
            "GPL-2.0；第三方组件见 THIRD_PARTY_NOTICES.md。转载或二次打包请注明来源。";
        MessageBox.Show(this, text, "关于 30HX 解锁工具", MessageBoxButtons.OK, MessageBoxIcon.Information);
    }

    void CheckForUpdates()
    {
        try
        {
            Cursor = Cursors.WaitCursor;
            ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072; // TLS 1.2
            HttpWebRequest req = (HttpWebRequest)WebRequest.Create("https://api.github.com/repos/wen111222333/cmp30hx-display-unlock/releases/latest");
            req.UserAgent = "CMP30HX-Setup/" + GuiVersion;
            req.Timeout = 8000;
            req.ReadWriteTimeout = 8000;
            string body;
            using (WebResponse resp = req.GetResponse())
            using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
            {
                body = sr.ReadToEnd();
            }
            System.Text.RegularExpressions.Match mt = System.Text.RegularExpressions.Regex.Match(body, "\"tag_name\"\\s*:\\s*\"([^\"]+)\"");
            System.Text.RegularExpressions.Match mu = System.Text.RegularExpressions.Regex.Match(body, "\"html_url\"\\s*:\\s*\"([^\"]+)\"");
            string latest = mt.Success ? mt.Groups[1].Value : "(unknown)";
            string url = mu.Success ? mu.Groups[1].Value : "https://github.com/wen111222333/cmp30hx-display-unlock/releases/latest";
            Cursor = Cursors.Default;
            if (latest == ReleaseTag)
                MessageBox.Show(this, "已是最新发布：" + latest + "（安装器 " + GuiVersion + "）。", "检查更新", MessageBoxButtons.OK, MessageBoxIcon.Information);
            else
            {
                DialogResult r = MessageBox.Show(this, "发现新版本：" + latest + "（当前 " + ReleaseTag + "）。\r\n\r\n打开 Release 页面？\r\n" + url, "检查更新", MessageBoxButtons.YesNo, MessageBoxIcon.Information);
                if (r == DialogResult.Yes) { try { Process.Start(url); } catch { } }
            }
        }
        catch (Exception ex)
        {
            Cursor = Cursors.Default;
            MessageBox.Show(this, "检查更新失败（网络不可用或 GitHub 无法访问）：\r\n" + ex.Message, "检查更新", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    void LayoutContent()
    {
        if (infoBox == null || logBox == null) return;
        int W = Math.Max(820, ClientSize.Width);
        int H = Math.Max(600, ClientSize.Height);
        if (btnAdv != null) btnAdv.Location = new Point(W - 20 - btnAdv.Width, 76);
        if (statusLabel != null) statusLabel.Width = W - 40 - 124;
        if (progBar != null) { progBar.Location = new Point(20, 104); progBar.Size = new Size(W - 40, 6); }
        int y = 116;
        if (advPanel != null)
        {
            advPanel.Visible = advShown;
            if (advShown)
            {
                advPanel.Location = new Point(20, 116);
                advPanel.Size = new Size(W - 40, 128);
                y = 254;
            }
        }
        infoBox.Location = new Point(20, y);
        infoBox.Size = new Size(W - 40, 96);
        int utilY = H - 134;
        int logY = y + 104;
        int logH = Math.Max(60, utilY - 12 - logY);
        logBox.Location = new Point(20, logY);
        logBox.Size = new Size(W - 40, logH);
        int x = 20;
        foreach (Button b in new Button[] { btnRefresh, btnBench, btnCheckFix, btnCollect, btnEmergency, btnCleanOld, btnGen3, btnGen2 })
        {
            if (b == null) continue;
            b.Location = new Point(x, utilY);
            x += b.Width + 8;
        }
        int bottomY = H - 88;
        if (btnInstall != null) btnInstall.Location = new Point(20, bottomY);
        if (btnReboot != null) btnReboot.Location = new Point(20, bottomY);
        if (btnLater != null) btnLater.Location = new Point(20 + 132 + 10, bottomY);
        if (btnOpenLog != null) btnOpenLog.Location = new Point(20 + 132 + 10 + 92 + 10, bottomY);
        if (btnRestore != null) btnRestore.Location = new Point(W - 20 - btnRestore.Width, bottomY);
    }

    void AppendLog(string line)
    {
        if (logBox.TextLength > 400000) logBox.Text = logBox.Text.Substring(200000);
        logBox.AppendText(line + "\r\n");
        try { if (logWriter != null) { logWriter.WriteLine(line); logWriter.Flush(); } } catch { }
        if (running && opMode == "install" && progBar != null && progBar.Visible && !progIsMarquee && line != null)
        {
            try
            {
                System.Text.RegularExpressions.Match m = System.Text.RegularExpressions.Regex.Match(line, "===\\s*(\\d+)(b?)/6\\b");
                if (m.Success)
                {
                    int n = int.Parse(m.Groups[1].Value);
                    int v;
                    if (m.Groups[2].Value == "b") v = 12;
                    else if (n <= 0) v = 6;
                    else v = 10 + n * 12; // 1/6 -> 22 ... 6/6 -> 82
                    SetProgDeterminate(v);
                }
                else if (line.Contains("VBIOS override built")) SetProgDeterminate(40);
                else if (line.Contains("EFI built")) SetProgDeterminate(80);
                else if (line.Contains("scheduled task registered: CMP30HX-DisplayBootNext")) SetProgDeterminate(92);
            }
            catch { }
        }
    }

    void SetProgMarquee()
    {
        if (progBar == null) return;
        progIsMarquee = true;
        progBar.Style = ProgressBarStyle.Marquee;
        progBar.MarqueeAnimationSpeed = 28;
        progBar.Visible = true;
    }

    void SetProgDeterminate(int value)
    {
        if (progBar == null) return;
        progIsMarquee = false;
        progBar.Style = ProgressBarStyle.Continuous;
        if (value < 0) value = 0;
        if (value > 100) value = 100;
        progBar.Value = value;
        progBar.Visible = true;
    }

    void HideProg()
    {
        if (progBar == null) return;
        progBar.Visible = false;
        progIsMarquee = false;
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

        SavePrefs();
        SetProgDeterminate(3);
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
        AppendLog("HDA 音频 (实验性): " + (chkAudio.Checked ? "ON（EFI\\40HX\\AUDIO.CFG=1，暴露隐藏 HDA 音频功能；30HX 未实机验证）" : "OFF（默认）"));
        AppendLog("Secure Boot 自签 EFI: " + (chkSign.Checked ? "ON（装好后需把 CMP30HX-SB.cer 加入 BIOS Authorized Signatures (db)）" : "OFF（默认，EFI 未签名，Secure Boot 需关闭）"));
        AppendLog("EFI Gen3 阶段: " + (chkEfiGen3.Checked ? "ON（BOOTX64.EFI = Gen3 阶段 -> DISPLAY.EFI = 显示阶段 -> Windows）" : "OFF（只用 Windows 任务设 Gen3）"));
        AppendLog("Gen3 稳定性: " + (chkPower.Checked ? "ON（关闭快速启动 + PCIe ASPM；原值保存到 power-before-unlock.json，卸载时恢复）" : "OFF（不改快速启动 / PCIe ASPM）"));
        AppendLog("功耗墙 145 W (开机保持): " + (chkPowerLimit.Checked ? "ON（安装时 nvidia-smi -pl 145 + SYSTEM 任务 CMP30HX-PowerLimit；原厂 125 W）" : "OFF（恢复/保持原厂 125 W）"));
        AppendLog("日志 : " + logFile);
        AppendLog("");

        string tpcArg = chkTpc.Checked ? " -TpcUnlock" : " -NoTpcUnlock";
        string rebarArg = chkRebar.Checked ? " -Rebar" : " -NoRebar";
        string audioArg = chkAudio.Checked ? " -Audio" : " -NoAudio";
        string signArg = chkSign.Checked ? " -SignEfi" : " -NoSignEfi";
        string efiGen3Arg = chkEfiGen3.Checked ? "" : " -NoEfiGen3";
        string powerArg = chkPower.Checked ? "" : " -NoPowerTweaks";
        string powerLimitArg = chkPowerLimit.Checked ? " -PowerLimit145" : " -NoPowerLimit145";
        string extraArgs;
        if (autoDump)
        {
            // One-shot dump: the script builds VBIOSDUMP.EFI, arms BootNext and
            // registers a one-shot AtLogon task that relaunches this exe with --resume.
            // Carry the 开核 choice over to the resumed run with --no-tpc.
            string resumeArgs = "--resume" + (chkTpc.Checked ? " --tpc" : " --no-tpc") + (chkRebar.Checked ? " --rebar" : " --no-rebar") + (chkAudio.Checked ? " --audio" : " --no-audio") + (chkSign.Checked ? " --sign-efi" : " --no-sign-efi") + (chkEfiGen3.Checked ? " --efi-gen3" : " --no-efi-gen3") + (chkPower.Checked ? " --power-tweaks" : " --no-power-tweaks") + (chkPowerLimit.Checked ? " --power145" : " --no-power145");
            extraArgs = " -AutoDump -ResumeExe '" + Application.ExecutablePath.Replace("'", "''") +
                        "' -ResumeArgs '" + resumeArgs + "'" + tpcArg + rebarArg + audioArg + signArg + efiGen3Arg + powerArg + powerLimitArg;
        }
        else
        {
            extraArgs = " -StockVbios '" + vbios.Replace("'", "''") + "'" + tpcArg + rebarArg + audioArg + signArg + efiGen3Arg + powerArg + powerLimitArg;
        }
        string psCmd = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" +
                       builder.Replace("'", "''") + "'" + extraArgs;

        restoring = false;
        btnInstall.Enabled = false;
        btnRestore.Enabled = false;
        btnRefresh.Enabled = false;
        btnBench.Enabled = false;
        btnCheckFix.Enabled = false;
        btnGen3.Enabled = false;
        btnGen2.Enabled = false;
        btnCollect.Enabled = false;
        btnEmergency.Enabled = false;
        btnCleanOld.Enabled = false;
        btnReboot.Visible = false;
        btnLater.Visible = false;
        btnOpenLog.Visible = false;
        StartProcess(psCmd, "install");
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
        SetProgMarquee();
        btnInstall.Enabled = false;
        btnRestore.Enabled = false;
        btnRefresh.Enabled = false;
        btnBench.Enabled = false;
        btnCheckFix.Enabled = false;
        btnGen3.Enabled = false;
        btnGen2.Enabled = false;
        btnCollect.Enabled = false;
        btnEmergency.Enabled = false;
        btnCleanOld.Enabled = false;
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
        StartProcess(psCmd, "restore");
    }

    string FindInstalledOrRepo(string repoRel, string installedName)
    {
        string p = FindScript(repoRel);
        if (p != null) return p;
        p = Path.Combine(@"C:\ProgramData\cmp-display", installedName);
        if (File.Exists(p)) return p;
        return null;
    }

    void RefreshStatus()
    {
        if (statusQuerying) return;
        string sp = FindInstalledOrRepo(@"scripts\status_summary.ps1", "status_summary.ps1");
        if (sp == null) { infoBox.Text = "状态读取: 找不到 status_summary.ps1（请先安装，或把 CMP30HX-Setup.exe 放在仓库根目录）。"; return; }
        statusQuerying = true;
        if (!running) SetProgMarquee();
        Thread th = new Thread(delegate()
        {
            string text;
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = "powershell.exe";
                psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -Command \"[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" + sp.Replace("'", "''") + "' -Compact\"";
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
                psi.StandardOutputEncoding = Encoding.UTF8;
                psi.StandardErrorEncoding = Encoding.UTF8;
                using (Process p = Process.Start(psi))
                {
                    string o = p.StandardOutput.ReadToEnd();
                    p.WaitForExit(15000);
                    if (string.IsNullOrEmpty(o) || o.Trim().Length == 0) o = "状态读取: 没有输出（脚本执行失败）。";
                    text = o.Trim();
                }
            }
            catch (Exception ex)
            {
                text = "状态读取失败: " + ex.Message;
            }
            try
            {
                BeginInvoke(new Action(delegate
                {
                    infoBox.Text = text;
                    statusQuerying = false;
                    if (!running && progIsMarquee) HideProg();
                }));
            }
            catch { statusQuerying = false; }
        });
        th.IsBackground = true;
        th.Start();
    }

    void StartBench()
    {
        if (running) return;
        string bench = FindInstalledOrRepo(@"scripts\bench_gpu.py", "bench_gpu.py");
        if (bench == null) { MessageBox.Show(this, "找不到 bench_gpu.py（请先安装，或把安装器放在仓库根目录）。", Text, MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
        string verify = FindInstalledOrRepo(@"scripts\verify_display.ps1", "verify_display.ps1");
        string psCmd = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; ";
        if (verify != null) psCmd += "& '" + verify.Replace("'", "''") + "'; ";
        psCmd += "$py = 'python'; $pf = 'C:\\ProgramData\\cmp-display\\python-path.txt'; if (Test-Path -LiteralPath $pf) { $x = ((Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Select-Object -First 1) + '').Trim(); if ($x -and (Test-Path -LiteralPath $x)) { $py = $x } }; & $py '" + bench.Replace("'", "''") + "'";
        StartUtility("bench", psCmd, "正在跑分 / 自检（verify_display + bench_gpu）...");
    }

    void StartCheckFix()
    {
        if (running) return;
        string cf = FindInstalledOrRepo(@"scripts\check_and_fix.ps1", "check_and_fix.ps1");
        if (cf == null) { MessageBox.Show(this, "找不到 check_and_fix.ps1（请先安装，或把安装器放在仓库根目录）。", Text, MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
        StartUtility("checkfix", "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" + cf.Replace("'", "''") + "'", "正在检查与修复（报告会生成到桌面）...");
    }

    void SwitchGen(int gen)
    {
        if (running) return;
        string sp = FindInstalledOrRepo(@"scripts\set_pcie_gen.ps1", "set_pcie_gen.ps1");
        if (sp == null) { MessageBox.Show(this, "找不到 set_pcie_gen.ps1（请先安装）。", Text, MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
        if (gen == 2)
        {
            DialogResult r = MessageBox.Show(this,
                "切到 Gen2（PCIe 2.0 x16，约 6 GB/s）会把开机任务目标改成 Gen2；从 Gen3 在线降级需要重启才生效。继续？",
                "切换到 Gen2", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2);
            if (r != DialogResult.Yes) return;
        }
        StartUtility(gen == 2 ? "gen2" : "gen3",
            "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" + sp.Replace("'", "''") + "' -Gen " + gen,
            gen == 2 ? "正在切换 PCIe 目标到 Gen2..." : "正在切换 PCIe 目标到 Gen3（失败自动回退 Gen2）...");
    }

    void StartCollect()
    {
        if (running) return;
        string sp = FindInstalledOrRepo(@"scripts\collect_reports.ps1", "collect_reports.ps1");
        if (sp == null) { MessageBox.Show(this, "找不到 collect_reports.ps1（请先安装，或把安装器放在仓库根目录）。", Text, MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
        StartUtility("collect", "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" + sp.Replace("'", "''") + "'", "正在收集报告和日志（打包到桌面 CMP30HX-报告包-*.zip）...");
    }

    void StartEmergencyRestore()
    {
        if (running) return;
        string sp = FindInstalledOrRepo(@"scripts\emergency_restore.ps1", "emergency_restore.ps1");
        if (sp == null) { MessageBox.Show(this, "找不到 emergency_restore.ps1（请先安装，或把安装器放在仓库根目录）。", Text, MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
        DialogResult r = MessageBox.Show(this,
            "救急恢复（不依赖 EFI / 驱动 / Python）将立即：\r\n\r\n" +
            "  • 删除计划任务 CMP30HX-DisplayBootNext / CMP30HX-Gen3Speed 等\r\n" +
            "  • 移除 ESP 上的解锁 EFI（BOOTX64.EFI / DISPLAY.EFI）和 TPC/REBAR/GEN3.CFG\r\n" +
            "  • 清 BootNext / 移除 CMP30HX NOFLR Display 固件启动项\r\n" +
            "  • 还原显卡注册表显示 profile 备份（reg-before-display.reg）\r\n" +
            "  • 还原快速启动 / PCIe ASPM 原值（power-before-unlock.json）\r\n\r\n" +
            "保留 VBIOS 备份 vbios.rom。重启后回到未解锁状态。继续？",
            "救急恢复（应急回滚）", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2);
        if (r != DialogResult.Yes) return;
        StartUtility("emergency", "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" + sp.Replace("'", "''") + "'", "正在救急恢复（移除 EFI/任务/启动项并还原注册表与省电设置）...");
    }

    void StartCleanOld()
    {
        if (running) return;
        string sp = FindInstalledOrRepo(@"scripts\clean_old_tools.ps1", "clean_old_tools.ps1");
        if (sp == null) { MessageBox.Show(this, "找不到 clean_old_tools.ps1（请先安装，或把安装器放在仓库根目录）。", Text, MessageBoxButtons.OK, MessageBoxIcon.Information); return; }
        DialogResult r = MessageBox.Show(this,
            "清理旧版 / 其它 30HX 工具残留将：\r\n\r\n" +
            "  • 卸载本工具当前/旧版安装（EFI、启动项、计划任务、注册表 profile，恢复省电/功率设置）\r\n" +
            "  • 备份并移除其它 30HX 解锁工具的计划任务（rommel / CMP30HXUnlocker / Gen2 AIO / Asus UnlockTool 等）\r\n" +
            "  • 备份并移除残留固件启动项和 ESP 目录（\\EFI\\30HX、\\EFI\\40HX、\\EFI\\CMP30HX* 等）\r\n" +
            "  • 备份并移走其它工具在 C:\\ProgramData 下的目录（如 CMP30HXUnlocker）\r\n" +
            "  • 纠正旧 Gen2 残留的 RMPcieLinkSpeed=0x80000009 → 5\r\n\r\n" +
            "移除前会先备份到 C:\\ProgramData\\cmp-display\\work\\backup\\old-tools-*；VBIOS 备份保留。\r\n清理后需要重新安装本工具。继续？",
            "清理旧版 / 其它工具残留", MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2);
        if (r != DialogResult.Yes) return;
        StartUtility("cleanold", "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" + sp.Replace("'", "''") + "'", "正在清理旧版与其它工具残留（先备份再移除）...");
    }

    void StartUtility(string mode, string psCmd, string statusText)
    {
        if (running) return;
        string work = @"C:\ProgramData\cmp-display\work";
        try { Directory.CreateDirectory(work); } catch { }
        try { if (logWriter != null) { logWriter.Close(); logWriter = null; } } catch { }
        logFile = Path.Combine(work, "setup-gui-" + mode + "-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".log");
        try { logWriter = new StreamWriter(logFile, false, new UTF8Encoding(false)); } catch { logWriter = null; }
        btnInstall.Enabled = false;
        btnRestore.Enabled = false;
        btnRefresh.Enabled = false;
        btnBench.Enabled = false;
        btnCheckFix.Enabled = false;
        btnGen3.Enabled = false;
        btnGen2.Enabled = false;
        btnCollect.Enabled = false;
        btnEmergency.Enabled = false;
        btnCleanOld.Enabled = false;
        SetProgMarquee();
        statusLabel.Text = statusText;
        statusLabel.ForeColor = Color.FromArgb(0, 70, 160);
        AppendLog("");
        AppendLog("== " + statusText + "  " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
        AppendLog("日志 : " + logFile);
        AppendLog("");
        StartProcess(psCmd, mode);
    }

    void StartProcess(string psCmd, string mode)
    {
        opMode = mode;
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
        btnRefresh.Enabled = true;
        btnBench.Enabled = true;
        btnCheckFix.Enabled = true;
        btnGen3.Enabled = true;
        btnGen2.Enabled = true;
        btnCollect.Enabled = true;
        btnEmergency.Enabled = true;
        btnCleanOld.Enabled = true;
        if (opMode == "bench" || opMode == "checkfix" || opMode == "gen2" || opMode == "gen3" || opMode == "collect" || opMode == "emergency" || opMode == "cleanold")
        {
            if (exitCode == 0) SetProgDeterminate(100); else HideProg();
            if (opMode == "emergency" && exitCode == 0)
            {
                statusLabel.Text = "救急恢复完成！重启后回到未解锁状态（VBIOS 备份保留）。";
                statusLabel.ForeColor = Color.FromArgb(0, 120, 0);
                AppendLog("");
                AppendLog("========== EMERGENCY RESTORE COMPLETE ==========");
                btnOpenLog.Visible = true;
                btnLater.Text = "稍后重启";
                btnLater.Visible = true;
                btnReboot.Visible = true;
                btnInstall.Visible = false;
                btnReboot.Focus();
                try { if (logWriter != null) { logWriter.Close(); logWriter = null; } } catch { }
                RefreshStatus();
                return;
            }
            btnReboot.Visible = false;
            btnLater.Visible = false;
            btnInstall.Visible = true;
            if (exitCode == 0)
            {
                if (opMode == "bench") { statusLabel.Text = "跑分 / 自检完成（结果见日志与上方状态）。"; }
                else if (opMode == "checkfix") { statusLabel.Text = "检查与修复完成：报告已生成到桌面（CMP30HX-检查与修复-*.txt / 诊断报告-*.txt）。"; }
                else if (opMode == "gen2") { statusLabel.Text = "已切换 PCIe 目标到 Gen2（从 Gen3 降级需重启生效）。"; }
                else if (opMode == "collect") { statusLabel.Text = "报告包已生成到桌面（CMP30HX-报告包-*.zip），发给作者即可。"; }
                else if (opMode == "cleanold") { statusLabel.Text = "清理完成：旧版安装与其它工具残留已清理（备份在 work\\backup\\old-tools-*），现在可以重新安装。"; }
                else { statusLabel.Text = "已切换 PCIe 目标到 Gen3（失败自动回退 Gen2）。"; }
                statusLabel.ForeColor = Color.FromArgb(0, 120, 0);
            }
            else
            {
                statusLabel.Text = "操作未完全成功 (exit " + exitCode + ")，请查看日志。";
                statusLabel.ForeColor = Color.Firebrick;
                OpenLogSafe();
            }
            AppendLog("");
            AppendLog("========== " + opMode.ToUpperInvariant() + " DONE (exit " + exitCode + ") ==========");
            btnOpenLog.Visible = true;
            btnLater.Text = "关闭";
            btnLater.Visible = true;
            try { if (logWriter != null) { logWriter.Close(); logWriter = null; } } catch { }
            RefreshStatus();
            return;
        }
        // 开始安装 takes the same bottom-left slot as 立即重启: hide it whenever
        // 立即重启 is shown, show it again on failure / after restore.
        btnInstall.Visible = !((restoring && exitCode == 0) || (!restoring && (exitCode == 0 || exitCode == 42)));
        if (restoring && exitCode == 0)
        {
            SetProgDeterminate(100);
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
            HideProg();
            statusLabel.Text = "恢复失败 (exit " + exitCode + ")，请查看日志。";
            OpenLogSafe();
            statusLabel.ForeColor = Color.Firebrick;
            AppendLog("");
            AppendLog("========== RESTORE FAILED (exit " + exitCode + ") ==========");
            btnOpenLog.Visible = true;
            btnLater.Text = "关闭";
            btnLater.Visible = true;
        }
        else if (exitCode == 42)
        {
            HideProg();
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
            SetProgDeterminate(100);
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
            HideProg();
            statusLabel.Text = "安装失败 (exit " + exitCode + ")，请查看日志。";
            statusLabel.ForeColor = Color.Firebrick;
            AppendLog("");
            AppendLog("========== INSTALL FAILED (exit " + exitCode + ") ==========");
            OpenLogSafe();
            AppendLog("常见原因：没有联网（Git/Python3/Rust 工具链会自动下载，需要网络）、VBIOS 不是 CMP 30HX，或该 VBIOS 布局暂不支持（看上面日志里的锚点提示，例如 TMDS/DP table not found）。");
            btnOpenLog.Visible = true;
            btnLater.Text = "关闭";
            btnLater.Visible = true;
        }
        try { if (logWriter != null) { logWriter.Close(); logWriter = null; } } catch { }
        RefreshStatus();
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
