#nullable disable

namespace LootTracker.App.MapPricing
{
    using System;
    using System.Collections.Generic;
    using System.IO;
    using System.Linq;
    using Newtonsoft.Json;

    /// <summary>
    ///     Prices of rare tier 15 and 16 waystones by the least values of their five properties, in the
    ///     order monster effectiveness, monster rarity, item rarity, pack size, waystone drop chance.
    /// </summary>
    internal sealed class WaystonePrices(string file) : PriceTable(file, "waystones")
    {
        public const int Properties = 5;

        private sealed class Table
        {
            [JsonProperty("version")] public int Version { get; set; }
            [JsonProperty("league")] public string League { get; set; } = "";
            [JsonProperty("prices")] public Dictionary<string, Row> Prices { get; set; } = [];
        }

        private sealed class Row
        {
            [JsonProperty("price")] public double Price { get; set; }
            [JsonProperty("quotedAt")] public DateTime QuotedAt { get; set; }
        }

        private volatile Dictionary<(int Tier, bool Corrupted), List<(int[] Least, double Chaos)>> groups = new();

        public override int Count => groups.Sum(g => g.Value.Count);

        protected override void Clear() => groups = new();

        /// <summary>Price in Chaos of the dearest listed combination the waystone satisfies, and that combination.</summary>
        public (double Chaos, int[] Least) Find(int tier, bool corrupted, int[] values)
        {
            (double Chaos, int[] Least) best = (0, null);
            if (groups.TryGetValue((tier, corrupted), out var rows))
                foreach (var (least, chaos) in rows)
                    if (Covers(values, least) && (chaos > best.Chaos || (chaos == best.Chaos && least.Sum() > best.Least.Sum())))
                        best = (chaos, least);
            return best;
        }

        private static bool Covers(int[] values, int[] least)
        {
            for (int i = 0; i < Properties; i++)
                if (values[i] < least[i]) return false;
            return true;
        }

        protected override (string League, DateTime Quoted) Read(string json)
        {
            var table = JsonConvert.DeserializeObject<Table>(json);
            if (table is not { Version: 1 } || table.Prices.Count == 0) throw new InvalidDataException("Unexpected price table");
            var rows = new List<(int Tier, bool Corrupted, int[] Least, double Chaos)>();
            foreach (var (key, row) in table.Prices)
            {
                var parts = key.Split(':');
                // Longer keys carry a further condition that is not known here.
                if (parts.Length != 2 + Properties || row.Price <= 0) continue;
                var numbers = parts.Select(int.Parse).ToArray();
                rows.Add((numbers[0], numbers[1] == 1, numbers[2..], row.Price));
            }

            if (rows.Count == 0) throw new InvalidDataException("Empty price table");
            groups = rows.GroupBy(r => (r.Tier, r.Corrupted)).ToDictionary(g => g.Key, g => g.Select(r =>
                // Whatever satisfies a stricter combination satisfies this one too, so it cannot cost more.
                (r.Least, g.Where(o => Covers(o.Least, r.Least)).Min(o => o.Chaos))).ToList());
            return (table.League, table.Prices.Values.Max(r => r.QuotedAt).ToUniversalTime());
        }
    }
}
