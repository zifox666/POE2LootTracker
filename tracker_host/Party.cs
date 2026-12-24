using System.Text.Json;
using GameHelper;
using GameHelper.RemoteObjects.Components;

namespace LootTracker.App;

/// What one party member gained in a map this client also ran.
internal sealed class PartyShare
{
    public Dictionary<string, long> Gained { get; set; } = new(StringComparer.Ordinal);
    public int[] Kills { get; set; } = new int[4];
}

internal sealed record PartyCost(string Name, double Ex);

/// A map as it travels between party members: only what its sender gained, never the merged total,
/// or every member would count the others again.
internal sealed record PartyRun(string Id, string Hash, string CostName, double CostEx, int[] Kills, List<ItemCount> Items);

internal sealed record PartyPickup(long Seq, string Hash, string Key, long Count);

internal sealed record PartyMemberState(string Id, string Name, bool Host, List<PartyRun> Runs, List<PartyPickup> Pickups);

internal sealed record PartyState(string Name, IReadOnlyList<PartyRun> Runs, IReadOnlyList<PartyPickup> Pickups);

internal static class PartyMerge
{
    /// Used as the preset id of a cost that came from the party host.
    public const string CostId = "party";

    /// Adds the parts other members gained to what this client gained itself.
    public static Dictionary<string, long> Gained(MapRun run, Dictionary<string, long> own)
    {
        if (run.PartyShares.Count == 0)
        {
            return own;
        }

        var total = new Dictionary<string, long>(own, StringComparer.Ordinal);
        foreach (var share in run.PartyShares.Values)
        {
            LootTrackerEngine.MergeInto(total, share.Gained);
        }

        return total;
    }

    /// Party members see the same monsters die, so their counts overlap: adding them up would
    /// multiply the kills. The member who saw most of them is the closest to the real number.
    public static int[] Kills(MapRun run)
    {
        var total = (int[])run.Kills.Clone();
        foreach (var share in run.PartyShares.Values)
        {
            for (int index = 0; index < total.Length && index < share.Kills.Length; index++)
            {
                total[index] = Math.Max(total[index], share.Kills[index]);
            }
        }

        return total;
    }

    /// Takes over a member's current numbers for a shared map. Returns whether anything changed.
    ///
    /// <paramref name="ignored"/> is what that member had already gained when this client started a
    /// new session in the middle of the map.
    public static bool Apply(MapRun run, string memberId, bool isHost, PartyRun theirs, PartyShare? ignored = null)
    {
        var gained = new Dictionary<string, long>(StringComparer.Ordinal);
        foreach (var item in theirs.Items)
        {
            if (item.Count != 0 && item.Key.Length > 0 && !item.Key.StartsWith(LootTrackerEngine.CostEntryPrefix, StringComparison.Ordinal))
            {
                gained[item.Key] = item.Count;
            }
        }

        var kills = new int[4];
        for (int index = 0; index < kills.Length && index < theirs.Kills.Length; index++)
        {
            kills[index] = Math.Max(0, theirs.Kills[index] - (ignored?.Kills[index] ?? 0));
        }

        if (ignored != null)
        {
            gained = LootTrackerEngine.Diff(gained, ignored.Gained);
        }

        bool changed = false;
        string key = ShareKey(memberId, theirs.Id);
        if (!run.PartyShares.TryGetValue(key, out var share) || !share.Kills.SequenceEqual(kills) || !SameItems(share.Gained, gained))
        {
            run.PartyShares[key] = new PartyShare { Gained = gained, Kills = kills };
            changed = true;
        }

        if (isHost && double.IsFinite(theirs.CostEx))
        {
            var cost = new PartyCost(theirs.CostName, Math.Max(0, theirs.CostEx));
            changed |= cost != run.PartyCost;
            run.PartyCost = cost;
        }

        run.PartyChanged |= changed;
        return changed;
    }

    public static string ShareKey(string memberId, string runId) => $"{memberId}/{runId}";

    /// The database keeps the merged loot of a map, which is what the history shows. This is the
    /// part needed to tell this client's own share apart again after a restart.
    public static string Serialize(MapRun run) => run.PartyShares.Count == 0 && run.PartyCost == null
        ? string.Empty
        : JsonSerializer.Serialize(new Stored(run.Gained, run.Kills, run.PartyShares, run.PartyCost), ProtocolJson.Options);

    public static void Restore(MapRun run, string json)
    {
        if (json.Length == 0 || JsonSerializer.Deserialize<Stored>(json, ProtocolJson.Options) is not { } stored)
        {
            return;
        }

        run.Gained = new Dictionary<string, long>(stored.Gained, StringComparer.Ordinal);
        run.Kills = stored.Kills;
        run.PartyShares = stored.Shares;
        run.PartyCost = stored.Cost;
    }

    private static bool SameItems(Dictionary<string, long> left, Dictionary<string, long> right) =>
        left.Count == right.Count && left.All(entry => right.TryGetValue(entry.Key, out long count) && count == entry.Value);

    private sealed record Stored(Dictionary<string, long> Gained, int[] Kills, Dictionary<string, PartyShare> Shares, PartyCost? Cost);
}

internal sealed partial class LootTrackerEngine
{
    /// Older maps are settled: nobody in the party can still pick anything up in them.
    private const int SharedRuns = 5;
    private const int SharedPickups = 20;
    private static readonly TimeSpan SharedPickupAge = TimeSpan.FromSeconds(30);

    private readonly List<(DateTime Utc, PartyPickup Pickup)> outgoingPickups = new();
    private readonly Dictionary<string, long> seenPickups = new(StringComparer.Ordinal);
    private readonly Dictionary<string, PartyShare> ignoredShares = new(StringComparer.Ordinal);
    private long lastPickupSeq;
    private string characterName = string.Empty;

    /// Another member hosts the party, so its costs apply to the maps run together.
    private bool followsPartyHost;

    public PartyState GetPartyState()
    {
        this.outgoingPickups.RemoveAll(entry => DateTime.UtcNow - entry.Utc > SharedPickupAge);
        return new PartyState(
            this.characterName,
            this.runs.TakeLast(SharedRuns).Select(run => new PartyRun(
                run.Id,
                run.Hash,
                run.ChargedName,
                run.ChargedEx,
                run.Kills,
                this.OwnGained(run)
                    .Where(entry => entry.Value != 0)
                    .OrderBy(entry => entry.Key, StringComparer.Ordinal)
                    .Select(entry => new ItemCount(entry.Key, entry.Value))
                    .ToList())).ToList(),
            this.outgoingPickups.Select(entry => entry.Pickup).ToList());
    }

    /// Merges the other members' state into the maps they share with this client. An empty list means
    /// the party was left; what was gained together stays recorded.
    public void ApplyParty(IReadOnlyList<PartyMemberState> members)
    {
        this.followsPartyHost = members.Any(member => member.Host);
        if (members.Count == 0)
        {
            this.seenPickups.Clear();
            return;
        }

        foreach (var member in members)
        {
            foreach (var theirs in member.Runs)
            {
                var run = this.runs.LastOrDefault(run => string.Equals(run.Hash, theirs.Hash, StringComparison.Ordinal));
                if (run == null)
                {
                    continue;
                }

                this.ignoredShares.TryGetValue(PartyMerge.ShareKey(member.Id, theirs.Id), out var ignored);
                if (PartyMerge.Apply(run, member.Id, member.Host, theirs, ignored) && run.FrozenProfitEx != null)
                {
                    run.FrozenProfitEx = this.NetValue(run, this.TotalGained(run));
                }
            }

            this.ObservePartyPickups(member);
        }
    }

    private void ObservePartyPickups(PartyMemberState member)
    {
        // What was picked up before this client met the member is no news.
        bool known = this.seenPickups.TryGetValue(member.Id, out long seen);
        long newest = seen;
        foreach (var pickup in member.Pickups.OrderBy(pickup => pickup.Seq))
        {
            if (pickup.Seq <= seen)
            {
                continue;
            }

            newest = pickup.Seq;
            if (known && this.onMap && pickup.Count > 0 && string.Equals(pickup.Hash, this.current?.Hash, StringComparison.Ordinal))
            {
                AppendRecentPickups(
                    this.recentPickups,
                    new Dictionary<string, long> { [pickup.Key] = pickup.Count },
                    // This computer's clock: the notification asks how long ago it was, and the
                    // member's clock may be off.
                    DateTime.UtcNow,
                    player: member.Name);
            }
        }

        this.seenPickups[member.Id] = newest;
    }

    private void SharePickups(Dictionary<string, long> change, DateTime now)
    {
        foreach (var entry in change.Where(entry => entry.Value > 0))
        {
            // Time based, so that the numbers keep rising across restarts.
            this.lastPickupSeq = Math.Max(this.lastPickupSeq + 1, new DateTimeOffset(now).ToUnixTimeMilliseconds());
            this.outgoingPickups.Add((now, new PartyPickup(this.lastPickupSeq, this.current?.Hash ?? string.Empty, entry.Key, entry.Value)));
        }

        if (this.outgoingPickups.Count > SharedPickups)
        {
            this.outgoingPickups.RemoveRange(0, this.outgoingPickups.Count - SharedPickups);
        }
    }

    /// Called when a new session starts: a map that is still running is recorded again from zero, and
    /// the members' part of it has to restart along with this client's own.
    private void IgnoreRecordedShares()
    {
        foreach (var run in this.runs.TakeLast(SharedRuns))
        {
            foreach (var entry in run.PartyShares)
            {
                if (!this.ignoredShares.TryGetValue(entry.Key, out var ignored))
                {
                    this.ignoredShares[entry.Key] = entry.Value;
                    continue;
                }

                var gained = new Dictionary<string, long>(ignored.Gained, StringComparer.Ordinal);
                MergeInto(gained, entry.Value.Gained);
                this.ignoredShares[entry.Key] = new PartyShare
                {
                    Gained = gained,
                    Kills = ignored.Kills.Zip(entry.Value.Kills, (left, right) => left + right).ToArray(),
                };
            }
        }
    }

    private void UpdateCharacterName()
    {
        if (Core.States.InGameStateObject.CurrentAreaInstance.Player.TryGetComponent<Player>(out var player) &&
            !string.IsNullOrWhiteSpace(player.Name))
        {
            this.characterName = player.Name;
        }
    }

    private Dictionary<string, long> OwnGained(MapRun run) =>
        ReferenceEquals(run, this.current) ? this.CurrentGainedLive() : run.Gained;

    private Dictionary<string, long> TotalGained(MapRun run) => PartyMerge.Gained(run, this.OwnGained(run));
}
