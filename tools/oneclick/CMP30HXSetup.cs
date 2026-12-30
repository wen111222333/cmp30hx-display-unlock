// CMP 30HX display unlock - "double-click and go" GUI installer.
//
// Put CMP30HX-Setup.exe in the repository root (next to OneClick-Install.cmd).
// Double-click it: UAC prompt (manifest requireAdministrator) -> it looks for a
// stock CMP 30HX VBIOS dump (*30hx*.rom / *90.16.58*.rom) next to the exe,
// in the user's Desktop / Documents / Downloads; if none or several are found
// it shows a file dialog.  It then runs scripts\build_and_install.ps1 with
// output streamed into the window, and finally offers "Reboot now" /
// "Reboot later" (or shows the failure log path).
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
    Button btnReboot;
    Button btnLater;
    Button btnOpenLog;
    string repoDir;
    string vbios;
    string logFile;
    Process proc;
    bool running;
    int exitCode = -1;
    StreamWriter logWriter;

    public MainForm(string[] args)
    {
        repoDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
        if (args != null && args.Length > 0 && File.Exists(args[0])) vbios = args[0];

        Text = "CMP 30HX 显示解锁 一键安装";
        ClientSize = new Size(820, 560);
        StartPosition = FormStartPosition.CenterScreen;
        MinimumSize = new Size(700, 460);
        BackColor = Color.White;
        Font = new Font("Microsoft YaHei UI", 9.5f);
        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

        Label title = new Label();
        title.Text = "CMP 30HX (TU116) 显示解锁 + PCIe Gen3 一键安装";
        title.Font = new Font("Microsoft YaHei UI", 14f, FontStyle.Bold);
        title.AutoSize = true;
        title.Location = new Point(18, 14);
        Controls.Add(title);

        Label sub = new Label();
        sub.Text = "不改 BIOS、不写熔丝。程序会自动选择原厂 VBIOS（GPU-Z 的 Save BIOS 得到的 .rom），构建 EFI 并安装。";
        sub.AutoSize = true;
        sub.ForeColor = Color.DimGray;
        sub.Location = new Point(20, 48);
        Controls.Add(sub);

        statusLabel = new Label();
        statusLabel.Text = "准备中...";
        statusLabel.Font = new Font("Microsoft YaHei UI", 10.5f, FontStyle.Bold);
        statusLabel.AutoSize = true;
        statusLabel.Location = new Point(20, 78);
        statusLabel.ForeColor = Color.FromArgb(0, 90, 0);
        Controls.Add(statusLabel);

        logBox = new TextBox();
        logBox.Multiline = true;
        logBox.ReadOnly = true;
        logBox.ScrollBars = ScrollBars.Both;
        logBox.WordWrap = false;
        logBox.Font = new Font("Consolas", 9f);
        logBox.BackColor = Color.FromArgb(250, 250, 250);
        logBox.Location = new Point(20, 108);
        logBox.Size = new Size(780, 380);
        logBox.Anchor = AnchorStyles.Top | AnchorStyles.Bottom | AnchorStyles.Left | AnchorStyles.Right;
        Controls.Add(logBox);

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

        Shown += delegate { StartFlow(); };
        FormClosing += delegate(object s, FormClosingEventArgs e)
        {
            if (running)
            {
                e.Cancel = true;
                statusLabel.Text = "正在安装，请等待完成（不要关闭窗口）...";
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
        if (vbios == null || !File.Exists(vbios))
        {
            using (OpenFileDialog dlg = new OpenFileDialog())
            {
                dlg.Title = "选择你的 CMP 30HX 原厂 VBIOS（GPU-Z 点 Save BIOS 保存的 .rom）";
                dlg.Filter = "VBIOS dump (*.rom;*.bin)|*.rom;*.bin|All files (*.*)|*.*";
                string profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                string dl = Path.Combine(profile, "Downloads");
                dlg.InitialDirectory = Directory.Exists(dl) ? dl : profile;
                if (dlg.ShowDialog(this) != DialogResult.OK)
                {
                    statusLabel.Text = "已取消（没有选择 VBIOS）";
                    statusLabel.ForeColor = Color.DimGray;
                    return;
                }
                vbios = dlg.FileName;
            }
        }
        if (!File.Exists(vbios))
        {
            statusLabel.Text = "VBIOS 文件不存在";
            statusLabel.ForeColor = Color.Firebrick;
            return;
        }

        string work = @"C:\ProgramData\cmp-display\work";
        try { Directory.CreateDirectory(work); } catch { }
        logFile = Path.Combine(work, "setup-gui-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".log");
        try { logWriter = new StreamWriter(logFile, false, new UTF8Encoding(false)); } catch { logWriter = null; }

        statusLabel.Text = "正在构建并安装，请稍候（首次可能需要几分钟下载工具链）...";
        statusLabel.ForeColor = Color.FromArgb(0, 70, 160);
        AppendLog("CMP 30HX 一键安装  " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
        AppendLog("VBIOS: " + vbios);
        AppendLog("日志 : " + logFile);
        AppendLog("");

        string psCmd = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" +
                       builder.Replace("'", "''") + "' -StockVbios '" + vbios.Replace("'", "''") + "'";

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
        try { if (logWriter != null) { logWriter.Close(); logWriter = null; } } catch { }
        if (exitCode == 0)
        {
            statusLabel.Text = "安装完成！重启后生效：显示解锁（DP）+ PCIe Gen3 x16。";
            statusLabel.ForeColor = Color.FromArgb(0, 120, 0);
            AppendLog("");
            AppendLog("========== INSTALL COMPLETE ==========");
            AppendLog("重启后可用以下命令自检：");
            AppendLog("  powershell -ExecutionPolicy Bypass -File C:\\ProgramData\\cmp-display\\verify_display.ps1");
            btnOpenLog.Visible = true;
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
            AppendLog("常见原因：没有联网（Git/Python3/Rust 工具链会自动下载，需要网络）、VBIOS 不是 CMP 30HX 90.16.58.00.21。");
            btnOpenLog.Visible = true;
            btnLater.Text = "关闭";
            btnLater.Visible = true;
        }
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
