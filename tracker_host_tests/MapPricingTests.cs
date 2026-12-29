using System.Text.Json;
using LootTracker.App.MapPricing;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace LootTracker.App.Tests;

public sealed class MapPricingTests
{
    private const string League = "Test League";

    private static WaystonePrices Waystones(params (string Key, double Price)[] rows)
    {
        var table = new WaystonePrices("unused.json");
        table.SetLeague(League);
        table.Use(JsonConvert.SerializeObject(new
        {
            version = 1,
            league = League,
            prices = rows.ToDictionary(row => row.Key, row => new { price = row.Price, quotedAt = DateTime.UtcNow }),
        }));
        return table;
    }

    private static TabletPrices Tablets(params (string Id, int Sellers, double Price)[] rows)
    {
        var table = new TabletPrices("unused.json");
        table.SetLeague(League);
        table.Use(JsonConvert.SerializeObject(new
        {
            version = 1,
            league = League,
            quotedAt = DateTime.UtcNow,
            items = rows.Select(row => new
            {
                baseType = "Ritual Tablet",
                modId = row.Id,
                sellers = row.Sellers,
                prices = new Dictionary<string, double?> { ["1"] = row.Price, ["2"] = null },
            }),
        }));
        return table;
    }

    [Fact]
    public void WaystoneUsesTheDearestCombinationItSatisfies()
    {
        var table = Waystones(("15:0:0:0:0:0:0", 1), ("15:0:0:40:0:0:0", 5), ("15:0:0:40:50:0:0", 9), ("15:1:0:40:0:0:0", 70), ("15:0:0:80:0:0:0:8", 500));
        Assert.Equal(5, table.Find(15, false, [0, 45, 40, 0, 0]).Chaos);
        Assert.Equal(9, table.Find(15, false, [0, 45, 55, 0, 0]).Chaos);
        Assert.Equal(70, table.Find(15, true, [0, 45, 55, 0, 0]).Chaos);
        Assert.Equal(9, table.Find(15, false, [0, 90, 90, 90, 300]).Chaos);
        Assert.Equal(0, table.Find(16, true, [0, 90, 90, 90, 300]).Chaos);
    }

    [Fact]
    public void LooserWaystoneCombinationNeverCostsMoreThanAStricterOne()
    {
        var table = Waystones(("16:1:0:40:0:0:0", 50), ("16:1:0:60:0:0:0", 20));
        Assert.Equal(20, table.Find(16, true, [0, 40, 0, 0, 0]).Chaos);
    }

    [Fact]
    public void TableOfAnotherLeagueIsRejected()
    {
        var table = new WaystonePrices("unused.json");
        table.SetLeague("Other");
        Assert.Throws<InvalidDataException>(() => table.Use(JsonConvert.SerializeObject(new
        {
            version = 1, league = League, prices = new Dictionary<string, object> { ["15:0:0:0:0:0:0"] = new { price = 1, quotedAt = DateTime.UtcNow } },
        })));
        Assert.Equal(0, table.Count);
    }

    [Fact]
    public void EveryTabletModifierResolvesToItselfAndHasAChineseName()
    {
        var names = ItemNameResolver.LoadBaseNames(Path.Combine(AppContext.BaseDirectory, "Localization", "tablet-mods.zh-CN.json"));
        foreach (var mod in TabletItems.Mods)
        {
            Assert.Same(mod, TabletItems.Resolve(mod.Id + "1"));
            Assert.True(names.ContainsKey(mod.Id), mod.Id);
        }
        foreach (var type in TabletItems.Types) Assert.True(names.ContainsKey(type), type);
    }

    [Theory]
    [InlineData("", "Metadata/Items/TowerAugment/RitualAugment", "Ritual Tablet")]
    [InlineData("", "Metadata/Items/TowerAugment/MapBossAugment", "Overseer Tablet")]
    [InlineData("", "Metadata/Items/TowerAugment/IncursionAugment", "Temple Tablet")]
    [InlineData("", "Metadata/Items/TowerAugment/GenericAugment", "Irradiated Tablet")]
    public void TabletTypeComesFromThePath(string name, string path, string type) =>
        Assert.Equal(type, TabletItems.Identify(name, path, string.Empty));

    [Fact]
    public void PlannerCraftsCheapTabletsAndSellsValuableOnes()
    {
        const double exaltedPerChaos = 20;
        var table = Tablets(("TowerRitualOmenChance", 100, 30), ("TowerRitualTributeIncrease", 100, 1), ("TowerPackSizeIncrease", 100, 1));
        var sale = new CraftSale
        {
            Normal = exaltedPerChaos,
            Magic = exaltedPerChaos,
            ExaltedPerChaos = exaltedPerChaos,
            Weight = table.Weights("Ritual Tablet"),
            Price = (mod, roll) => table.Find("Ritual Tablet", mod.Id)?.At(roll) ?? 0,
            Prices = mod => table.Find("Ritual Tablet", mod.Id)?.Prices.Select(price => price.Chaos).ToList() ?? [],
        };
        var planner = new CraftPlanner("Ritual Tablet", sale, new CraftPrices(.3, .3, 1.2, .9, 1, exaltedPerChaos));
        TabletMod Mod(string id) => TabletItems.Mods.Single(mod => mod.Id == id);

        var normal = planner.Advise(0, []);
        Assert.NotEqual(CraftStep.Sell, normal.Step);
        Assert.True(normal.Gain > normal.Now);
        Assert.Equal(CraftStep.Sell, planner.Advise(0, [], 1e6).Step);
        Assert.Equal(CraftStep.Sell, planner.Advise(2,
            [(Mod("TowerRitualOmenChance"), 1), (Mod("TowerRitualTributeIncrease"), 1), (Mod("TowerPackSizeIncrease"), 1), (Mod("TowerDroppedGoldIncrease"), 1)]).Step);
    }

    [Fact]
    public void MoneyUsesTheLargestUnit()
    {
        Assert.Equal("1.5D", SlotPricer.FormatMoney(540, 20, 360));
        Assert.Equal("8.1C", SlotPricer.FormatMoney(162, 20, 360));
        Assert.Equal("0.6E", SlotPricer.FormatMoney(.6, 20, 360));
    }

    [Fact]
    public void OverlayMessageCarriesStepNamesAndOmitsMissingValues()
    {
        var overlay = new SlotOverlay(new(1, 2, 3, 4), [new(1, 2, 3, 4, "8.1C", 2, false, CraftStep.RegalExalt, 1)], null);
        using var message = JsonDocument.Parse(ProtocolJson.Message("slotPrices", overlay));
        var payload = message.RootElement.GetProperty("payload");
        Assert.Equal("regalExalt", payload.GetProperty("items")[0].GetProperty("step").GetString());
        Assert.False(payload.TryGetProperty("detail", out _));
    }

    [Fact]
    public void PricingSettingsAreClampedAndDoNotNeedTheEngine()
    {
        var current = new AppSettings();
        var incoming = new AppSettings { PriceTablets = false, JunkBelowChaos = 999, WaystonePriceFrom = [1, 2] };
        Assert.False(HostServer.RequiresEngineGate(current, incoming));
        current.ApplyUiOnly(incoming);
        Assert.False(current.PriceTablets);
        Assert.Equal(50, current.JunkBelowChaos);
        Assert.Equal([20, 30, 30, 30, 110], current.WaystonePriceFrom);
    }
}
