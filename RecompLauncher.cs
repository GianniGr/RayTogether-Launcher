using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;

namespace RayTogether
{
    internal static class RecompLauncher
    {
        internal sealed class CoopBundle
        {
            public string version { get; set; }
            public string build { get; set; }
            public string sha256 { get; set; }
        }

        static CoopBundle ReadBundle()
        {
            using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("RayTogether.coop.json"))
            using (var reader = new StreamReader(stream))
                return new JavaScriptSerializer().Deserialize<CoopBundle>(reader.ReadToEnd());
        }

        internal static readonly CoopBundle Bundle = ReadBundle();
        internal static bool Managed => Environment.GetEnvironmentVariable("RECOMPLAUNCHER") == "1";
        static string Home => Path.GetDirectoryName(Updates.Exe);
        internal static string Payload => Path.Combine(Home, "payload");
        internal static string Data
        {
            get
            {
                var path = Environment.GetEnvironmentVariable("RECOMPLAUNCHER_DATA");
                if (string.IsNullOrWhiteSpace(path)) return Path.Combine(Home, "recompdata");
                if (!Path.IsPathRooted(path) || path.StartsWith(@"\\", StringComparison.Ordinal))
                    throw new InvalidDataException("Choose a local RecompLauncher library.");
                return Path.GetFullPath(path);
            }
        }

        internal static string Notice(Asset latest)
        {
            if (latest == null || !latest.Version.StartsWith("v", StringComparison.Ordinal) ||
                !Version.TryParse(latest.Version.Substring(1), out var next) || next.Build < 0 ||
                next.Revision >= 0 || next <= Version.Parse(Bundle.version.Substring(1)) ||
                latest.Hash == Bundle.sha256) return null;
            return $"Co-op: {Bundle.version} installed, {latest.Version} available. Check RecompLauncher for updates.";
        }

        // A null result opens the normal controls for hosting or Skip Easy Setup.
        // Otherwise keep the process alive until the game exits for save backups.
        internal static int? Run(Installation install, string[] args)
        {
            bool prepare = args.Contains("--prepare");
            string pick = args.FirstOrDefault(a => a.StartsWith("--game=", StringComparison.Ordinal));
            if (args.Contains("--apply")) return 11;
            if (prepare)
            {
                Console.SetOut(new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false)) { AutoFlush = true });
                Console.WriteLine("progress 0.1 Checking Rayman 2");
            }
            if (pick != null || prepare)
            {
                string folder = pick == null ? install.Game : pick.Substring("--game=".Length);
                if (!Installation.ValidGame(folder) ||
                    !new[] { "Textures.cnt", "Vignette.cnt" }.All(n => File.Exists(Path.Combine(folder, "Data", n))) ||
                    !new[] { "Options", "World/Sound" }.All(n => Directory.Exists(Path.Combine(folder, "Data", n))))
                {
                    Console.WriteLine("wrong-input game Pick the full GOG Rayman 2 folder containing Rayman2.exe, DLL and Data.");
                    return 10;
                }
                install.SaveGame(Path.GetFullPath(folder));
            }
            if (prepare) Console.WriteLine("progress 0.35 Preparing the bundled co-op build");
            // Easy Setup passes the game folder for both Play choices. Only an
            // explicit opt-in skips the window with the dedicated server controls.
            bool direct = !prepare && pick != null && args.Contains("--direct-play") && !args.Contains("--launcher");
            // Direct Play never opens MainWindow. Overlap the bounded metadata request
            // with local setup; Easy Setup itself always runs offline.
            Task<string> notice = direct ? Updates.ManagedNotice() : null;
            bool current = install.PrepareBundle();
            if (!prepare && !direct) return null;
            if (direct && notice.GetAwaiter().GetResult() is string message &&
                MessageBox.Show(message + "\n\nPlay the installed version now?", "Rayman 2 Online update",
                                MessageBoxButton.YesNo, MessageBoxImage.Information) != MessageBoxResult.Yes)
                return 0;
            if (prepare) Console.WriteLine("progress 0.7 Verifying game files");
            var start = DateTime.UtcNow;
            var reports = new CrashReports(install.Root);
            var observer = direct ? new ServerReport(reports, install.Build, 0) : null;
            if (observer != null) observer.Recorded += (_, result) => Console.WriteLine(result);
            using (var child = install.Start(prepare ? "prepare" : "play", line =>
            {
                if (observer == null || !observer.Read(line)) Console.WriteLine(line);
            }))
            {
                child.WaitForExit();
                int code = child.ExitCode;
                if (prepare && code == 0)
                    Console.WriteLine(current ? "progress 1 Already built" : "progress 1 Ready to play");
                if (!prepare && CrashReports.IsCrash(code))
                {
                    try { reports.Record(code, start, install.Build, false); }
                    catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException)
                    { Console.Error.WriteLine("Could not save the game crash report."); }
                }
                return code;
            }
        }
    }
}
