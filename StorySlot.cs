using System;

namespace RayTogether
{
    // Display only. The mod revalidates the campaign when the server starts.
    public sealed class StorySlot
    {
        public int Number { get; set; }
        public string State { get; set; }
        public string Identity { get; set; }
        public string Level { get; set; }
        public int? Lums { get; set; }
        public long Saved { get; set; }

        public bool Playable => State == "continue" || State == "new" || State == "quick";
        public string Title => State switch
        {
            "continue" => $"{Number}   •   {Level}",
            "new" => $"{Number}   •   New story",
            "complete" => $"{Number}   •   Story complete",
            "quick" => "Quick Play",
            _ => $"{Number}   •   Check save"
        };

        public string Detail
        {
            get
            {
                if (State == "quick") return "No story save";
                if (State == "new") return "Empty";
                if (State == "unreadable") return "Unable to read save";
                string progress = Lums.HasValue ? $"{Lums.Value / 10m:0.#}% of Lums   •   " : "";
                return progress + "Saved " + DateTimeOffset.FromUnixTimeSeconds(Saved).LocalDateTime.ToString("g");
            }
        }

        public override string ToString() => Title + "   " + Detail;
    }
}
