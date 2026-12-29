namespace LootTracker.App;

/// Counts the kills of one map from the game's own per-player kill counters.
///
/// Watching monsters die misses many kills: some spawn and die between two reads, others leave no
/// corpse. The counters miss none but know no rarity, so each counted kill is paired with a monster
/// that died or disappeared at that moment.
internal sealed class KillCounter
{
    private static readonly TimeSpan SettleTime = TimeSpan.FromMilliseconds(300);
    private static readonly TimeSpan PairingWindow = TimeSpan.FromMilliseconds(700);
    private static readonly TimeSpan DeathAge = TimeSpan.FromSeconds(2);

    /// So many deaths without a single counted kill mean that the counter is not what it should be,
    /// which happens when a game patch renumbers the stats.
    private const int DeathsWithoutCount = 25;

    /// A larger step between two reads is a misread, not kills.
    private const int LargestStep = 2000;

    private readonly Dictionary<uint, Monster> monsters = new();
    private readonly Dictionary<uint, int> counters = new();
    private readonly List<Death> deaths = new();
    private readonly List<DateTime> uncounted = new();
    private readonly int[] seenDeaths = new int[4];
    private long frame;
    private bool counted;
    private bool scanOnly;

    /// Kills whose monster was never seen, which are recorded as normal monsters.
    public int Unidentified { get; private set; }

    public bool Knows(uint monsterId) => this.monsters.ContainsKey(monsterId);

    public void Forget(uint monsterId) => this.monsters.Remove(monsterId);

    public void Reset()
    {
        this.monsters.Clear();
        this.counters.Clear();
        this.deaths.Clear();
        this.uncounted.Clear();
        Array.Clear(this.seenDeaths);
        this.counted = false;
        this.scanOnly = false;
        this.Unidentified = 0;
    }

    /// A player's lifetime kill count. The first one seen in a map is where that player starts.
    public void ObserveCounter(uint playerId, int value, DateTime now)
    {
        if (this.counters.TryGetValue(playerId, out int before) && value - before <= LargestStep)
        {
            for (int index = before; index < value; index++)
            {
                this.uncounted.Add(now);
                this.counted = true;
            }
        }

        this.counters[playerId] = value;
    }

    public void ObserveMonster(uint id, int rarity, bool dead, DateTime now)
    {
        if (!this.monsters.TryGetValue(id, out var monster))
        {
            this.monsters[id] = monster = new Monster(rarity);
            if (dead)
            {
                // Either it died before it was first read, or it is an old corpse coming into range.
                this.deaths.Add(new Death(now, rarity, 100));
                monster.Dead = true;
            }
        }
        else if (dead && !monster.Dead)
        {
            monster.Dead = true;
            this.seenDeaths[monster.Rarity]++;
            this.deaths.Add(new Death(now, monster.Rarity, 0));
        }

        monster.Frame = this.frame;
        monster.Missing = false;
    }

    /// Ends one read of all monsters and adds the kills that are settled by now to the given counts.
    public void EndFrame(int[] kills, DateTime now)
    {
        foreach (var monster in this.monsters.Values)
        {
            if (!monster.Dead && !monster.Missing && monster.Frame != this.frame)
            {
                // It left no corpse, or merely went out of range.
                monster.Missing = true;
                this.deaths.Add(new Death(now, monster.Rarity, 200));
            }
        }

        this.frame++;
        this.Count(kills, now, SettleTime);
        this.deaths.RemoveAll(death => now - death.Utc > DeathAge);
    }

    /// Counts what is still waiting to be paired, for when the map is left.
    public void Flush(int[] kills, DateTime now) => this.Count(kills, now, TimeSpan.Zero);

    private void Count(int[] kills, DateTime now, TimeSpan settle)
    {
        bool hasCounter = this.counters.Count > 0 && !this.scanOnly;
        if (!hasCounter || (!this.counted && this.seenDeaths.Sum() >= DeathsWithoutCount))
        {
            this.scanOnly |= hasCounter;
            for (int index = 0; index < kills.Length; index++)
            {
                kills[index] += this.seenDeaths[index];
            }

            Array.Clear(this.seenDeaths);
            this.uncounted.Clear();
            return;
        }

        if (this.counted)
        {
            Array.Clear(this.seenDeaths);
        }

        int settled = this.uncounted.TakeWhile(time => now - time >= settle).Count();
        foreach (var time in this.uncounted.Take(settled))
        {
            var death = this.deaths
                .Where(death => (death.Utc - time).Duration() <= PairingWindow)
                .MinBy(death => (death.Utc - time).Duration().TotalMilliseconds + death.Penalty);
            if (death == null)
            {
                this.Unidentified++;
                kills[0]++;
                continue;
            }

            this.deaths.Remove(death);
            kills[death.Rarity]++;
        }

        this.uncounted.RemoveRange(0, settled);
    }

    private sealed class Monster(int rarity)
    {
        public int Rarity { get; } = rarity;
        public bool Dead { get; set; }
        public bool Missing { get; set; }
        public long Frame { get; set; }
    }

    private sealed record Death(DateTime Utc, int Rarity, int Penalty);
}
