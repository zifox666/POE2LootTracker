#nullable disable

namespace LootTracker.App.MapPricing
{
    using System;
    using System.IO;
    using System.Net.Http;
    using System.Threading.Tasks;
    using Newtonsoft.Json;

    /// <summary>
    ///     A price table of the 易刷 (E-farm) service, kept on disk: fresh for two hours, usable for a
    ///     day when the service is unreachable.
    /// </summary>
    internal abstract class PriceTable(string file, string name)
    {
        private const string Service = "https://efarm-zero.981001.xyz/api/tablet-pricing/";
        private static readonly TimeSpan Fresh = TimeSpan.FromHours(2), Usable = TimeSpan.FromHours(24), Retry = TimeSpan.FromMinutes(10);
        private static readonly HttpClient Http = CreateClient();
        private DateTime nextTryUtc;
        private string league = "";

        public DateTime QuotedUtc { get; private set; }

        public string Error { get; private set; } = "";

        public bool Loading { get; private set; }

        public abstract int Count { get; }

        protected abstract void Clear();

        /// <summary>Replaces the prices; throws <see cref="InvalidDataException"/> when the table is unusable.</summary>
        protected abstract (string League, DateTime Quoted) Read(string json);

        /// <summary>Keeps the league's table loaded and current. Cheap enough to call every frame.</summary>
        public void Need(string wanted)
        {
            var now = DateTime.UtcNow;
            if (Loading || string.IsNullOrEmpty(wanted)) return;
            if (wanted != league)
            {
                SetLeague(wanted);
                Clear();
                QuotedUtc = default;
                nextTryUtc = default;
                Error = "";
                try
                {
                    if (File.Exists(file)) Use(File.ReadAllText(file));
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException or InvalidDataException or FormatException)
                {
                    // A cache for another league, a stale or a damaged one: download it again.
                    Clear();
                }
            }

            if (Count > 0 && now - QuotedUtc > Usable) Clear();
            if (now < nextTryUtc || now - QuotedUtc < Fresh) return;
            Refresh();
        }

        public void Refresh()
        {
            if (Loading || league.Length == 0) return;
            Loading = true;
            nextTryUtc = DateTime.UtcNow + Retry;
            Task.Run(async () =>
            {
                try
                {
                    var json = await Http.GetStringAsync($"{Service}{name}?partition=gjf2&league={Uri.EscapeDataString(league)}").ConfigureAwait(false);
                    Use(json);
                    Error = "";
                    Directory.CreateDirectory(Path.GetDirectoryName(file)!);
                    File.WriteAllText(file + ".tmp", json);
                    File.Move(file + ".tmp", file, true);
                }
                catch (Exception ex)
                {
                    Error = ex.Message;
                }
                finally
                {
                    Loading = false;
                }
            });
        }

        internal void Use(string json)
        {
            var (tableLeague, quoted) = Read(json);
            if (tableLeague != league) { Clear(); throw new InvalidDataException("Price table of another league"); }
            if (DateTime.UtcNow - quoted > Usable) { Clear(); throw new InvalidDataException("Outdated price table"); }
            QuotedUtc = quoted;
        }

        internal void SetLeague(string value) => league = value;

        // The headers E-farm's own window sends for its tables.
        private static HttpClient CreateClient()
        {
            var client = new HttpClient { Timeout = TimeSpan.FromSeconds(8) };
            client.DefaultRequestHeaders.TryAddWithoutValidation("Accept", "*/*");
            client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent",
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) " +
                "exilence-next-tx-app/3.0.37 Chrome/136.0.7103.177 Electron/36.9.5 Safari/537.36");
            return client;
        }
    }
}
