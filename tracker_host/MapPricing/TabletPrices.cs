#nullable disable

namespace LootTracker.App.MapPricing
{
    using System;
    using System.Collections.Generic;
    using System.IO;
    using System.Linq;
    using Newtonsoft.Json;

    /// <summary>Prices of tablets by modifier and roll.</summary>
    internal sealed class TabletPrices(string file) : PriceTable(file, "affixes")
    {
        public sealed class Entry
        {
            /// <summary>Price in Chaos by absolute roll, ascending.</summary>
            public List<(double Roll, double Chaos)> Prices { get; init; }

            /// <summary>Distinct sellers listing the modifier.</summary>
            public int Sellers { get; init; }

            public double At(double roll) =>
                Prices.Count == 0 ? 0 : Prices.MinBy(p => Math.Abs(p.Roll - roll)).Chaos;
        }

        private sealed class Table
        {
            [JsonProperty("version")] public int Version { get; set; }
            [JsonProperty("league")] public string League { get; set; } = "";
            [JsonProperty("quotedAt")] public DateTime QuotedAt { get; set; }
            [JsonProperty("items")] public List<Row> Items { get; set; } = [];
        }

        private sealed class Row
        {
            [JsonProperty("baseType")] public string BaseType { get; set; } = "";
            [JsonProperty("modId")] public string ModId { get; set; } = "";
            [JsonProperty("transform")] public string Transform { get; set; }
            [JsonProperty("sellers")] public int Sellers { get; set; }
            [JsonProperty("prices")] public Dictionary<string, double?> Prices { get; set; } = [];
        }

        private volatile Dictionary<(string Type, string Id), Entry> entries = new();

        public override int Count => entries.Count;

        protected override void Clear() => entries = new();

        public Entry Find(string type, string id) => entries.GetValueOrDefault((type, id));

        /// <summary>
        ///     Estimated spawn weights of a type's modifiers from how many sellers list them. General
        ///     prefixes are pooled over all types. Valuable modifiers get listed more often than they
        ///     roll, so they never count for more than the most common cheap one.
        /// </summary>
        public Func<TabletMod, double> Weights(string type)
        {
            var table = entries;
            var own = table.Where(e => e.Key.Type == type).ToDictionary(e => e.Key.Id, e => e.Value);
            if (own.Count == 0) return _ => 1;
            static double Top(Entry e) => e.Prices.Count == 0 ? 0 : e.Prices.Max(p => p.Chaos);
            var pooled = table.GroupBy(e => e.Key.Id).ToDictionary(g => g.Key, g => (double)g.Sum(e => e.Value.Sellers));
            double cheap = 2 * own.Values.Select(Top).Order().ElementAt(own.Count / 2);
            double cap = own.Values.Where(e => Top(e) <= cheap).Max(e => e.Sellers);
            return mod => mod.Affix == "prefix" ? pooled.GetValueOrDefault(mod.Id) + 10
                : !own.TryGetValue(mod.Id, out var entry) ? 3
                : (Top(entry) > cheap ? Math.Min(entry.Sellers, cap) : entry.Sellers) + 3;
        }

        protected override (string League, DateTime Quoted) Read(string json)
        {
            var table = JsonConvert.DeserializeObject<Table>(json);
            if (table is not { Version: 1 } || table.Items.Count == 0) throw new InvalidDataException("Unexpected price table");
            var result = new Dictionary<(string, string), Entry>();
            foreach (var row in table.Items)
            {
                var def = TabletItems.Resolve(row.ModId);
                if (def == null) continue;
                var prices = row.Prices.Where(p => p.Value is > 0)
                    .Select(p => (Roll: Math.Abs(double.Parse(p.Key, System.Globalization.CultureInfo.InvariantCulture)), Chaos: p.Value.Value))
                    .Where(p => row.Transform != "divideBy100" || p.Roll == Math.Floor(p.Roll))
                    .OrderBy(p => p.Roll).ToList();
                result[(row.BaseType, def.Id)] = new Entry { Prices = prices, Sellers = row.Sellers };
            }
            entries = result;
            return (table.League, table.QuotedAt.ToUniversalTime());
        }
    }
}
