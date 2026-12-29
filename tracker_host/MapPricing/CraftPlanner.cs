#nullable disable

namespace LootTracker.App.MapPricing
{
    using System;
    using System.Collections.Generic;
    using System.Linq;

    internal enum CraftStep { Sell, Transmute, Augment, Alchemy, RegalExalt, Exalt, Chaos }

    /// <param name="Step">Next currency to use.</param>
    /// <param name="Clicks">How often to use it (each currency once for <see cref="CraftStep.RegalExalt"/>).</param>
    /// <param name="Cost">Expected currency spent from here on, in Exalted.</param>
    /// <param name="Value">Expected value of the result, in Exalted.</param>
    /// <param name="Now">Value of the item as it is, in Exalted.</param>
    internal readonly record struct CraftAdvice(CraftStep Step, int Clicks = 0, double Cost = 0, double Value = 0, double Now = 0)
    {
        public double Gain => Value - Cost;
    }

    /// <summary>Currency prices in Exalted. All zero when prices are unknown.</summary>
    internal readonly record struct CraftPrices(double Transmute, double Augment, double Alchemy, double Regal, double Exalt, double Chaos)
    {
        public bool Known => Transmute > 0 && Augment > 0 && Alchemy > 0 && Regal > 0 && Exalt > 0 && Chaos > 0;
    }

    /// <summary>
    ///     Picks the next crafting step for one tablet type: the one with the highest expected value after
    ///     costs. Modifier pools and families follow poe2db.tw.
    /// </summary>
    internal sealed class CraftPlanner
    {
        private const int AffixLimit = 2;
        private readonly CraftSale sale;
        private readonly CraftPrices prices;
        private readonly List<TabletMod> prefixes, suffixes;
        private readonly Dictionary<TabletMod, double> weights;

        // One bit per modifier family: an item never has two modifiers of the same family.
        private readonly Dictionary<TabletMod, ulong> families = new();
        private readonly ulong prefixFamilies, suffixFamilies;

        // Known from older items, but no longer in any tablet's pool.
        private static readonly HashSet<string> Retired =
        [
            "TowerRareAdditionalModChance", "TowerAbyssEnhancedMonstersPerChasm", "TowerExpeditionRelicModEffect",
            "TowerExpeditionRareMonsters", "TowerExpeditionRelicIncrease", "TowerExpeditionExplosionPlacement",
            "TowerExpeditionArtifactIncrease",
        ];

        // Modifiers sharing a family; every other modifier is its own.
        private static readonly Dictionary<string, string> SharedFamily = new()
        {
            ["TowerStoneCircleChance"] = "TowerAdditionalStoneCircle",
            ["TowerAdditionalExileChance"] = "TowerAdditionalExile",
            ["TowerAdditionalEssenceChance"] = "TowerAdditionalEssence",
            ["TowerAdditionalShrineChance"] = "TowerAdditionalShrine",
            ["TowerAdditionalStrongboxChance"] = "TowerAdditionalStrongbox",
            ["TowerIncursionExtraPacksChance"] = "TowerIncursionExtraPacks",
        };

        public CraftPlanner(string type, CraftSale sale, CraftPrices prices)
        {
            this.sale = sale;
            this.prices = prices;
            var pool = TabletItems.Mods
                .Where(m => (m.Category == "General" || m.Category + " Tablet" == type) && !Retired.Contains(m.Id)).ToList();
            var bits = new Dictionary<string, ulong>();
            foreach (var mod in pool)
            {
                var family = SharedFamily.GetValueOrDefault(mod.Id, mod.Id);
                if (!bits.TryGetValue(family, out var bit)) bits[family] = bit = 1UL << bits.Count;
                families[mod] = bit;
                if (mod.Affix == "prefix") prefixFamilies |= bit;
                else suffixFamilies |= bit;
            }
            prefixes = pool.Where(m => m.Affix == "prefix").ToList();
            suffixes = pool.Where(m => m.Affix != "prefix").ToList();
            weights = pool.ToDictionary(m => m, m => Math.Max(1e-6, sale.Weight(m)));
        }

        /// <param name="rarity">0 normal, 1 magic, 2 rare.</param>
        /// <param name="mods">Explicit modifiers; unknown ones as null definitions.</param>
        /// <param name="minGain">Least expected profit in Exalted for touching the item at all.</param>
        public CraftAdvice Advise(int rarity, IReadOnlyList<(TabletMod Def, double Roll)> mods, double minGain = 0)
        {
            int have = 0, pre = 0, suf = 0, unknown = 0;
            ulong taken = 0;
            foreach (var (def, roll) in mods)
            {
                if (def == null) { unknown++; continue; }
                have = Math.Max(have, sale.KeyOf(def, roll));
                taken |= Family(def);
                if (def.Affix == "prefix") pre++;
                else suf++;
            }

            var stop = Stop(have, rarity);
            stop = stop with { Now = stop.Value };
            var best = Options();
            return best.Gain > stop.Gain + Math.Max(minGain, 1e-9) ? best with { Now = stop.Value } : stop;

            CraftAdvice Options()
            {
                if (rarity == 0)
                {
                    var magic = Magic();
                    return Best(Alchemy(), magic with { Cost = magic.Cost + prices.Transmute + prices.Augment });
                }

                int limit = rarity == 1 ? 1 : AffixLimit;
                int openPre = Math.Max(0, limit - pre), openSuf = Math.Max(0, limit - suf);
                while (unknown-- > 0)
                {
                    if (openPre > 0) openPre--;
                    else if (openSuf > 0) openSuf--;
                }

                int open = openPre + openSuf;
                if (rarity == 1)
                {
                    if (open == 0) return Best(Alchemy(), Finish(have, taken));
                    if (open > 1)
                    {
                        var magic = Magic();
                        return Best(Alchemy(), magic with { Step = CraftStep.Augment, Cost = magic.Cost + prices.Augment });
                    }

                    // One modifier is known: weigh every tablet the augmentation can lead to.
                    double cost = prices.Augment, value = 0;
                    foreach (var (mod, share) in Free(openPre > 0, taken))
                    foreach (var (key, q) in Outcomes(mod))
                    {
                        var next = AfterMagic(Math.Max(have, key), taken | Family(mod));
                        cost += q * share * next.Cost;
                        value += q * share * next.Value;
                    }
                    return Best(Alchemy(), new(CraftStep.Augment, 1, cost, value));
                }

                if (open > 0) return Fill(CraftStep.Exalt, open, have, taken, openPre, openSuf, open * prices.Exalt);

                // Chaos removes one random modifier and adds one to the slot that opened.
                var chaos = new CraftAdvice(CraftStep.Chaos, 1, prices.Chaos);
                for (int i = 0; i < mods.Count; i++)
                {
                    int left = 0;
                    ulong blocked = 0;
                    for (int j = 0; j < mods.Count; j++)
                    {
                        if (j == i || mods[j].Def == null) continue;
                        left = Math.Max(left, sale.KeyOf(mods[j].Def, mods[j].Roll));
                        blocked |= Family(mods[j].Def);
                    }
                    bool isPrefix = mods[i].Def?.Affix == "prefix";
                    var after = mods[i].Def == null ? Stop(left, 2)
                        : Fill(CraftStep.Chaos, 1, left, blocked, isPrefix ? 1 : 0, isPrefix ? 0 : 1, 0);
                    chaos = chaos with { Value = chaos.Value + (after.Value / mods.Count) };
                }
                return chaos;
            }
        }

        private ulong Family(TabletMod mod) => mod == null ? 0 : families.GetValueOrDefault(mod);

        private readonly Dictionary<(bool, ulong), List<(TabletMod Mod, double Share)>> pools = new();

        // Modifiers an affix can still get, with their chances.
        private List<(TabletMod Mod, double Share)> Free(bool prefix, ulong taken)
        {
            taken &= prefix ? prefixFamilies : suffixFamilies;
            if (pools.TryGetValue((prefix, taken), out var known)) return known;
            var free = (prefix ? prefixes : suffixes).Where(m => (families[m] & taken) == 0).ToList();
            double sum = free.Sum(m => weights[m]);
            return pools[(prefix, taken)] = free.Select(m => (m, weights[m] / sum)).ToList();
        }

        private static CraftAdvice Best(CraftAdvice a, CraftAdvice b) => b.Gain > a.Gain ? b : a;

        private CraftAdvice Stop(int key, int rarity) =>
            new(CraftStep.Sell, Value: sale.Value(key, rarity));

        private CraftAdvice? alchemyPlan, magicPlan;

        private CraftAdvice Alchemy() =>
            alchemyPlan ??= Fill(CraftStep.Alchemy, 1, 0, 0, AffixLimit, AffixLimit, prices.Alchemy);

        // Outlook of a magic tablet with two modifiers still to be seen, without the cost of getting them.
        private CraftAdvice Magic()
        {
            if (magicPlan is { } known) return known;
            double cost = 0, value = 0;
            foreach (var (p, pShare) in Free(true, 0))
            foreach (var (s, sShare) in Free(false, families[p]))
            foreach (var (pk, pq) in Outcomes(p))
            foreach (var (sk, sq) in Outcomes(s))
            {
                var next = AfterMagic(Math.Max(pk, sk), families[p] | families[s]);
                double q = pShare * sShare * pq * sq;
                cost += q * next.Cost;
                value += q * next.Value;
            }
            magicPlan = new(CraftStep.Transmute, 1, cost, value);
            return magicPlan.Value;
        }

        private CraftAdvice AfterMagic(int have, ulong taken) =>
            Best(Stop(have, 1), Best(Alchemy(), Finish(have, taken)));

        private readonly Dictionary<(int, ulong), double> finished = new();

        private CraftAdvice Finish(int have, ulong taken) =>
            Fill(CraftStep.RegalExalt, 1, have, taken, 1, 1, prices.Regal + prices.Exalt);

        // Result of filling the open slots of a tablet that ends up rare.
        private CraftAdvice Fill(CraftStep step, int clicks, int have, ulong taken, int openPrefixes, int openSuffixes, double cost)
        {
            bool keep = openPrefixes == 1 && openSuffixes == 1;
            double value = 0;
            if (!keep || !finished.TryGetValue((have, taken), out value))
            {
                foreach (var ((key, used), p) in Draw(true, taken, openPrefixes))
                {
                    int with = Math.Max(have, key);
                    foreach (var ((key2, _), p2) in Draw(false, taken | used, openSuffixes))
                    {
                        value += p * p2 * sale.Value(Math.Max(with, key2), 2);
                    }
                }
                if (keep) finished[(have, taken)] = value;
            }
            return new(step, clicks, cost, value);
        }

        private static readonly Dictionary<(int, ulong), double> Nothing = new() { [(0, 0)] = 1 };
        private readonly Dictionary<(bool, ulong, int), Dictionary<(int Key, ulong Used), double>> draws = new();

        // Keys after adding `count` (at most two) modifiers, with the families they block on the other affix.
        private Dictionary<(int Key, ulong Used), double> Draw(bool prefix, ulong taken, int count)
        {
            if (count == 0) return Nothing;
            taken &= prefix ? prefixFamilies : suffixFamilies;
            if (draws.TryGetValue((prefix, taken, count), out var result)) return result;
            draws[(prefix, taken, count)] = result = new();
            ulong other = prefix ? suffixFamilies : 0;
            void Add(int key, ulong used, double p) => result[(key, used & other)] = result.GetValueOrDefault((key, used & other)) + p;
            foreach (var (first, share) in Free(prefix, taken))
            {
                var rest = count == 1 ? null : Free(prefix, taken | families[first]);
                foreach (var (key, q) in Outcomes(first))
                {
                    if (rest == null) { Add(key, families[first], q * share); continue; }
                    foreach (var (second, share2) in rest)
                    foreach (var (key2, q2) in Outcomes(second))
                        Add(Math.Max(key, key2), families[first] | families[second], q * q2 * share * share2);
                }
            }
            return result;
        }

        private readonly Dictionary<TabletMod, (int, double)[]> outcomes = new();

        private (int Key, double Chance)[] Outcomes(TabletMod mod) =>
            outcomes.TryGetValue(mod, out var known) ? known : outcomes[mod] = sale.Outcomes(mod);
    }
}
