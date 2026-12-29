#nullable disable

namespace LootTracker.App.MapPricing
{
    using System;
    using System.Collections.Generic;
    using System.Linq;

    /// <summary>
    ///     A tablet sells for its best modifier: the table prices whole tablets with a modifier, so
    ///     prices do not add up. Modifiers become keys: prices in hundredths of a Chaos.
    /// </summary>
    internal sealed class CraftSale
    {
        /// <summary>Relative chance of a modifier within its affix.</summary>
        public Func<TabletMod, double> Weight { get; init; } = _ => 1;

        /// <summary>Price in Chaos of a tablet with the modifier.</summary>
        public Func<TabletMod, double, double> Price { get; init; }

        /// <summary>All prices the modifier can roll.</summary>
        public Func<TabletMod, IReadOnlyList<double>> Prices { get; init; }

        public double ExaltedPerChaos { get; init; }

        /// <summary>Price in Exalted of any normal and any magic tablet of the type.</summary>
        public double Normal { get; init; }

        public double Magic { get; init; }

        public int KeyOf(TabletMod mod, double roll) => (int)Math.Round(Price(mod, roll) * 100);

        /// <summary>Keys a new modifier can get, over all of its rolls.</summary>
        public (int Key, double Chance)[] Outcomes(TabletMod mod)
        {
            var prices = Prices(mod);
            if (prices.Count == 0) return [(0, 1.0)];
            // Two significant digits keep the number of different outcomes small.
            return prices.GroupBy(p => (int)Round(p * 100)).Select(g => (g.Key, (double)g.Count() / prices.Count)).ToArray();
        }

        /// <summary>Value in Exalted of a tablet left as it is.</summary>
        public double Value(int key, int rarity) => rarity switch
        {
            0 => Normal,
            1 => Math.Max(Magic, key / 100.0 * ExaltedPerChaos),
            _ => key / 100.0 * ExaltedPerChaos,
        };

        private static double Round(double value)
        {
            if (value < 100) return Math.Round(value);
            double unit = Math.Pow(10, Math.Floor(Math.Log10(value)) - 1);
            return Math.Round(value / unit) * unit;
        }
    }
}
