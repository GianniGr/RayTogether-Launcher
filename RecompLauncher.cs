using System;
using System.IO;
using System.Linq;
using System.Text;

namespace RayTogether
{
    internal static class RecompLauncher
    {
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
            bool current = install.PrepareBundle();
            if (!prepare && (pick == null || args.Contains("--launcher"))) return null;
            if (prepare) Console.WriteLine("progress 0.7 Verifying game files");
            var start = DateTime.UtcNow;
            using (var child = install.Start(prepare ? "prepare" : "play", Console.WriteLine))
            {
                child.WaitForExit();
                int code = child.ExitCode;
                if (prepare && code == 0)
                    Console.WriteLine(current ? "progress 1 Already built" : "progress 1 Ready to play");
                if (!prepare && CrashReports.IsCrash(code))
                {
                    try { new CrashReports(install.Root).Record(code, start, install.Build, false); }
                    catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException)
                    { Console.Error.WriteLine("Could not save crash report: " + ex.Message); }
                }
                return code;
            }
        }
    }
}
