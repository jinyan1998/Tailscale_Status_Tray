using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

internal static class TailscaleTrayLauncher
{
    [STAThread]
    private static void Main()
    {
        string baseDir = AppDomain.CurrentDomain.BaseDirectory;
        string scriptPath = Path.Combine(baseDir, "TailscaleTray.ps1");

        if (!File.Exists(scriptPath))
        {
            MessageBox.Show(
                "Missing file: " + scriptPath,
                "Tailscale Status",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return;
        }

        try
        {
            var startInfo = new ProcessStartInfo
            {
                FileName = "powershell.exe",
                Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File \"" + scriptPath + "\"",
                WorkingDirectory = baseDir,
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            };

            Process.Start(startInfo);
        }
        catch (Exception ex)
        {
            MessageBox.Show(
                ex.Message,
                "Tailscale Status",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
        }
    }
}
