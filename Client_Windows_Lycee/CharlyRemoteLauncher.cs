using System;
using System.IO;
using System.Diagnostics;

class CharlyRemoteLauncher {
    [STAThread]
    static void Main() {
        string baseDir = AppDomain.CurrentDomain.BaseDirectory;
        string localHtml = Path.Combine(baseDir, "CharlyRemoteLink_App.html");
        string targetUrl = "https://best-farming-origin-trailer.trycloudflare.com";

        if (File.Exists(localHtml)) {
            targetUrl = "file:///" + localHtml.Replace("\\", "/");
        }

        string[] edgePaths = new string[] {
            @"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
            @"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
            @"C:\Program Files\Google\Chrome\Application\chrome.exe"
        };

        foreach (string exe in edgePaths) {
            if (File.Exists(exe)) {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = exe;
                psi.Arguments = "--app=\"" + targetUrl + "\" --window-size=1440,900";
                psi.UseShellExecute = false;
                Process.Start(psi);
                return;
            }
        }

        Process.Start(targetUrl);
    }
}
