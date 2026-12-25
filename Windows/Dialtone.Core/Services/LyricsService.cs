using System.Net.Http.Json;
using Dialtone.Core.Models;

namespace Dialtone.Core.Services;

public sealed class LyricsService
{
    private readonly HttpClient client;
    private readonly string cacheDirectory;
    public LyricsService(HttpClient? client = null, string? cacheDirectory = null) { this.client = client ?? new HttpClient(); this.cacheDirectory = cacheDirectory ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Dialtone", "Cache"); Directory.CreateDirectory(this.cacheDirectory); }
    public async Task<LyricsContent?> GetAsync(MusicTrack track, bool onlineEnabled, CancellationToken cancellationToken = default)
    {
        if (!string.IsNullOrWhiteSpace(track.PlaybackPath)) { var path = Path.ChangeExtension(track.PlaybackPath, ".lrc"); if (File.Exists(path)) return new(LrcParser.Parse(await File.ReadAllTextAsync(path, cancellationToken)), true, "Local .lrc file"); }
        if (!onlineEnabled || string.IsNullOrWhiteSpace(track.ArtistName) || string.IsNullOrWhiteSpace(track.Title) || track.Duration <= 0) return null;
        try { var url = $"https://lrclib.net/api/get?artist_name={Uri.EscapeDataString(track.ArtistName)}&track_name={Uri.EscapeDataString(track.Title)}&duration={Math.Round(track.Duration)}"; using var response = await client.GetAsync(url, cancellationToken); if (!response.IsSuccessStatusCode) return null; var payload = await response.Content.ReadFromJsonAsync<LrclibPayload>(cancellationToken); if (payload is null) return null; var lines = !string.IsNullOrWhiteSpace(payload.SyncedLyrics) ? LrcParser.Parse(payload.SyncedLyrics) : payload.PlainLyrics?.Split('\n').Where(x => !string.IsNullOrWhiteSpace(x)).Select(x => new LyricLine(0, x.Trim())).ToList() ?? new(); return new(lines, !string.IsNullOrWhiteSpace(payload.SyncedLyrics), "LRCLIB"); } catch { return null; }
    }
    public void ClearCache() { if (Directory.Exists(cacheDirectory)) foreach (var f in Directory.EnumerateFiles(cacheDirectory, "lyrics-*")) File.Delete(f); }
    private sealed class LrclibPayload { public string? SyncedLyrics { get; set; } public string? PlainLyrics { get; set; } }
}
