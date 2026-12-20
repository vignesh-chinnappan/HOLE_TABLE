using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Windows.Forms;

// TPOS-Builder.exe: one portable file. It carries the whole TPOS builder package inside itself,
// unpacks it once to %LOCALAPPDATA%\TPOS-Builder\<id>, and opens the builder window.
// Generated DLLs go to a "TPOS-Output" folder next to this .exe.
static class Launcher
{
    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            byte[] payload;
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
            {
                if (s == null) throw new InvalidOperationException("The embedded package is missing.");
                payload = new byte[s.Length];
                int read = 0;
                while (read < payload.Length) { int n = s.Read(payload, read, payload.Length - read); if (n <= 0) break; read += n; }
            }
            string id;
            using (MD5 md5 = MD5.Create()) id = BitConverter.ToString(md5.ComputeHash(payload)).Replace("-", "").Substring(0, 12).ToLowerInvariant();
            string root = Path.Combine(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "TPOS-Builder"), id);
            string marker = Path.Combine(root, ".extracted");
            if (!File.Exists(marker))
            {
                if (Directory.Exists(root)) Directory.Delete(root, true);
                Directory.CreateDirectory(root);
                string temp = Path.Combine(root, "payload.zip");
                File.WriteAllBytes(temp, payload);
                ZipFile.ExtractToDirectory(temp, root);
                File.Delete(temp);
                File.WriteAllText(marker, "ok");
            }
            string package = Path.Combine(root, "TPOSBuildFromInstalledCAD");
            if (!Directory.Exists(package)) package = root;
            string ui = Path.Combine(package, "TPOSBuilderUI.ps1");
            if (!File.Exists(ui)) throw new FileNotFoundException("Unpacked package is incomplete: " + ui);

            string exeDir = AppDomain.CurrentDomain.BaseDirectory;
            string output = Path.Combine(exeDir, "TPOS-Output");
            // Always use 64-bit PowerShell on 64-bit Windows so Program Files and the registry are not redirected.
            string windir = Environment.GetEnvironmentVariable("SystemRoot") ?? @"C:\Windows";
            string sysDir = (Environment.Is64BitOperatingSystem && !Environment.Is64BitProcess) ? Path.Combine(windir, "Sysnative") : Environment.SystemDirectory;
            string powershell = Path.Combine(sysDir, @"WindowsPowerShell\v1.0\powershell.exe");
            if (!File.Exists(powershell)) powershell = "powershell.exe";

            ProcessStartInfo info = new ProcessStartInfo(powershell,
                "-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File \"" + ui + "\"");
            info.WorkingDirectory = package;
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.RedirectStandardError = true;
            info.RedirectStandardOutput = true;
            info.EnvironmentVariables["TPOS_DEFAULT_OUTPUT"] = output;
            using (Process p = Process.Start(info))
            {
                StringBuilder text = new StringBuilder();
                p.OutputDataReceived += delegate(object o, DataReceivedEventArgs e) { if (e.Data != null && text.Length < 4000) text.AppendLine(e.Data); };
                p.ErrorDataReceived += delegate(object o, DataReceivedEventArgs e) { if (e.Data != null && text.Length < 4000) text.AppendLine(e.Data); };
                p.BeginOutputReadLine();
                p.BeginErrorReadLine();
                p.WaitForExit();
                if (p.ExitCode != 0)
                {
                    MessageBox.Show("The TPOS builder window stopped with exit code " + p.ExitCode + ".\r\n\r\n" + text,
                        "TPOS Builder", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    return p.ExitCode;
                }
            }
            return 0;
        }
        catch (Exception ex)
        {
            MessageBox.Show("TPOS Builder could not start:\r\n\r\n" + ex.Message, "TPOS Builder", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
