using Microsoft.Win32;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace RayTogether
{
    internal sealed class Installation
    {
        const string PythonHash = "76f238f606250c87c6beac75dccd35ee99070a13490555936abb6cb64ecce3d0";
        const string PythonUrl = "https://www.python.org/ftp/python/3.13.12/python-3.13.12-embed-amd64.zip";
        internal readonly string Root;
        internal string Kit => Path.Combine(Root, "OpenSpace-Coop");
        string Runtime => Path.Combine(Root, "python-3.13.12");
        string Bridge => Path.Combine(Root, "bridge.py");
        string Config => Path.Combine(Root, "game.txt");
        internal string ZipHash => Read("archive.sha256");
        internal string Build => Read("build.txt");
        internal string Game => File.Exists(Config) ? File.ReadAllText(Config) : "";
        string Config3 => Path.Combine(Root, "rayman3.txt");
        internal string Game3 => File.Exists(Config3) ? File.ReadAllText(Config3) : "";
        internal bool Installed => Build != "" && File.Exists(Path.Combine(Kit, "launch.py"));
        internal bool Ready => Installed && ValidGame(Game);
        string Read(string name) => File.Exists(Path.Combine(Kit, name)) ? File.ReadAllText(Path.Combine(Kit, name)) : "";
        string python;

        internal Installation(string folder)
        {
            Root = folder;
            Directory.CreateDirectory(Root);
            // Recover an interrupted directory swap before considering a new install.
            if (!Directory.Exists(Kit) && Directory.Exists(Kit + ".rollback"))
                Directory.Move(Kit + ".rollback", Kit);
            using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("RayTogether.bridge.py"))
            using (var file = File.Create(Bridge)) stream.CopyTo(file);
        }

        internal static bool ValidGame(string folder) =>
            !string.IsNullOrWhiteSpace(folder) && new[] { "Rayman2.exe", "ubi.ini", "DLL/Snd_Cpa.ini", "Data/Game.dsb",
                "Data/World/Levels/Fix.sna", "Data/World/Levels/Jail_10/Jail_10.sna",
                "Data/World/Levels/Jail_20/Jail_20.sna", "Data/World/Levels/Water_10/Water_10.sna" }
                .All(name => File.Exists(Path.Combine(folder, name)));

        internal void SaveGame(string folder)
        {
            if (!ValidGame(folder)) throw new InvalidDataException("Choose the GOG folder containing Rayman2.exe and the Data folder.");
            File.WriteAllText(Config, folder);
        }

        internal void SaveGame3(string folder)
        {
            if (!File.Exists(Path.Combine(folder, "Rayman3.exe")))
                throw new InvalidDataException("Choose the folder containing Rayman3.exe.");
            File.WriteAllText(Config3, folder);
        }

        static void Extract(string archive, string dest, bool mod)
        {
            const long max = 512L << 20;
            var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            using (var zip = ZipFile.OpenRead(archive))
            {
                if (zip.Entries.Count > 8192) throw new InvalidDataException("Too many files.");
                long total = 0;
                foreach (var e in zip.Entries)
                {
                    if (mod && !e.FullName.StartsWith("OpenSpace-Coop/", StringComparison.Ordinal))
                        throw new InvalidDataException("Unexpected co-op release layout.");
                    string name = mod ? e.FullName.Substring("OpenSpace-Coop/".Length) : e.FullName;
                    if (name.EndsWith("/", StringComparison.Ordinal)) continue;
                    if (name.Split('/').Any(s => !Regex.IsMatch(s, @"^[A-Za-z0-9_.+-]+$") || s.EndsWith(".") ||
                        Regex.IsMatch(s, @"^(con|prn|aux|nul|com\d|lpt\d)(\.|$)", RegexOptions.IgnoreCase)) ||
                        !used.Add(name) || e.Length > max - total)
                        throw new InvalidDataException("Invalid package path or size.");
                    total += e.Length;
                    var target = Path.Combine(dest, name);
                    Directory.CreateDirectory(Path.GetDirectoryName(target));
                    e.ExtractToFile(target);
                }
            }
        }

        static string Validate(string dir)
        {
            string path = Path.Combine(dir, "checksums.json");
            var files = new JavaScriptSerializer().Deserialize<Dictionary<string, string>>(File.ReadAllText(path));
            string[] required = { "launch.py", "play.py", "net/host.py", "net/host_slots.py",
                                  "client/build/Release/Rayman2.exe", "patched/build/Release/Rayman2.exe" };
            if (files == null || !required.All(files.ContainsKey)) throw new InvalidDataException("Incomplete co-op mod.");
            foreach (var entry in Directory.EnumerateFiles(dir, "*", SearchOption.AllDirectories))
            {
                string name = entry.Substring(dir.Length + 1).Replace('\\', '/');
                if (name == "checksums.json") continue;
                if (name.StartsWith("coop-saves/", StringComparison.OrdinalIgnoreCase) ||
                    !files.TryGetValue(name, out string expected) || Updates.Sha(entry) != expected)
                    throw new InvalidDataException("Unexpected or changed file: " + name);
                files.Remove(name);
            }
            if (files.Count != 0) throw new InvalidDataException("Files missing from the co-op ZIP.");
            return Updates.Sha(path).Substring(0, 12);
        }

        static void CopySaves(string from, string to)
        {
            if ((File.GetAttributes(from) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Cannot migrate redirected saves.");
            Directory.CreateDirectory(to);
            foreach (string file in Directory.GetFiles(from))
            {
                if ((File.GetAttributes(file) & FileAttributes.ReparsePoint) != 0)
                    throw new IOException("Cannot migrate a redirected save.");
                if (!file.EndsWith(".host.lock", StringComparison.OrdinalIgnoreCase))
                    File.Copy(file, Path.Combine(to, Path.GetFileName(file)));
            }
            foreach (var dir in Directory.GetDirectories(from)) CopySaves(dir, Path.Combine(to, Path.GetFileName(dir)));
        }

        void Install(string archive, string expectedHash, string expectedBuild)
        {
            string stage = Path.Combine(StagingRoot, "stage-" + Guid.NewGuid().ToString("N"));
            string rollback = Kit + ".rollback";
            Directory.CreateDirectory(stage);
            try
            {
                using (File.Open(archive, FileMode.Open, FileAccess.Read, FileShare.Read))
                {
                    var hash = Updates.Sha(archive);
                    if (hash != expectedHash) throw new InvalidDataException("Co-op download verification failed.");
                    Extract(archive, stage, true);
                    string build = Validate(stage);
                    if (expectedBuild != build) throw new InvalidDataException("Build ID mismatch.");
                    File.WriteAllText(Path.Combine(stage, "archive.sha256"), hash);
                    File.WriteAllText(Path.Combine(stage, "build.txt"), build);
                }
                if (Directory.Exists(rollback))
                    Directory.Move(rollback, Path.Combine(Root, "backup-" + Guid.NewGuid().ToString("N")));
                if (Directory.Exists(Kit))
                {
                    var saves = Path.Combine(Kit, "coop-saves");
                    if (Directory.Exists(saves)) CopySaves(saves, Path.Combine(stage, "coop-saves"));
                    foreach (var file in Directory.GetFiles(Kit))
                    {
                        var name = Path.GetFileName(file);
                        if (Regex.IsMatch(name, @"^(controllers\.txt(\.bak(\.\d+)?)?|profile-[a-zA-Z0-9]+\.txt|server-ip\.txt)$"))
                            File.Copy(file, Path.Combine(stage, name));
                    }
                    Directory.Move(Kit, rollback);
                }
                try { Directory.Move(stage, Kit); }
                catch
                {
                    if (!Directory.Exists(Kit) && Directory.Exists(rollback)) Directory.Move(rollback, Kit);
                    throw;
                }
            }
            finally { if (Directory.Exists(stage)) Directory.Delete(stage, true); }
        }

        internal async Task UpdateMod(Asset asset, IProgress<double> progress)
        {
            if (RecompLauncher.Managed) throw new InvalidOperationException("Use RecompLauncher to update co-op.");
            var archive = Path.Combine(Root, Guid.NewGuid() + ".zip");
            try
            {
                await Updates.Download(asset.browser_download_url, archive, asset.size, asset.Hash, progress);
                await Task.Run(() => Install(archive, asset.Hash, Path.GetFileNameWithoutExtension(asset.name).Split('-').Last().ToLowerInvariant()));
            }
            finally { File.Delete(archive); }
        }

        // A registered Python can be used offline. Otherwise isolate Python
        // from the user's PATH and site packages using the official _pth file.
        static string RegisteredPython()
        {
            foreach (var hive in new[] { Registry.CurrentUser, Registry.LocalMachine })
                for (int minor = 13; minor >= 8; minor--)
                    using (var key = hive.OpenSubKey($@"Software\Python\PythonCore\3.{minor}\InstallPath"))
                    {
                        var exe = key?.GetValue("ExecutablePath") as string;
                        if (File.Exists(exe)) return exe;
                    }
            return null;
        }

        string FindPython()
        {
            string embedded = Path.Combine(Runtime, "python.exe");
            return File.Exists(embedded) ? embedded : RecompLauncher.Managed ? null : RegisteredPython();
        }

        string StagingRoot => RecompLauncher.Managed ? Path.Combine(Root, "cache", "unpack") : Root;

        // Only unpack assets that came with this specific RayTogether release.
        // The standalone updater continues to use the two independent feeds.
        internal bool PrepareBundle()
        {
            if (!RecompLauncher.Managed) throw new InvalidOperationException();
            string hash = RecompLauncher.Bundle.sha256;
            string build = RecompLauncher.Bundle.build;
            string payload = RecompLauncher.Payload;
            string archive = Path.Combine(payload, "OpenSpace-Coop-4P-" + build + ".zip");
            string runtime = Path.Combine(payload, Path.GetFileName(PythonUrl));
            if (!File.Exists(archive) || !File.Exists(runtime) ||
                !File.Exists(Path.Combine(payload, "x86", "vcruntime140.dll")) ||
                !File.Exists(Path.Combine(payload, "x86", "msvcp140.dll")))
                throw new InvalidDataException("Install the complete Windows x64 ZIP in RecompLauncher.");
            // Only the managed instance owns this directory. A killed prepare
            // can leave incomplete staging folders, never a completed marker.
            Directory.CreateDirectory(StagingRoot);
            foreach (string dir in Directory.GetDirectories(StagingRoot))
                if (Regex.IsMatch(Path.GetFileName(dir), @"^(stage|runtime)-[0-9a-f]{32}$") &&
                    (File.GetAttributes(dir) & FileAttributes.ReparsePoint) == 0)
                    Directory.Delete(dir, true);
            bool current = Installed && Build == build && ZipHash == hash && File.Exists(Path.Combine(Kit, "checksums.json")) &&
                Updates.Sha(Path.Combine(Kit, "checksums.json")).StartsWith(build, StringComparison.Ordinal);
            if (!current) Install(archive, hash, build);
            python = FindPython();
            if (python == null)
            {
                if (Updates.Sha(runtime) != PythonHash) throw new InvalidDataException("Invalid bundled Python archive.");
                InstallPython(runtime);
                current = false;
            }
            Directory.CreateDirectory(Path.Combine(Kit, "coop-saves"));
            // Pre-create the folder for RecompLauncher's Open Crash Reports action.
            // A report writer retries at the time of a failure and warns the user.
            try { Directory.CreateDirectory(Path.Combine(Root, "CrashReports")); }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException) { }
            return current;
        }

        void InstallPython(string zip)
        {
            string stage = Path.Combine(StagingRoot, "runtime-" + Guid.NewGuid().ToString("N"));
            try
            {
                Extract(zip, stage, false);
                File.AppendAllText(Path.Combine(stage, "python313._pth"), "\n../OpenSpace-Coop\n", Encoding.ASCII);
                Directory.Move(stage, Runtime);
                python = Path.Combine(Runtime, "python.exe");
            }
            finally { if (Directory.Exists(stage)) Directory.Delete(stage, true); }
        }

        internal async Task Prerequisites(Action<string> message, IProgress<double> progress)
        {
            python = FindPython();
            if (RecompLauncher.Managed)
            {
                if (python == null || !Installed) throw new InvalidOperationException("Run Easy Setup again.");
                return;
            }
            if (python == null)
            {
                message("Installing private Python runtime…");
                string zip = Path.Combine(Root, "runtime-" + Guid.NewGuid().ToString("N") + ".zip");
                try
                {
                    await Updates.Download(PythonUrl, zip, 20L << 20, PythonHash, progress);
                    await Task.Run(() => InstallPython(zip));
                }
                finally
                {
                    File.Delete(zip);
                }
            }
            string sys = Environment.GetFolderPath(Environment.SpecialFolder.SystemX86);
            if (!File.Exists(Path.Combine(sys, "vcruntime140.dll")) || !File.Exists(Path.Combine(sys, "msvcp140.dll")))
            {
                message("Installing Microsoft Visual C++ (x86)…");
                var exe = Path.Combine(Root, "VC-" + Guid.NewGuid() + ".exe");
                try
                {
                    await Updates.Download("https://aka.ms/vs/17/release/vc_redist.x86.exe", exe, 40L << 20, null, progress);
                    // Verify Authenticode (including the downloaded file bytes).
                    var check = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
                        "-NoProfile -NonInteractive -Command \"$s=Get-AuthenticodeSignature -LiteralPath $env:RT_INSTALLER; " +
                        "if ($s.Status -ne 'Valid' -or $s.SignerCertificate.GetNameInfo('SimpleName',$false) -ne 'Microsoft Corporation') {exit 1}\"")
                        { UseShellExecute = false, CreateNoWindow = true };
                    check.EnvironmentVariables["RT_INSTALLER"] = exe;
                    using (var hold = File.Open(exe, FileMode.Open, FileAccess.Read, FileShare.Read))
                    {
                        if (await Run(check) != 0) throw new InvalidDataException("Microsoft installer signature verification failed.");
                        var code = await Run(new ProcessStartInfo(exe, "/install /passive /norestart") { UseShellExecute = true, Verb = "runas" });
                        if (code == 3010) throw new IOException("Restart Windows to finish installing Visual C++.");
                        if (code != 0) throw new IOException($"Visual C++ installer returned {code}.");
                    }
                }
                finally { File.Delete(exe); }
            }
        }

        static async Task<int> Run(ProcessStartInfo info)
        {
            using (var process = Process.Start(info))
            {
                await Task.Run(() => process.WaitForExit());
                return process.ExitCode;
            }
        }

        internal Task<StorySlot[]> InspectStories() => Task.Run(() =>
        {
            if (!Directory.Exists(Path.Combine(Kit, "coop-saves")))
                return Enumerable.Range(1, 3).Select(_ => new StorySlot { State = "new" }).ToArray();
            var exe = FindPython();
            if (exe == null) throw new IOException("Python is required to inspect your existing saves.");
            using (var process = Process.Start(BridgeInfo(exe, "slots")))
            {
                var output = process.StandardOutput.ReadToEndAsync();
                var error = process.StandardError.ReadToEndAsync();
                if (!process.WaitForExit(15000))
                {
                    process.Kill();
                    throw new IOException("Reading the story saves timed out.");
                }
                if (process.ExitCode != 0) throw new IOException(error.Result.Trim());
                var rows = new JavaScriptSerializer().Deserialize<StorySlot[]>(output.Result);
                if (rows == null || rows.Length != 3 || rows.Any(row => row == null))
                    throw new InvalidDataException("Couldn't read the three story saves.");
                return rows;
            }
        });

        ProcessStartInfo BridgeInfo(string exe, string action, params string[] options)
        {
            var args = new[] { Bridge, action, action == "slots" ? "-" : Game }.Concat(options);
            var info = new ProcessStartInfo(exe, "-E -s -B -u -X utf8 " +
                string.Join(" ", args.Select(s => "\"" + s.TrimEnd('\\') + "\"")))
            {
                WorkingDirectory = Kit, UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardOutput = true, RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8
            };
            foreach (string key in info.EnvironmentVariables.Keys.Cast<string>().ToArray())
                if (key.StartsWith("OSO_") || key.StartsWith("R2_REGRESS_") || key == "RAYMAN2_USER_DIR")
                    info.EnvironmentVariables.Remove(key);
            if (RecompLauncher.Managed)
            {
                // play.py reads LOCALAPPDATA to locate its existing player.ini.
                // These overrides apply only to the bridge and its children.
                var env = info.EnvironmentVariables;
                env["LOCALAPPDATA"] = env["APPDATA"] = Root;
                env["TEMP"] = env["TMP"] = env["TMPDIR"] = Path.Combine(Root, "cache");
                env["PATH"] = Path.Combine(RecompLauncher.Payload, "x86") + ";" + env["PATH"];
            }
            return info;
        }

        internal Process Start(string action, Action<string> write, params string[] options)
        {
            if (!Ready || python == null) throw new InvalidOperationException("Set up Rayman 2 first.");
            var p = new Process { StartInfo = BridgeInfo(python, action, options) };
            DataReceivedEventHandler receive = (_, e) => { if (e.Data != null) write(e.Data); };
            p.OutputDataReceived += receive;
            p.ErrorDataReceived += receive;
            p.Start();
            p.BeginOutputReadLine();
            p.BeginErrorReadLine();
            return p;
        }
    }
}
