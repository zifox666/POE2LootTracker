using LootTracker;

namespace TrackerHost.Tests;

public sealed class PriceCacheTests
{
    [Fact]
    public void SnapshotRestoresNamePricesOfItemsSharingOneIcon()
    {
        var cache = new PriceCache();
        cache.LoadSnapshot(
        [
            new PriceEntry("endgamerune1", "Ancient Rune of Extraction", 2.6, "", "art", "Runes"),
            new PriceEntry("ancientruneofsplinters", "ancientruneofsplinters", 2.4, "", "name", "Runes"),
        ], 100, DateTime.UtcNow);

        Assert.True(cache.TryGetExaltedPrice("Ancient Rune of Extraction", out var extraction));
        Assert.Equal(2.6, extraction);
        Assert.True(cache.TryGetExaltedPrice("Ancient Rune of Splinters", out var splinters));
        Assert.Equal(2.4, splinters);
    }
}
