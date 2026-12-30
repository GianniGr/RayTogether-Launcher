using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;

namespace RayTogether
{
    // One observer per bridge process. Keep only facts we can reconstruct from
    // the host's protocol. In particular, never keep console or exception text.
    internal sealed class ServerReport
    {
        internal const string Title = "RayTogether / Rayman 2 server report";
        const string Restart = "Automatic engine restart attempted";
        const string Failure = "Host engine stopped";
        const string Unexpected = "Server exited unexpectedly";
        const string Complete = "Campaign complete. Shared progress saved.";
        internal const string Rollover = "Session ended. Reconnect after the next READY.";
        const string ShutdownTimeout = "No game exit after 30 s.";
        const string Unknown = "unknown";
        const string Version = @"v[0-9]{1,5}(?:\.[0-9]{1,5}){2}";
        const string Hex = "0x[0-9A-F]{8}";
        static readonly string[] Levels = (
            "Jail_10 Jail_20 Learn_10 Mapmonde Learn_30 Learn_31 Bast_20 Bast_22 Learn_60 Raycap Bonux " +
            "Ski_10 Ski_60 Batam_10 Batam_20 Chase_10 Chase_22 Ly_10 Nego_10 Water_10 Water_20 " +
            "Poloc_10 Poloc_20 Poloc_30 Poloc_40 Rodeo_10 Rodeo_40 Rodeo_60 Vulca_10 Vulca_20 " +
            "GLob_30 GLob_10 GLob_20 Whale_00 Whale_05 Whale_10 Plum_00 Plum_20 Plum_10 " +
            "Bast_09 Bast_10 Cask_10 Cask_30 Nave_10 Nave_15 Nave_20 Seat_10 Seat_11 Earth_10 " +
            "Earth_20 Earth_30 Ly_20 Helic_10 Helic_20 Helic_30 Morb_00 Morb_10 Morb_20 Learn_40 " +
            "Ball Ile_10 Mine_10 Boat01 Boat02 Astro_00 Astro_10 Rhop_10 End_10 Staff_10").Split(' ');
        static readonly string[] Rejections = (
            "COLLECTIBLES PLAYER HEALTH WIPE PREVIOUS OPENING OPENING_PARTY OPENING_IDENTITY " +
            "ESCORT_AWARDS PREVIEW_LAYOUT COUNT_LATE COUNT_LAYOUT COUNT_PENDING COUNT_UNREAD " +
            "COUNT_DIFFERS COUNT_UNSEEN COUNT_SPLIT LEDGER_FILE LEDGER_FIT").Split(' ');
        static readonly string[] Errors = {
            "The engine rejected the campaign rules", "Snapshot relay stopped", "No world progress",
            "Engine exceeded the active session timeout", "The engine did not emit snapshots",
            "Timed out publishing seats", "Invalid engine boundary", "Checkpoint", "Wipe", "Cannot lock",
            "Unexpected map boundary", "Invalid map entry", "No valid saved checkpoint",
            "Cannot save the Story ending", ShutdownTimeout, "[Errno 28]", "[WinError 112]"
        };
        static readonly Regex Ended = new Regex(
            @"\AHOST ENDED [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} " +
            @"([A-Za-z0-9_]{1,16}) ([0-9]{1,10}) 0x([0-9a-fA-F]{8}) (.+)\z");
        static readonly Regex Campaign = new Regex(
            @"\ACAMPAIGN [0-9]{1,10} ([A-Za-z0-9_]{1,16}) ([0-9]{1,10})\z");
        static readonly Regex Starting = new Regex(
            @"\A(?:Starting |Changing level [A-Za-z0-9_]{1,16} -> )([A-Za-z0-9_]{1,16})\z");

        readonly object sync = new object();
        readonly Queue<string> events = new Queue<string>();
        readonly CrashReports reports;
        readonly string build;
        readonly int port;
        string version = Unknown, level = Unknown, tick = Unknown, engine = Unknown, reason = Unknown;
        bool served, ready, terminal, finished;
        internal bool Completed { get; private set; }
        internal event Action<string, string> Recorded;

        internal ServerReport(CrashReports reports, string build, int port)
        {
            this.reports = reports;
            this.port = port; // Zero: only accept private Host Game callbacks.
            this.build = Regex.IsMatch(build ?? "", @"\A[0-9a-f]{12}\z") ? build : Unknown;
        }

        static string Level(string value) =>
            Levels.FirstOrDefault(x => string.Equals(x, value, StringComparison.OrdinalIgnoreCase)) ?? Unknown;

        static string Tick(string value) =>
            uint.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out uint tick)
                ? tick.ToString(CultureInfo.InvariantCulture) : Unknown;

        static string EngineReason(string value)
        {
            if (value.StartsWith("REJECT ", StringComparison.Ordinal) && Rejections.Contains(value.Substring(7)))
                return value;
            var crash = Regex.Match(value, @"\ACRASH: exception (?:0x)?([0-9a-fA-F]{8})(?: at .*|)\z");
            return crash.Success ? "Exception 0x" + crash.Groups[1].Value.ToUpperInvariant() : Unknown;
        }

        void Add(string value)
        {
            if (events.Count == 10) events.Dequeue();
            events.Enqueue(value);
        }

        void ClearSession()
        {
            ready = Completed = terminal = false;
            level = tick = engine = reason = Unknown;
            events.Clear();
        }

        void Begin()
        {
            // Dedicated stderr may arrive before the first or next stdout
            // READY. A private launch has a single ordered stream of its own.
            if (port == 0) ClearSession();
            if (ready) return;
            ready = served = true;
            Add("READY");
        }

        // Process delivers stdout and stderr independently. Capture evidence
        // here, before any WPF dispatch. Return true for bridge-only messages.
        internal bool Read(string line)
        {
            lock (sync)
            {
                if (line == null || finished) return false;
                bool menu = line.StartsWith("RT-MENU ", StringComparison.Ordinal);
                bool mod = line.StartsWith("RT-MOD ", StringComparison.Ordinal);
                if (line.Length > 512) return menu || mod;
                if (mod)
                {
                    if (Regex.IsMatch(line, @"\ART-MOD " + Version + @"\z")) version = line.Substring(7);
                    return true;
                }
                if (menu)
                {
                    if (port != 0) return true;
                    line = line.Substring(8);
                    if (line == "BEGIN") { Begin(); return true; }
                    if (!ready) return true;
                    var end = Regex.Match(line, @"\AEND (STOP|EXIT) ([0-9A-F]{8})\z");
                    if (end.Success)
                    {
                        int exit = unchecked((int)uint.Parse(end.Groups[2].Value, NumberStyles.HexNumber, CultureInfo.InvariantCulture));
                        FinishHost(exit, end.Groups[1].Value == "STOP");
                        ready = false;
                        return true;
                    }
                }
                else if (port == 0) return false;
                else if (line == "READY " + port.ToString(CultureInfo.InvariantCulture))
                {
                    Begin();
                    return false;
                }
                if (ready) Observe(line);
                else if (port != 0)
                {
                    // stderr may drain before the READY already written to stdout.
                    reason = Category(line) ?? reason;
                }
                return menu;
            }
        }

        static string Category(string line) =>
            Errors.FirstOrDefault(x => line.StartsWith(x, StringComparison.Ordinal));

        void Observe(string line)
        {
            if (line == Complete) { Completed = true; return; }
            if (port != 0 && line == Rollover)
            {
                ClearSession();
                Add("Session rollover");
                return;
            }
            var ended = Ended.Match(line);
            if (ended.Success)
            {
                level = Level(ended.Groups[1].Value);
                tick = Tick(ended.Groups[2].Value);
                engine = "0x" + ended.Groups[3].Value.ToUpperInvariant();
                const string again = ", started again";
                string text = ended.Groups[4].Value;
                bool retry = text.EndsWith(again, StringComparison.Ordinal);
                string detail = EngineReason(retry ? text.Substring(0, text.Length - again.Length) : text);
                if (detail != Unknown || reason != ShutdownTimeout) reason = detail;
                Add($"HOST ENDED {level} {tick} {engine} {reason}" + (retry ? again : ""));
                if (retry)
                {
                    Save(Restart, "pending");
                    engine = reason = Unknown;
                }
                else terminal = true;
                return;
            }
            if (terminal)
            {
                if (reason == Unknown && Category(line) == ShutdownTimeout) reason = ShutdownTimeout;
                return;
            }
            var campaign = Campaign.Match(line);
            var start = Starting.Match(line);
            if (campaign.Success || start.Success)
            {
                level = Level((campaign.Success ? campaign : start).Groups[1].Value);
                tick = campaign.Success ? Tick(campaign.Groups[2].Value) : Unknown;
                Add(campaign.Success ? $"CAMPAIGN {level} {tick}" : "Starting " + level);
                return;
            }
            reason = Category(line) ?? reason;
        }

        // Dedicated hosts are finalized only after WaitForExit() drains both
        // streams. A user stopping the server can race a real engine failure.
        internal string Finish(int exit, bool requested)
        {
            lock (sync)
            {
                if (finished || port == 0) return null;
                finished = true;
                return FinishHost(exit, requested);
            }
        }

        string FinishHost(int exit, bool requested)
        {
            if (!terminal && !CrashReports.IsCrash(exit))
            {
                if (!served || (exit == 0 && (Completed || requested))) return null;
            }
            return Save(terminal ? Failure : Unexpected, $"0x{unchecked((uint)exit):X8}");
        }

        string Save(string outcome, string exit)
        {
            string path = null;
            string message = outcome == Restart ? "The host attempted an automatic restart." : "The server ended unexpectedly.";
            try
            {
                string text = string.Join("\r\n", new[] {
                    Title, "Recorded UTC: " + DateTime.UtcNow.ToString("O", CultureInfo.InvariantCulture),
                    "Host: " + (port == 0 ? "Host Game" : "Dedicated server"), "Outcome: " + outcome,
                    "Server exit: " + exit, "Level: " + level, "Last reported tick: " + tick,
                    "Engine exit: " + engine, "Reason: " + reason, "Co-op version: " + version,
                    "Co-op build: " + build, "Launcher: " + Updates.Current,
                    "Windows: " + Environment.OSVersion.Version, "Recent server events:"
                }.Concat(events)) + "\r\n";
                path = reports.Save(text, true);
                message += " A server report is ready.";
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException || ex is InvalidDataException)
            {
                message += " Couldn’t save the server report.";
            }
            Recorded?.Invoke(path, message);
            return message;
        }

        // Revalidate the public fields of a saved ZIP. No timestamps, history,
        // arbitrary diagnostic strings or other archive contents reach GitHub.
        internal static string Draft(string[] lines)
        {
            if (lines.Length < 15 || lines.Length > 25 || lines[13] != "Recent server events:" || lines.Last() != "")
                throw new InvalidDataException("Unexpected server report.");
            string Field(int n, string key, Func<string, bool> valid)
            {
                if (!lines[n].StartsWith(key, StringComparison.Ordinal) || !valid(lines[n].Substring(key.Length)))
                    throw new InvalidDataException("Unrecognized server report field.");
                return lines[n];
            }
            bool Pattern(string s, string pattern) => Regex.IsMatch(s, @"\A(?:" + pattern + @")\z");
            var fields = new[] {
                Field(2, "Host: ", s => s == "Dedicated server" || s == "Host Game"),
                Field(3, "Outcome: ", s => s == Restart || s == Failure || s == Unexpected),
                Field(4, "Server exit: ", s => lines[3] == "Outcome: " + Restart ? s == "pending" : Pattern(s, Hex)),
                Field(5, "Level: ", s => s == Level(s)),
                Field(6, "Last reported tick: ", s => s == Tick(s)),
                Field(7, "Engine exit: ", s => Pattern(s, Hex) || s == Unknown),
                Field(8, "Reason: ", s => s == Unknown || Errors.Contains(s) || Pattern(s, "Exception " + Hex)
                    || (s.StartsWith("REJECT ", StringComparison.Ordinal) && Rejections.Contains(s.Substring(7)))),
                Field(9, "Co-op version: ", s => s == Unknown || Pattern(s, Version)),
                Field(10, "Co-op build: ", s => s == Unknown || Pattern(s, "[a-f0-9]{12}")),
                Field(11, "Launcher: ", s => Pattern(s, @"[0-9]{1,5}(?:\.[0-9]{1,5}){2}")),
                Field(12, "Windows: ", s => Pattern(s, @"[0-9]{1,6}(?:\.[0-9]{1,6}){1,3}"))
            };
            return CrashReports.Draft(Updates.Mod, "Rayman 2 Online server: " + fields[1].Substring(9),
                string.Join("\n", fields), "How many people were playing? What happened just before the server problem?");
        }
    }
}
