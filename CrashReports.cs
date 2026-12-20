using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;

namespace RayTogether
{
    // Keep reports outside the replaceable kit. Never collect stdout, paths,
    // environment variables, profiles, saves, memory or connection details.
    internal sealed class CrashReports
    {
        readonly string folder;
        const int Keep = 10;

        internal CrashReports(string root) { folder = Path.Combine(root, "CrashReports"); }

        internal static bool IsCrash(int exit)
        {
            uint code = unchecked((uint)exit);
            // CTRL+C, session shutdown, normal quits and setup errors are not crashes.
            return code == 3 || code == 0x80000003 || code == 0x80000004 ||
                (code >= 0xc0000000 && code != 0xc000013a && code != 0xffffffff);
        }

        static string Reason(uint code)
        {
            switch (code)
            {
                case 3: return "Runtime abort";
                case 0xc0000005: return "Access violation";
                case 0xc000001d: return "Illegal instruction";
                case 0xc0000094: return "Integer division by zero";
                case 0xc00000fd: return "Stack overflow";
                case 0xc0000374: return "Heap corruption";
                case 0xc0000409: return "Fail-fast termination";
                case 0xe06d7363: return "Unhandled C++ exception";
                default: return "Unexpected Windows termination";
            }
        }

        string[] Files() => !Directory.Exists(folder) ? Array.Empty<string>() :
            Directory.GetFiles(folder, "Rayman2-*.zip")
                .Where(f => Regex.IsMatch(Path.GetFileName(f), @"\ARayman2-\d{8}-\d{6}-[0-9a-f]{32}\.zip\z"))
                .OrderByDescending(File.GetLastWriteTimeUtc).ToArray();

        internal string Latest()
        {
            try { return Files().FirstOrDefault(); }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
        }

        static string Draft(string repository, string title, string summary, string question)
        {
            string body = summary + "\n\n" + question +
                "\n\nPlease omit player names, IP addresses, local paths and saves.";
            return "https://github.com/" + repository +
                "/issues/new?template=crash-report.md&labels=crash-report&title=" +
                Uri.EscapeDataString("[Crash] " + title) + "&body=" + Uri.EscapeDataString(body);
        }

        // ZIPs persist across updates and can be edited. Reconstruct the public
        // fields from a strict allowlist; never forward archive text or timestamps.
        internal static string GameDraft(string file)
        {
            if (new FileInfo(file).Length > 16384) throw new InvalidDataException("Unexpected report size.");
            using (var zip = ZipFile.OpenRead(file))
            {
                if (zip.Entries.Count != 1 || zip.Entries[0].FullName != "crash.txt" || zip.Entries[0].Length > 2048)
                    throw new InvalidDataException("Unexpected report contents.");
                using (var reader = new StreamReader(zip.Entries[0].Open()))
                {
                    var buffer = new char[2049];
                    int count = reader.ReadBlock(buffer, 0, buffer.Length);
                    var lines = new string(buffer, 0, count).Replace("\r\n", "\n").Split('\n');
                    if (count > 2048 || lines.Length != 10 || lines[0] != "RayTogether / Rayman 2 crash report" ||
                        !Regex.IsMatch(lines[3], @"\AExit code: 0x[0-9A-F]{8}\z") ||
                        !Regex.IsMatch(lines[5], @"\ACo-op build: (?:[a-f0-9]{12}|unknown)\z") ||
                        !Regex.IsMatch(lines[6], @"\ALauncher: [0-9]{1,5}(?:\.[0-9]{1,5}){2}\z") ||
                        !Regex.IsMatch(lines[7], @"\AWindows: [0-9]{1,6}(?:\.[0-9]{1,6}){1,3}\z") ||
                        !Regex.IsMatch(lines[8], @"\ADedicated server running at exit: (?:True|False)\z"))
                        throw new InvalidDataException("Unrecognized crash report.");
                    uint code = uint.Parse(lines[3].Substring(13), NumberStyles.HexNumber, CultureInfo.InvariantCulture);
                    if (!IsCrash(unchecked((int)code))) throw new InvalidDataException("Missing game crash code.");
                    return Draft(Updates.Mod, $"Rayman 2 Online: 0x{code:X8}",
                        string.Join("\n", lines[3], "Reason: " + Reason(code), lines[5], lines[6], lines[7], lines[8]),
                        "Level, number of players and host or guest:\n\nWhat happened just before the crash?");
                }
            }
        }

        // Only a terminating exception in this process can set this marker.
        // The game and dedicated server run in separate child processes.
        string Pending => Path.Combine(folder, "RayTogether.pending");

        internal void RecordLauncher(Exception error)
        {
            Directory.CreateDirectory(folder);
            File.WriteAllText(Pending, $"{Updates.Current} {error.HResult:X8}", Encoding.ASCII);
        }

        internal string LauncherDraft()
        {
            if (!File.Exists(Pending) || new FileInfo(Pending).Length > 32) return null;
            string marker = File.ReadAllText(Pending, Encoding.ASCII);
            if (!Regex.IsMatch(marker, @"\A[0-9]{1,5}(?:\.[0-9]{1,5}){2} [0-9A-F]{8}\z")) return null;
            var fields = marker.Split(' ');
            return Draft(Updates.Launcher, "RayTogether: 0x" + fields[1],
                $"RayTogether version: {fields[0]}\nLauncher HRESULT: 0x{fields[1]}",
                "What were you doing when the launcher closed?");
        }

        internal static bool Offer(Window owner, string url, string details)
        {
            string repository = new Uri(url).AbsolutePath.Split('/')[2];
            if (MessageBox.Show(owner, $"Open a draft in GianniGr/{repository} on GitHub?\n\n" +
                details + "\n\nYour browser will send those details to GitHub. Review the draft before posting publicly.",
                "Report crash", MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No)
                != MessageBoxResult.Yes) return true;
            try
            {
                Process.Start(new ProcessStartInfo(url) { UseShellExecute = true })?.Dispose();
                return true;
            }
            catch (Exception ex) when (ex is Win32Exception || ex is InvalidOperationException)
            {
                MessageBox.Show(owner, $"Couldn’t open the browser. Visit github.com/GianniGr/{repository}/issues.",
                    "Report crash", MessageBoxButton.OK, MessageBoxImage.Warning);
                return false;
            }
        }

        internal void OfferLauncher(Window owner)
        {
            try
            {
                string url = LauncherDraft();
                if (url != null && Offer(owner, url, "RayTogether closed unexpectedly. The draft includes only the launcher version and error code."))
                    File.Delete(Pending);
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException) { }
        }

        internal string Record(int exit, DateTime started, string build, bool hosting)
        {
            if (!IsCrash(exit)) return null;
            var now = DateTime.UtcNow;
            var code = unchecked((uint)exit);
            if (!Regex.IsMatch(build ?? "", @"\A[0-9a-f]{12}\z")) build = "unknown";
            string text = string.Join("\r\n", new[] {
                "RayTogether / Rayman 2 crash report",
                "Started UTC: " + started.ToUniversalTime().ToString("O"),
                "Ended UTC: " + now.ToString("O"),
                "Exit code: 0x" + code.ToString("X8"),
                "Reason: " + Reason(code),
                "Co-op build: " + build,
                "Launcher: " + Updates.Current,
                "Windows: " + Environment.OSVersion.Version,
                "Dedicated server running at exit: " + hosting,
                ""
            });
            Directory.CreateDirectory(folder);
            string name = "Rayman2-" + now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture)
                + "-" + Guid.NewGuid().ToString("N") + ".zip";
            string file = Path.Combine(folder, name);
            string partial = file + ".part";
            try
            {
                using (var zip = ZipFile.Open(partial, ZipArchiveMode.Create))
                using (var writer = new StreamWriter(zip.CreateEntry("crash.txt").Open(), new UTF8Encoding(false)))
                    writer.Write(text);
                File.Move(partial, file);
            }
            finally { if (File.Exists(partial)) File.Delete(partial); }
            try
            {
                foreach (string old in Files().Where(p => p != file).Skip(Keep - 1)) File.Delete(old);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            return file;
        }
    }
}
