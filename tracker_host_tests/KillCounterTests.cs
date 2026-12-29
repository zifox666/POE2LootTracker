using LootTracker.App;

namespace TrackerHost.Tests;

public sealed class KillCounterTests
{
    private static readonly DateTime Start = new(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc);
    private readonly KillCounter counter = new();
    private readonly int[] kills = new int[4];

    private static DateTime At(int milliseconds) => Start.AddMilliseconds(milliseconds);

    [Fact]
    public void CountsPacksThatDieBeforeOrWithoutBeingSeen()
    {
        this.counter.ObserveCounter(1, 1000, At(0));
        this.counter.ObserveMonster(10, 2, false, At(0));
        this.counter.EndFrame(this.kills, At(0));

        // One magic monster is first read as a corpse, the rare one leaves none, a third is never seen.
        this.counter.ObserveMonster(11, 1, true, At(50));
        this.counter.ObserveCounter(1, 1003, At(60));
        this.counter.EndFrame(this.kills, At(60));
        this.counter.EndFrame(this.kills, At(500));

        Assert.Equal([1, 1, 1, 0], this.kills);
        Assert.Equal(1, this.counter.Unidentified);
    }

    [Fact]
    public void IgnoresCorpsesAndDeathsTheGameDoesNotCount()
    {
        this.counter.ObserveCounter(1, 1000, At(0));
        this.counter.ObserveMonster(10, 0, true, At(0));
        this.counter.ObserveMonster(11, 3, false, At(0));
        this.counter.EndFrame(this.kills, At(0));
        this.counter.ObserveMonster(11, 3, true, At(100));
        this.counter.EndFrame(this.kills, At(100));
        this.counter.EndFrame(this.kills, At(5000));

        Assert.Equal([0, 0, 0, 0], this.kills);
    }

    [Fact]
    public void AddsUpEveryPlayerAndSettlesWhenTheMapIsLeft()
    {
        this.counter.ObserveCounter(1, 5, At(0));
        this.counter.ObserveCounter(2, 900, At(0));
        this.counter.ObserveCounter(1, 7, At(50));
        this.counter.ObserveCounter(2, 903, At(50));
        this.counter.EndFrame(this.kills, At(50));
        Assert.Equal(0, this.kills.Sum());

        this.counter.Flush(this.kills, At(60));
        Assert.Equal(5, this.kills.Sum());
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void FallsBackToObservedDeathsWithoutAWorkingCounter(bool frozenCounter)
    {
        for (int step = 0; step < 2; step++)
        {
            if (frozenCounter)
            {
                this.counter.ObserveCounter(1, 42, At(step * 100));
            }

            for (uint id = 0; id < 30; id++)
            {
                this.counter.ObserveMonster(id, 1, step == 1, At(step * 100));
            }

            this.counter.EndFrame(this.kills, At(step * 100));
        }

        Assert.Equal([0, 30, 0, 0], this.kills);
    }

    [Fact]
    public void AMisreadCounterAddsNothing()
    {
        this.counter.ObserveCounter(1, 100, At(0));
        this.counter.ObserveCounter(1, int.MaxValue, At(50));
        this.counter.ObserveCounter(1, 101, At(100));
        this.counter.ObserveCounter(1, 102, At(150));
        this.counter.Flush(this.kills, At(200));

        Assert.Equal(1, this.kills.Sum());
    }
}
