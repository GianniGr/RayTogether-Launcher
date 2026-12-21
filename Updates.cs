using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace RayTogether
{
    public sealed class Release
    {
        public string tag_name { get; set; }
        public bool prerelease { get; set; }
        public bool draft { get; set; }
        public Asset[] assets { get; set; }
    }

    public sealed class Asset
    {
        public string name { get; set; }
        public string digest { get; set; }
        public string browser_download_url { get; set; }
        public long size { get; set; }
        public string Version;
        public string Hash => digest.Substring(7).ToLowerInvariant();
    }

    internal static class Updates
    {
        internal const string Launcher = "GianniGr/RayTogether-Launcher";
        internal const string Mod = "GianniGr/rayman2-online";
        internal static readonly string Exe = Assembly.GetExecutingAssembly().Location;
        internal static readonly Version Current = Version.Parse(Assembly.GetExecutingAssembly().GetName().Version.ToString(3));
        static readonly HttpClient Http = new HttpClient { Timeout = TimeSpan.FromMinutes(3) };
        static Updates()
        {
            Http.DefaultRequestHeaders.UserAgent.ParseAdd("RayTogether/" + Current);
        }

        internal static string Sha(string file)
        {
            using (var stream = File.OpenRead(file))
            using (var hash = SHA256.Create())
                return BitConverter.ToString(hash.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
        }

        internal static Asset Parse(string repo, string json)
        {
            var r = new JavaScriptSerializer().Deserialize<Release>(json);
            if (r == null || r.draft || r.prerelease || r.assets == null) return null;
            string pattern = repo == Launcher ? @"^RayTogether\.exe$" : @"^OpenSpace-Coop-4P-[a-fA-F0-9]{12}\.zip$";
            var matches = r.assets.Where(a => a != null && Regex.IsMatch(a.name ?? "", pattern)).ToArray();
            if (matches.Length != 1 || !Regex.IsMatch(r.tag_name ?? "", @"^[A-Za-z0-9_.-]{1,60}$")) return null;
            var item = matches[0];
            if (repo == Launcher && (!Version.TryParse(r.tag_name.TrimStart('v'), out var v) || v <= Current))
                return null;
            var expected = $"https://github.com/{repo}/releases/download/{r.tag_name}/{item.name}";
            if (!string.Equals(item.browser_download_url, expected, StringComparison.OrdinalIgnoreCase) ||
                !Regex.IsMatch(item.digest ?? "", @"^sha256:[a-fA-F0-9]{64}$") || item.size < 1 || item.size > 256L << 20)
                throw new InvalidDataException("This release has no verifiable GitHub asset.");
            item.Version = r.tag_name;
            return item;
        }

        internal static async Task<Asset> Latest(string repo)
        {
            if (RecompLauncher.Managed) return null;
            return await Metadata(repo, 8500).ConfigureAwait(false);
        }

        // Read-only compatibility notice. Managed sessions never enter the
        // standalone updater. Direct Play can call this on the WPF startup thread.
        internal static async Task<string> ManagedNotice()
        {
            if (!RecompLauncher.Managed) return null;
            try
            {
                return RecompLauncher.Notice(await Metadata(Mod, 2500).ConfigureAwait(false));
            }
            catch (Exception ex)
            {
                Debug.WriteLine(ex.Message);
                return null; // Offline play and hosting remain available.
            }
        }

        static async Task<Asset> Metadata(string repo, int milliseconds)
        {
            using (var timeout = new CancellationTokenSource(milliseconds))
            using (var response = await Http.GetAsync($"https://api.github.com/repos/{repo}/releases/latest", timeout.Token).ConfigureAwait(false))
            {
                if (response.StatusCode == HttpStatusCode.NotFound) return null;
                response.EnsureSuccessStatusCode();
                return Parse(repo, await response.Content.ReadAsStringAsync().ConfigureAwait(false));
            }
        }

        internal static async Task Download(string url, string dest, long limit, string hash = null,
                                            IProgress<double> progress = null)
        {
            if (RecompLauncher.Managed) throw new InvalidOperationException("Downloads are managed by RecompLauncher.");
            using (var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(3)))
            using (var response = await Http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, timeout.Token))
            {
                response.EnsureSuccessStatusCode();
                var len = response.Content.Headers.ContentLength;
                if (len > limit || response.RequestMessage.RequestUri.Scheme != "https")
                    throw new InvalidDataException("Unexpected download.");
                using (var input = await response.Content.ReadAsStreamAsync())
                using (var output = new FileStream(dest, FileMode.CreateNew, FileAccess.Write, FileShare.None, 65536, true))
                {
                    var buffer = new byte[65536];
                    int count;
                    while ((count = await input.ReadAsync(buffer, 0, buffer.Length, timeout.Token)) > 0)
                    {
                        if (output.Length + count > limit) throw new InvalidDataException("Download too large.");
                        await output.WriteAsync(buffer, 0, count, timeout.Token);
                        if (len > 0) progress?.Report(output.Position * 100d / len.Value);
                    }
                }
            }
            if (hash != null && await Task.Run(() => Sha(dest)) != hash)
                throw new InvalidDataException("Download verification failed. The installed version was kept.");
        }

        // The helper is the existing executable, not the downloaded program.
        // Resolve its target from the still-running parent, then wait for exit.
        internal static async Task StartUpdate(Asset asset, IProgress<double> progress)
        {
            if (RecompLauncher.Managed) throw new InvalidOperationException("Use RecompLauncher to update.");
            string dir = Path.Combine(Path.GetDirectoryName(Exe), ".raytogether-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            var next = Path.Combine(dir, "RayTogether.exe");
            await Download(asset.browser_download_url, next, asset.size, asset.Hash, progress);
            if (AssemblyName.GetAssemblyName(next).Name != "RayTogether" ||
                AssemblyName.GetAssemblyName(next).Version.ToString(3) != asset.Version.TrimStart('v'))
                throw new InvalidDataException("Launcher version does not match the GitHub tag.");
            var helper = Path.Combine(dir, "Updater.exe");
            File.Copy(Exe, helper);
            using (var ready = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\RayTogether.Update." + asset.Hash))
            {
                Process.Start(helper, $"--apply {Process.GetCurrentProcess().Id} {asset.Hash}");
                if (!await Task.Run(() => ready.WaitOne(8000))) throw new IOException("Updater did not start.");
            }
        }

        internal static void Apply(string pid, string digest)
        {
            if (RecompLauncher.Managed) throw new InvalidOperationException("Use RecompLauncher to update.");
            using (var parent = Process.GetProcessById(int.Parse(pid)))
            using (var ready = EventWaitHandle.OpenExisting("Local\\RayTogether.Update." + digest))
            {
                string target = parent.MainModule.FileName, dir = Path.GetDirectoryName(Exe);
                string next = Path.Combine(dir, "RayTogether.exe");
                if (Path.GetFileName(Exe) != "Updater.exe" || Path.GetDirectoryName(target) != Directory.GetParent(dir).FullName ||
                    Sha(target) != Sha(Exe) || Sha(next) != digest) throw new InvalidDataException("Invalid update handoff.");
                ready.Set();
                if (!parent.WaitForExit(15000)) throw new IOException("Close RayTogether and retry.");
                if (Sha(next) != digest) throw new InvalidDataException("The update changed.");
                var backup = Path.Combine(dir, "Previous.exe");
                File.Replace(next, target, backup);
                try { Process.Start(target); }
                catch { File.Replace(backup, target, null); throw; }
            }
        }
    }
}
