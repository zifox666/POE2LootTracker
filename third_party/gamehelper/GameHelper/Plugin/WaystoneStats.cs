namespace GameHelper.Plugin
{
    using System;
    using System.Linq;
    using System.Text.RegularExpressions;
    using GameHelper.RemoteEnums;
    using GameHelper.RemoteObjects.Components;
    using GameHelper.RemoteObjects.States.InGameStateObjects;
    using GameOffsets.Objects.Components;

    /// <summary>The five properties shown on a waystone, in percent.</summary>
    public readonly record struct WaystoneStats(int Effectiveness, int MonsterRarity, int ItemRarity, int PackSize, int DropChance)
    {
        public static bool IsWaystone(string path) =>
            path.Contains("MapKey", StringComparison.OrdinalIgnoreCase) || path.Contains("Waystone", StringComparison.OrdinalIgnoreCase);

        /// <summary>Tier of a waystone, 0 when unknown.</summary>
        public static int ReadTier(string path, string? displayName)
        {
            // The client localizes the label, but Metadata/Items/Maps/MapKeyTier15 is stable.
            var match = Regex.Match(path, @"(?:MapKeyTier|Waystone(?:Tier)?)([0-9]+)", RegexOptions.IgnoreCase);
            if (!match.Success)
                match = Regex.Match(displayName ?? string.Empty, @"(?:Tier|階級|阶级|等階|等阶)\s*([0-9]+)", RegexOptions.IgnoreCase);
            return int.TryParse(match.Groups[1].Value, out var tier) ? tier : 0;
        }

        /// <summary>Reads the properties. False when the item carries no stats; quality still counts then.</summary>
        public static bool TryRead(Item item, Mods mods, out WaystoneStats result)
        {
            var reader = Core.Process.Handle;
            int effectiveness = 0, monsterRarity = 0, itemRarity = 0, packSize = 0, dropChance = 0;
            var stats = mods.Address == IntPtr.Zero ? []
                : reader.ReadStdVector<StatArrayStruct>(reader.ReadMemory<ModsOffsets>(mods.Address).Details0.StatsFromMods);
            foreach (var stat in stats)
            {
                switch ((GameStats)stat.key)
                {
                    case GameStats.map_monster_potency_positive_percentage_final_from_map: effectiveness = stat.value; break;
                    case GameStats.map_number_of_magic_and_rare_packs_positive_percentage_final_and_rare_monster_modifiers_chance_positive_percentage_final_from_map: monsterRarity = stat.value; break;
                    case GameStats.map_item_drop_rarity_positive_percentage_final_from_map: itemRarity = stat.value; break;
                    case GameStats.map_pack_size_positive_percentage_final_from_map: packSize = stat.value; break;
                    case GameStats.map_map_item_drop_chance_positive_percentage_final_from_map: dropChance = stat.value; break;
                }
            }

            var quality = item.GetComponentAddressPairs().FirstOrDefault(c => c.Key == "Quality").Value;
            if (quality != IntPtr.Zero && reader.TryReadMemory<int>(quality + 0x18, out var percent)) dropChance += percent;
            result = new(effectiveness, monsterRarity, itemRarity, packSize, dropChance);
            return stats.Length > 0;
        }
    }
}
