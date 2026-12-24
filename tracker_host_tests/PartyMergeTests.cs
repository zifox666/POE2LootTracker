using LootTracker.App;

namespace TrackerHost.Tests;

public sealed class PartyMergeTests
{
    private static PartyRun Theirs(string id, double cost, params ItemCount[] items) =>
        new(id, "HASH", "Host cost", cost, [5, 1, 0, 0], [.. items]);

    [Fact]
    public void MembersLootAddsUpWhileSharedKillsAndCostCountOnce()
    {
        var run = new MapRun { Hash = "HASH", CostEx = 9, CostName = "Own", Kills = [3, 2, 0, 0], Gained = new() { ["orb"] = 2 } };

        Assert.True(PartyMerge.Apply(run, "host", true, Theirs("r1", 4, new("orb", 3), new("rune", 1))));
        Assert.True(PartyMerge.Apply(run, "bob", false, Theirs("r2", 7, new("orb", 1), new("tablet", -1))));
        Assert.False(PartyMerge.Apply(run, "bob", false, Theirs("r2", 7, new("orb", 1), new("tablet", -1))));

        var total = PartyMerge.Gained(run, run.Gained);
        Assert.Equal(6, total["orb"]);
        Assert.Equal(1, total["rune"]);
        Assert.Equal(-1, total["tablet"]);
        Assert.Equal(2, run.Gained["orb"]);
        Assert.Equal([5, 2, 0, 0], PartyMerge.Kills(run));
        Assert.Equal(4, run.ChargedEx);
        Assert.Equal("Host cost", run.ChargedName);

        // A newer state replaces the previous one instead of being added to it.
        PartyMerge.Apply(run, "bob", false, Theirs("r2", 7, new ItemCount("orb", 5)));
        Assert.Equal(10, PartyMerge.Gained(run, run.Gained)["orb"]);
    }

    [Fact]
    public void ANewSessionInsideAMapIgnoresWhatWasSharedBefore()
    {
        var run = new MapRun { Hash = "HASH" };
        var before = new PartyShare { Gained = new() { ["orb"] = 3 }, Kills = [4, 0, 0, 0] };

        PartyMerge.Apply(run, "bob", false, Theirs("r1", 0, new ItemCount("orb", 5)), before);

        Assert.Equal(2, PartyMerge.Gained(run, run.Gained)["orb"]);
        Assert.Equal([1, 1, 0, 0], PartyMerge.Kills(run));
    }

    [Fact]
    public void HistoryKeepsTheMergedMapAndARestartKeepsTheSharesApart()
    {
        string directory = Path.Combine(Path.GetTempPath(), "poe2-loottracker-tests", Guid.NewGuid().ToString("N"));
        try
        {
            using var store = new SqliteStore(Path.Combine(directory, "test.sqlite3"));
            var run = new MapRun { Hash = "HASH", Name = "Map", EndedUtc = DateTime.UtcNow, CostEx = 9, Gained = new() { ["orb"] = 2 }, Kills = [1, 0, 0, 0] };
            var state = new ActiveSessionState { StartUtc = DateTime.UtcNow, Runs = [run] };
            IReadOnlyList<LootLine> Build(MapRun value) => PartyMerge.Gained(value, value.Gained)
                .Select(entry => new LootLine(entry.Key, entry.Key, entry.Value, 10, 10 * entry.Value, true, "")).ToList();

            store.SaveActiveSession(state, Build);
            // A member who is still inside picks something up after this client has left the map.
            PartyMerge.Apply(run, "host", true, Theirs("r1", 4, new ItemCount("orb", 3)));
            store.SaveActiveSession(state, Build);

            string detail = System.Text.Json.JsonSerializer.Serialize(store.GetMapDetail(run.Id));
            Assert.Contains("\"count\":5", detail);
            Assert.Contains("\"profitEx\":50", detail);
            Assert.Contains("\"kills\":[5,1,0,0]", detail);

            var restored = store.LoadActiveSession()!.Runs[0];
            Assert.Equal(2, restored.Gained["orb"]);
            Assert.Equal([1, 0, 0, 0], restored.Kills);
            Assert.Equal(5, PartyMerge.Gained(restored, restored.Gained)["orb"]);
            Assert.Equal(4, restored.ChargedEx);
            Assert.Equal(9, restored.CostEx);
        }
        finally
        {
            Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();
            Directory.Delete(directory, true);
        }
    }
}
