using System;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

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
