using System.Runtime.InteropServices;
using System.Text.Json;
using GameHelper;
using GameHelper.Plugin;
using GameHelper.RemoteEnums;
using GameHelper.RemoteObjects.Components;
using GameHelper.RemoteObjects.States.InGameStateObjects;

namespace LootTracker.App.MapPricing;

/// Market data the pricer needs from the tracking engine, in Exalted. 0 means unknown.
internal interface IMarketPrices
{
    string League { get; }
    bool PreferChinese { get; }
    DateTime PricesSyncedUtc { get; }
    double DivineRate { get; }
    double PriceOf(string englishName);
    double BasePrice(string path, int rarity);
}

/// Positions are physical pixels: the area on the desktop, the items inside the area.
internal sealed record SlotOverlay(OverlayRect? Area, IReadOnlyList<SlotLabel> Items, SlotDetail? Detail)
{
    public static readonly SlotOverlay Hidden = new(null, [], null);
}

internal sealed record OverlayRect(int X, int Y, int Width, int Height);

/// Tier colours the price from 0 (cheap) to 4. Junk replaces the price.
internal sealed record SlotLabel(float X, float Y, float Width, float Height, string? Price, int Tier, bool Junk, CraftStep? Step, int Clicks);

/// Property is set instead of Text for waystones, whose labels the interface translates.
internal sealed record DetailLine(string? Text, string? Property, int Value, int From, string? Price, bool Counts);

internal sealed record SlotDetail(
    string Title, string? Price, IReadOnlyList<DetailLine> Lines, CraftStep? Step, int Clicks,
    string? Now, string? After, string? Cost, string? WaystoneTotal, string? TabletTotal, string? Profit);

/// Prices the waystones and tablets in the open stash tab and the bag.
internal sealed class SlotPricer
{
    private static readonly string[] Properties = ["effectiveness", "monsterRarity", "itemRarity", "packSize", "dropChance"];

    private sealed record Plan(bool IsTablet, string Title, double Chaos, CraftAdvice? Advice, List<DetailLine> Lines);

    private readonly IMarketPrices market;
    private readonly AppSettings settings;
    private readonly IReadOnlyDictionary<string, string> chineseNames;
    private readonly TabletPrices tabletPrices;
    private readonly WaystonePrices waystonePrices;
    private readonly Dictionary<string, (CraftPlanner Planner, Task Ready)> planners = new();
    private Dictionary<VisibleStashSlots.Slot, Plan?> plans = new(ReferenceEqualityComparer.Instance);
    private IReadOnlyList<VisibleStashSlots.Slot>? snapshot;
    private (string League, DateTime Orbs, DateTime Tablets, DateTime Waystones) pricedFrom;
    private string settingsFrom = string.Empty;
    private CraftPrices orbs;
    private SlotOverlay shown = SlotOverlay.Hidden;
    private string shownSignature = Signature(SlotOverlay.Hidden);

    public SlotPricer(IMarketPrices market, AppSettings settings, string cacheDirectory, IReadOnlyDictionary<string, string> chineseNames)
    {
        this.market = market;
        this.settings = settings;
        this.chineseNames = chineseNames;
        this.tabletPrices = new(Path.Combine(cacheDirectory, "tablet_affixes.json"));
        this.waystonePrices = new(Path.Combine(cacheDirectory, "waystones.json"));
    }

    private double ExaltedPerChaos => this.orbs.Chaos;

    /// Returns what to display when it changed since the last call, otherwise null.
    public SlotOverlay? Update()
    {
        var next = this.Build();
        if (ReferenceEquals(next, this.shown)) return null;
        var signature = Signature(next);
        this.shown = next;
        if (signature == this.shownSignature) return null;
        this.shownSignature = signature;
        return next;
    }

    /// Forces the labels away, for example after an error.
    public SlotOverlay Reset()
    {
        this.snapshot = null;
        this.plans.Clear();
        this.shown = SlotOverlay.Hidden;
        this.shownSignature = Signature(SlotOverlay.Hidden);
        return SlotOverlay.Hidden;
    }

    private static string Signature(SlotOverlay value) => JsonSerializer.Serialize(value, ProtocolJson.Options);

    private SlotOverlay Build()
    {
        if (!this.settings.PriceTablets && !this.settings.PriceWaystones) return SlotOverlay.Hidden;
        if (this.settings.PriceTablets) this.tabletPrices.Need(this.market.League);
        if (this.settings.PriceWaystones) this.waystonePrices.Need(this.market.League);
        if (Core.Process.Pid == 0 || !Core.Process.Foreground ||
            Core.States.GameCurrentState != GameStateTypes.InGameState) return SlotOverlay.Hidden;

        var visible = VisibleStashSlots.Read();
        if (visible.Count == 0)
        {
            this.plans.Clear();
            this.snapshot = null;
            return SlotOverlay.Hidden;
        }

        if (!ReferenceEquals(visible, this.snapshot)) this.PlanAll(visible);
        var used = this.plans.Where(entry => entry.Value != null).ToList();
        var window = Core.Process.WindowArea;
        if (used.Count == 0 || window.Width <= 0 || window.Height <= 0) return SlotOverlay.Hidden;
        return new SlotOverlay(
            new OverlayRect(window.X, window.Y, window.Width, window.Height),
            used.Select(entry => this.Label(entry.Key, entry.Value!)).ToList(),
            this.Detail(used, window.X, window.Y));
    }

    private void PlanAll(IReadOnlyList<VisibleStashSlots.Slot> visible)
    {
        // Replan everything when the settings or the prices changed; otherwise only new items.
        var current = $"{this.settings.PriceTablets}|{this.settings.PriceWaystones}|{this.settings.CraftMinProfit}|" +
            $"{string.Join(',', this.settings.WaystonePriceFrom)}|{this.market.PreferChinese}";
        bool renew = current != this.settingsFrom;
        this.settingsFrom = current;
        var from = (this.market.League, this.market.PricesSyncedUtc, this.tabletPrices.QuotedUtc, this.waystonePrices.QuotedUtc);
        if (from != this.pricedFrom)
        {
            this.pricedFrom = from;
            renew = true;
            this.planners.Clear();
            this.orbs = new(this.market.PriceOf("Orb of Transmutation"), this.market.PriceOf("Orb of Augmentation"),
                this.market.PriceOf("Orb of Alchemy"), this.market.PriceOf("Regal Orb"), 1, this.market.PriceOf("Chaos Orb"));
        }

        var next = new Dictionary<VisibleStashSlots.Slot, Plan?>(ReferenceEqualityComparer.Instance);
        foreach (var slot in visible)
        {
            bool tablet = TabletItems.IsTablet(slot.Path);
            if (tablet ? !this.settings.PriceTablets : !this.settings.PriceWaystones || !WaystoneStats.IsWaystone(slot.Path)) continue;
            if (renew || !this.plans.TryGetValue(slot, out var plan))
            {
                var item = slot.ReadItem();
                plan = item == null ? null : tablet ? this.PlanTablet(item) : this.PlanWaystone(item);
            }
            next[slot] = plan;
        }
        this.plans = next;
        this.snapshot = visible;
    }

    private Plan? PlanTablet(Item item)
    {
        if (!item.TryGetComponent<Base>(out var info) || !item.TryGetComponent<Mods>(out var mods) || mods.Rarity > Rarity.Rare) return null;
        var type = TabletItems.Identify(info.BaseItemName, item.Path, info.InternalName);
        if (type.Length == 0) return null;
        double normal = this.market.BasePrice(item.Path, 0);
        if (!this.planners.TryGetValue(type, out var entry) && this.tabletPrices.Count > 0 && this.orbs.Known)
        {
            var planner = new CraftPlanner(type, this.Sale(type, normal, this.market.BasePrice(item.Path, 1)), this.orbs);
            // Pricing every outcome takes a moment; the first request fills the planner's caches.
            this.planners[type] = entry = (planner, Task.Run(() => { planner.Advise(0, []); }));
        }
        // Slots are read again within a second, by then the planner is ready.
        if (entry.Ready is { IsCompleted: false }) return null;

        var known = mods.ExplicitMods.Select(mod => (Def: TabletItems.Resolve(mod.name), Roll: TabletItems.Roll(mod.values), mod.name)).ToList();
        // An item without modifiers above normal rarity is unidentified or not read yet.
        if (mods.Rarity != Rarity.Normal && known.Count == 0) return null;
        var prices = known.Select(mod => mod.Def == null ? 0 : this.tabletPrices.Find(type, mod.Def.Id)?.At(mod.Roll) ?? 0).ToList();
        double chaos = mods.Rarity != Rarity.Normal ? prices.Max() : this.ExaltedPerChaos > 0 ? normal / this.ExaltedPerChaos : 0;
        var advice = entry.Planner?.Advise((int)mods.Rarity, known.Select(mod => (mod.Def, mod.Roll)).ToList(),
            this.settings.CraftMinProfit * this.ExaltedPerChaos);
        if (advice == null && chaos <= 0) return null;
        var lines = known.Select((mod, index) => new DetailLine(
            (mod.Def == null ? mod.name : this.Name(mod.Def.Id, mod.Def.Name)) +
                (mod.Def != null && mod.Def.MaxRoll > mod.Def.MinRoll && mod.Roll > 0 ? $" {mod.Roll:0.#}" : string.Empty),
            null, 0, 0, this.Chaos(prices[index]), prices[index] > 0 && prices[index] >= chaos)).ToList();
        return new Plan(true, this.Name(type, type), chaos, advice, lines);
    }

    private CraftSale Sale(string type, double normal, double magic)
    {
        var table = this.tabletPrices;
        return new()
        {
            Normal = normal,
            Magic = magic,
            ExaltedPerChaos = this.ExaltedPerChaos,
            Weight = table.Weights(type),
            Price = (mod, roll) => table.Find(type, mod.Id)?.At(roll) ?? 0,
            Prices = mod => table.Find(type, mod.Id)?.Prices.Select(price => price.Chaos).ToList() ?? [],
        };
    }

    // Only properties reaching the configured least value count; together they pick the price.
    private Plan? PlanWaystone(Item item)
    {
        if (this.waystonePrices.Count == 0 || !item.TryGetComponent<Base>(out var info) ||
            !item.TryGetComponent<Mods>(out var mods) || mods.Rarity != Rarity.Rare) return null;
        int tier = WaystoneStats.ReadTier(item.Path, info.BaseItemName);
        if (tier < 15 || !WaystoneStats.TryRead(item, mods, out var stats)) return null;
        int[] totals = [stats.Effectiveness, stats.MonsterRarity, stats.ItemRarity, stats.PackSize, stats.DropChance];
        var least = this.settings.WaystonePriceFrom;
        var counted = totals.Select((value, index) => value >= least[index] ? value : 0).ToArray();

        // Corruption is not readable. Tier 16 and more than six modifiers imply it, else use the lower price.
        var plain = this.waystonePrices.Find(tier, false, counted);
        var corrupted = this.waystonePrices.Find(tier, true, counted);
        bool sure = tier > 15 || mods.ExplicitMods.Count > 6 || plain.Chaos <= 0;
        var used = sure || (corrupted.Chaos > 0 && corrupted.Chaos < plain.Chaos) ? corrupted : plain;
        if (used.Chaos <= 0) return null;

        var lines = totals.Select((value, index) =>
            new DetailLine(null, Properties[index], value, used.Least[index], null, counted[index] > 0)).ToList();
        if (!sure && corrupted.Chaos > 0)
        {
            lines.Add(new(null, "plain", 0, 0, this.Chaos(plain.Chaos), false));
            lines.Add(new(null, "corrupted", 0, 0, this.Chaos(corrupted.Chaos), false));
        }
        return new Plan(false, $"T{tier}", used.Chaos, null, lines);
    }

    private SlotLabel Label(VisibleStashSlots.Slot slot, Plan plan)
    {
        var craft = this.Craft(plan);
        bool worth = plan.Chaos > 0 && plan.Chaos >= this.settings.JunkBelowChaos;
        return new SlotLabel(
            MathF.Round(slot.Position.X, 1), MathF.Round(slot.Position.Y, 1), MathF.Round(slot.Size.X, 1), MathF.Round(slot.Size.Y, 1),
            worth ? this.Chaos(plan.Chaos) : null, this.Tier(plan.Chaos), plan.Chaos > 0 && !worth && craft == null,
            craft?.Step, craft?.Clicks ?? 0);
    }

    private CraftAdvice? Craft(Plan plan) =>
        this.settings.ShowCraftAdvice && plan.Advice is { Step: not CraftStep.Sell } advice ? advice : null;

    private SlotDetail? Detail(List<KeyValuePair<VisibleStashSlots.Slot, Plan?>> used, int left, int top)
    {
        if (!GetCursorPos(out var cursor)) return null;
        float x = cursor.X - left, y = cursor.Y - top;
        var plan = used.FirstOrDefault(entry => x >= entry.Key.Position.X && y >= entry.Key.Position.Y &&
            x < entry.Key.Position.X + entry.Key.Size.X && y < entry.Key.Position.Y + entry.Key.Size.Y).Value;
        if (plan == null) return null;
        var advice = this.settings.ShowCraftAdvice ? plan.Advice : null;
        var craft = this.Craft(plan);
        double profit = this.settings.ShowCraftAdvice ? used.Sum(entry => entry.Value!.Advice is { } a ? a.Gain - a.Now : 0) : 0;
        return new SlotDetail(plan.Title, this.Chaos(plan.Chaos), plan.Lines, advice?.Step, craft?.Clicks ?? 0,
            advice == null ? null : this.Money(advice.Value.Now),
            craft == null ? null : this.Money(craft.Value.Value),
            craft == null ? null : this.Money(craft.Value.Cost),
            this.Chaos(used.Where(entry => !entry.Value!.IsTablet).Sum(entry => entry.Value!.Chaos)),
            this.Chaos(used.Where(entry => entry.Value!.IsTablet).Sum(entry => entry.Value!.Chaos)),
            profit > 0 ? this.Money(profit) : null);
    }

    private string Name(string key, string fallback) =>
        this.market.PreferChinese && this.chineseNames.TryGetValue(key, out var name) ? name : fallback;

    private string? Chaos(double chaos) => chaos <= 0 ? null
        : this.ExaltedPerChaos > 0 ? this.Money(chaos * this.ExaltedPerChaos) : FormattableString.Invariant($"{chaos:0.#}C");

    private string Money(double exalted) => FormatMoney(exalted, this.ExaltedPerChaos, this.market.DivineRate);

    internal static string FormatMoney(double exalted, double exaltedPerChaos, double divineRate) =>
        divineRate > 0 && Math.Abs(exalted) >= divineRate ? FormattableString.Invariant($"{exalted / divineRate:0.#}D")
        : exaltedPerChaos > 0 && Math.Abs(exalted) >= exaltedPerChaos ? FormattableString.Invariant($"{exalted / exaltedPerChaos:0.#}C")
        : FormattableString.Invariant($"{exalted:0.#}E");

    private int Tier(double chaos)
    {
        double divine = this.ExaltedPerChaos > 0 ? this.market.DivineRate / this.ExaltedPerChaos : 0;
        return divine > 0 && chaos >= 3 * divine ? 4 : divine > 0 && chaos >= divine ? 3 : chaos >= 5 ? 2 : chaos >= 2 ? 1 : 0;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CursorPoint { public int X; public int Y; }

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetCursorPos(out CursorPoint point);
}
