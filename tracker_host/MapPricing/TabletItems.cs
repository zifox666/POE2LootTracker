#nullable disable

namespace LootTracker.App.MapPricing
{
    using System;
    using System.Linq;

    internal sealed class TabletMod(string id, string name, string affix, string category)
    {
        public string Id { get; } = id;
        public string Name { get; } = name;
        public string Affix { get; } = affix;
        public string Category { get; } = category;
        public float MinRoll { get; init; }
        public float MaxRoll { get; init; }
    }

    /// <summary>Recognizes tablets and their modifiers.</summary>
    internal static class TabletItems
    {
        public static readonly string[] Types =
        [
            "Breach Tablet", "Expedition Tablet", "Delirium Tablet", "Ritual Tablet",
            "Irradiated Tablet", "Overseer Tablet", "Abyss Tablet", "Temple Tablet",
        ];

        public static readonly TabletMod[] Mods =
        [
            // --- Universal Base Prefixes (General) ---
            new("TowerDroppedItemRarityIncrease", "% increased Rarity of Items found in Map", "prefix", "General") { MinRoll = 8, MaxRoll = 12 },
            new("TowerMonsterEffectiveness", "Monsters have % increased Effectiveness", "prefix", "General") { MinRoll = 10, MaxRoll = 15 },
            new("TowerPackSizeIncrease", "% increased Pack Size in Map", "prefix", "General") { MinRoll = 5, MaxRoll = 7 },
            new("TowerMagicPackIncrease", "Map has % increased Magic Monsters", "prefix", "General") { MinRoll = 30, MaxRoll = 40 },
            new("TowerRarePackIncrease", "Map has % increased number of Rare Monsters", "prefix", "General") { MinRoll = 25, MaxRoll = 35 },
            new("TowerMonsterRarityIncrease", "Map has % increased Monster Rarity", "prefix", "General") { MinRoll = 15, MaxRoll = 20 },
            new("TowerDroppedGoldIncrease", "% increased Gold found in Map", "prefix", "General") { MinRoll = 25, MaxRoll = 35 },
            new("TowerExperienceGainIncrease", "% increased Experience gain in Map", "prefix", "General") { MinRoll = 12, MaxRoll = 18 },
            new("TowerRareChestCount", "Map contains additional Rare Chests", "prefix", "General") { MinRoll = 2, MaxRoll = 3 },
            new("TowerAdditionalStoneCircle", "Map contains an additional Summoning Circle", "prefix", "General") { MinRoll = 1, MaxRoll = 1 },
            new("TowerAdditionalExile", "Map is inhabited by an additional Rogue Exile", "prefix", "General") { MinRoll = 1, MaxRoll = 1 },
            new("TowerAdditionalAzmeriWisp", "Map contains an additional Azmeri Spirit", "prefix", "General") { MinRoll = 1, MaxRoll = 1 },
            new("TowerAdditionalEssence", "Map contains an additional Essence", "prefix", "General") { MinRoll = 1, MaxRoll = 1 },

            // --- Universal Base Suffixes (General) ---
            new("TowerMapDroppedMapsIncrease", "% increased Quantity of Waystones found in Map", "suffix", "General") { MinRoll = 30, MaxRoll = 40 },
            new("TowerAdditionalShrineChance", "Map has % increased chance to contain Shrines", "suffix", "General") { MinRoll = 70, MaxRoll = 100 },
            new("TowerAdditionalShrine", "Map contains an additional Shrine", "suffix", "General") { MinRoll = 1, MaxRoll = 1 },
            new("TowerAdditionalStrongboxChance", "Map has % increased chance to contain Strongboxes", "suffix", "General") { MinRoll = 70, MaxRoll = 100 },
            new("TowerAdditionalStrongbox", "Map contains an additional Strongbox", "suffix", "General") { MinRoll = 1, MaxRoll = 1 },
            new("TowerAdditionalEssenceChance", "Map has % increased chance to contain Essences", "suffix", "General") { MinRoll = 70, MaxRoll = 100 },
            new("TowerAdditionalSpiritChance", "Map has % increased chance to contain Azmeri Spirits", "suffix", "General") { MinRoll = 70, MaxRoll = 100 },
            new("TowerAdditionalExileChance", "Map has % increased chance to contain Rogue Exiles", "suffix", "General") { MinRoll = 70, MaxRoll = 100 },
            new("TowerStoneCircleChance", "Map has % increased chance to contain a Summoning Circle", "suffix", "General") { MinRoll = 70, MaxRoll = 100 },
            new("TowerMapAdditionalModifier", "Map has additional random Modifiers", "suffix", "General") { MinRoll = 1, MaxRoll = 1 },
            new("TowerMapAdditionalUniqueMonsterModifier", "Unique Monsters have 1 additional Rare Modifiers", "suffix", "General") { MinRoll = 1, MaxRoll = 1 },
            new("TowerRareAdditionalModChance", "Rare Monsters in Map have a % Surpassing chance to have an additional Modifier", "suffix", "General") { MinRoll = 50, MaxRoll = 80 },

            // --- Overseer Tablet Specific Suffixes ---
            new("TowerMapBossRarity", "% increased Rarity of Items dropped by Map Bosses", "suffix", "Overseer") { MinRoll = 35, MaxRoll = 60 },
            new("TowerMapBossQuantity", "% increased Quantity of Items dropped by Map Bosses", "suffix", "Overseer") { MinRoll = 13, MaxRoll = 20 },
            new("TowerMapBossExperience", "Map Bosses grant % increased Experience", "suffix", "Overseer") { MinRoll = 40, MaxRoll = 80 },
            new("TowerMapBossWaystoneChance", "% increased Quantity of Waystones dropped by Map Bosses", "suffix", "Overseer") { MinRoll = 18, MaxRoll = 30 },
            new("TowerMapBossAdditionalStrongbox", "Map contains additional Strongboxes", "suffix", "Overseer") { MinRoll = 1, MaxRoll = 2 },
            new("TowerMapBossAdditionalShrine", "Map contains additional Shrines", "suffix", "Overseer") { MinRoll = 1, MaxRoll = 2 },
            new("TowerMapBossAdditionalEssence", "Map contains additional Essences", "suffix", "Overseer") { MinRoll = 1, MaxRoll = 2 },
            new("TowerMapBossAdditionalSpirit", "Map contains additional Azmeri Spirits", "suffix", "Overseer") { MinRoll = 1, MaxRoll = 2 },

            // --- Temple Tablet (Incursion) Specific Suffixes ---
            new("TowerIncursionPackSize", "% increased Pack Size for Monsters around Vaal Beacons in Map", "suffix", "Temple") { MinRoll = 10, MaxRoll = 30 },
            new("TowerIncursionExtraPacks", "1 extra packs of Monsters around Vaal Beacons in Map", "suffix", "Temple") { MinRoll = 1, MaxRoll = 1 },
            new("TowerIncursionExtraPacksChance", "% chance for an extra packs of Monsters around Vaal Beacons in Map", "suffix", "Temple") { MinRoll = 30, MaxRoll = 60 },
            new("TowerIncursionSecondaryEncounters", "% increased chance Vaal Beacons summon additional Monsters in Map", "suffix", "Temple") { MinRoll = 25, MaxRoll = 50 },
            new("TowerIncursionTokenChance", "% chance to gain an additional Crystal from Vaal Beacons in Map", "suffix", "Temple") { MinRoll = 5, MaxRoll = 10 },
            new("TowerIncursionBossChance", "% chance to add a Vaal Beacon Unique Monster to the Map", "suffix", "Temple") { MinRoll = 10, MaxRoll = 25 },
            new("TowerIncursionRareChestChance", "% increased chance Vaal Beacon Chests are Rare in Map", "suffix", "Temple") { MinRoll = 30, MaxRoll = 60 },

            // --- Breach Tablet Specific Suffixes ---
            new("TowerBreachHivebloodQuantity", "% increased Quantity of Hiveblood found in Map", "suffix", "Breach") { MinRoll = 30, MaxRoll = 60 },
            new("TowerBreachWombgiftQuantity", "% increased Quantity of Wombgifts found in Map", "suffix", "Breach") { MinRoll = 30, MaxRoll = 60 },
            new("TowerBreachWombgiftLevelChance", "Wombgifts have % chance to drop one Level higher in Map", "suffix", "Breach") { MinRoll = 10, MaxRoll = 30 },
            new("TowerBreachBossChance", "Unstable Breaches in Map have % increased chance to contain Vruun, Marshal of Xesht", "suffix", "Breach") { MinRoll = 20, MaxRoll = 50 },
            new("TowerBreachAdditionalRares", "Unstable Breaches in Map spawn additional Rare Monsters when Stabilised", "suffix", "Breach") { MinRoll = 1, MaxRoll = 2 },
            new("TowerBreachRareMonsterPotency", "% increased Effectiveness of Rare Breach Monsters in Map", "suffix", "Breach") { MinRoll = 5, MaxRoll = 20 },
            new("TowerBreachMonsterQuantity", "Breaches in Map have % increased Pack Size", "suffix", "Breach") { MinRoll = 5, MaxRoll = 15 },

            // --- Delirium Tablet Specific Suffixes ---
            new("TowerDeliriumMonsterSplinterIncrease", "% increased Stack size of Simulacrum Splinters found in Map", "suffix", "Delirium") { MinRoll = 15, MaxRoll = 30 },
            new("TowerDeliriumFogDissipationDelayNew", "Delirium Fog in Map lasts additional seconds before dissipating", "suffix", "Delirium") { MinRoll = 6, MaxRoll = 12 },
            new("TowerDeliriumFogPersistence", "Delirium Fog in Map dissipates % slower", "suffix", "Delirium") { MinRoll = 20, MaxRoll = 30 },
            new("TowerDeliriumDifficultyIncrease", "Delirium Fog in Map applies % increased Deliriousness to Players", "suffix", "Delirium") { MinRoll = 15, MaxRoll = 30 },
            new("TowerDeliriumPackSizeIncrease", "Delirium Monsters in Map have % increased Pack Size", "suffix", "Delirium") { MinRoll = 15, MaxRoll = 30 },
            new("TowerDeliriumDoodadsIncrease", "Delirium Fog in Map spawns % increased Fracturing Mirrors", "suffix", "Delirium") { MinRoll = 15, MaxRoll = 30 },
            new("TowerDeliriumRareMonsterPause", "Slaying Rare Monsters in Map pauses the Delirium Mirror Timer for seconds", "suffix", "Delirium") { MinRoll = 3, MaxRoll = 5 },
            new("TowerDeliriumBossChance", "Delirium Encounters in Map are % more likely to spawn Unique Bosses", "suffix", "Delirium") { MinRoll = 15, MaxRoll = 30 },
            new("TowerDeliriumAdditionalShardsChance", "Delirium Fog in Map spawns % increased MirrorShards", "suffix", "Delirium") { MinRoll = 12, MaxRoll = 26 },

            // --- Ritual Tablet Specific Suffixes ---
            new("TowerRitualTributeIncrease", "Monsters Sacrificed at Ritual Altars in Map grant % increased Tribute", "suffix", "Ritual") { MinRoll = 18, MaxRoll = 30 },
            new("TowerRitualRerollCostIncrease", "Rerolling Favours at Ritual Altars in Map costs % reduced Tribute", "suffix", "Ritual") { MinRoll = 20, MaxRoll = 30 },
            new("TowerRitualDeferCostIncrease", "Deferring Favours at Ritual Altars in Map costs % reduced Tribute", "suffix", "Ritual") { MinRoll = 20, MaxRoll = 30 },
            new("TowerRitualDeferSpeed", "Favours Deferred at Ritual Altars in Map reappear % sooner", "suffix", "Ritual") { MinRoll = 25, MaxRoll = 40 },
            new("TowerRitualAdditionalReroll", "Ritual Altars in Map allow rerolling Favours additional times", "suffix", "Ritual") { MinRoll = 1, MaxRoll = 3 },
            new("TowerRitualChanceForNoCost", "Favours Rerolled at Ritual Altars in Map have % chance to cost no Tribute", "suffix", "Ritual") { MinRoll = 3, MaxRoll = 6 },
            new("TowerRitualRareMonsters", "Revived Monsters from Ritual Altars in Map have % increased chance to be Magic", "suffix", "Ritual") { MinRoll = 35, MaxRoll = 70 },
            new("TowerRitualMagicMonsters", "Revived Monsters from Ritual Altars in Map have % increased chance to be Rare", "suffix", "Ritual") { MinRoll = 25, MaxRoll = 40 },
            new("TowerRitualOmenChance", "Ritual Favours in Map have % increased chance to be Omens", "suffix", "Ritual") { MinRoll = 35, MaxRoll = 70 },

            // --- Abyss Tablet Specific Suffixes ---
            new("TowerAbyssMonsterIncrease", "Abysses in Map spawn % increased Monsters", "suffix", "Abyss") { MinRoll = 20, MaxRoll = 30 },
            new("TowerAbyssRareMonsterIncrease", "additional Rare Monsters are spawned from Abysses in Map", "suffix", "Abyss") { MinRoll = 2, MaxRoll = 3 },
            new("TowerAbyssEffectivenessPerChasm", "Abyssal Monsters have % increased Effectiveness for each closed Pit, up to 100%", "suffix", "Abyss") { MinRoll = 8, MaxRoll = 12 },
            new("TowerAbyssDepthsChance", "Abysses in Map have % increased chance to lead to an Abyssal Depths", "suffix", "Abyss") { MinRoll = 10, MaxRoll = 20 },
            new("TowerAbyssAdditionalChance", "Map contains an additional Abyss", "suffix", "Abyss") { MinRoll = 1, MaxRoll = 1 },
            new("TowerAbyssIncreasedRewards", "Abyss Pits in Map are twice as likely to have Rewards", "suffix", "Abyss"),
            new("TowerAbyss4AdditionalChance", "Map has % chance to contain four additional Abysses", "suffix", "Abyss") { MinRoll = 20, MaxRoll = 40 },
            new("TowerAbyssExtraModifiers", "% increased chance for Abyssal monsters in Map to have Abyssal Modifiers", "suffix", "Abyss") { MinRoll = 20, MaxRoll = 30 },
            new("TowerAbyssExtraTickets", "% increased chance for Desecrated Currency from Abysses in Map", "suffix", "Abyss") { MinRoll = 20, MaxRoll = 30 },
            new("TowerAbyssEnhancedMonstersPerChasm", "Abyssal Monsters in Map have increased Difficulty and Reward for each closed Pit", "suffix", "Abyss"),

            // --- Expedition Tablet Specific Suffixes ---
            new("TowerExpeditionExplosionRadius", "% increased Expedition Explosive Area of Effect in Map", "suffix", "Expedition") { MinRoll = 5, MaxRoll = 10 },
            new("TowerExpeditionLogbookIncrease", "% increased Quantity of Expedition Logbooks dropped by Runic Monsters in Map", "suffix", "Expedition") { MinRoll = 15, MaxRoll = 25 },
            new("TowerExpeditionRunicMonsters", "Map contains % increased number of Runic Monster Markers", "suffix", "Expedition") { MinRoll = 15, MaxRoll = 25 },
            new("TowerExpeditionIncreasedVerisium", "Monsters from Verisium Remnants drop % increased Verisium", "suffix", "Expedition") { MinRoll = 15, MaxRoll = 25 },
            new("TowerExpeditionUnearthedRares", "The first # unearthed Runic Monsters will be Rare Monsters in Map", "suffix", "Expedition") { MinRoll = 1, MaxRoll = 2 },
            new("TowerExpeditionAdditionalSentinels", "Expeditions contain # Additional Verisium Sentries in Map", "suffix", "Expedition") { MinRoll = 1, MaxRoll = 2 },
            new("TowerExpeditionIncreasedMonsterRarity", "% increased Expedition Monster Rarity in Map", "suffix", "Expedition") { MinRoll = 15, MaxRoll = 25 },
            new("TowerExpeditionFrozenBosses", "Expeditions contain # Additional Bosses encased in ice in Map", "suffix", "Expedition") { MinRoll = 1, MaxRoll = 1 },
            new("TowerExpeditionBuriedStrongboxes", "Expeditions contain # buried Strongboxes in Map", "suffix", "Expedition") { MinRoll = 1, MaxRoll = 2 },
            new("TowerExpeditionVaalRemnants", "Expeditions contain # Vaal Relics in Map", "suffix", "Expedition") { MinRoll = 1, MaxRoll = 2 },
            new("TowerExpeditionChanceForVerisiumRemnant", "Expeditions have +% Surpassing chance to contain an additional Verisium Remnant", "suffix", "Expedition") { MinRoll = 30, MaxRoll = 40 },
            new("TowerExpeditionChanceForTwinnedElites", "Expeditions have +% Surpassing chance to Duplicate Runic Monsters in Map", "suffix", "Expedition") { MinRoll = 30, MaxRoll = 40 },
            new("TowerExpedition2RunicModPassoverChance", "Verisium Remnants have +% chance to add an additional Runic Modifier in Map", "suffix", "Expedition") { MinRoll = 25, MaxRoll = 35 },
            new("TowerExpeditionRelicModEffect", "% increased Effect of Expedition Remnants in Map", "suffix", "Expedition") { MinRoll = 12, MaxRoll = 18 },
            new("TowerExpeditionRareMonsters", "% increased number of Rare Expedition Monsters in Map", "suffix", "Expedition") { MinRoll = 25, MaxRoll = 35 },
            new("TowerExpeditionRelicIncrease", "Expeditions in Map have +Remnants", "suffix", "Expedition") { MinRoll = 1, MaxRoll = 2 },
            new("TowerExpeditionExplosionPlacement", "% increased Expedition Explosive Placement Range in Map", "suffix", "Expedition") { MinRoll = 10, MaxRoll = 20 },
            new("TowerExpeditionArtifactIncrease", "% increased quantity of Expedition Artifacts dropped by Monsters in Map", "suffix", "Expedition") { MinRoll = 15, MaxRoll = 30 },
        ];

        private static readonly TabletMod[] Definitions = Mods
            .OrderByDescending(d => d.Id.Length).ToArray();

        public static bool IsTablet(string path) =>
            path.Contains("TowerAugment", StringComparison.OrdinalIgnoreCase) || path.Contains("Tablet", StringComparison.OrdinalIgnoreCase);

        public static string Identify(string name, string path, string internalName)
        {
            foreach (var type in Types)
            {
                var key = type.Split(' ')[0];
                if (name?.Contains(key, StringComparison.OrdinalIgnoreCase) == true ||
                    path.Contains(key, StringComparison.OrdinalIgnoreCase) ||
                    internalName?.Contains(key, StringComparison.OrdinalIgnoreCase) == true)
                    return type;
            }

            if (path.Contains("MapBoss", StringComparison.OrdinalIgnoreCase)) return "Overseer Tablet";
            if (path.Contains("Incursion", StringComparison.OrdinalIgnoreCase)) return "Temple Tablet";
            if (path.Contains("GenericAugment", StringComparison.OrdinalIgnoreCase)) return "Irradiated Tablet";
            return "";
        }

        public static TabletMod Resolve(string name)
        {
            if (string.IsNullOrEmpty(name)) return null;
            return Definitions.FirstOrDefault(d => name.Contains(d.Id, StringComparison.OrdinalIgnoreCase)
                || (d.Id.StartsWith("Tower", StringComparison.Ordinal) &&
                    name.AsSpan().Contains(d.Id.AsSpan(5), StringComparison.OrdinalIgnoreCase)));
        }

        /// <summary>Absolute value a modifier rolled, 0 when it has none.</summary>
        public static double Roll((float first, float second) values) =>
            float.IsFinite(values.first) && values.first != 0 ? Math.Abs(values.first)
            : float.IsFinite(values.second) ? Math.Abs(values.second) : 0;
    }
}
