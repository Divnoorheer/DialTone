using System.Net.Http.Headers;
using System.Text.Json;
using Dialtone.Core.Models;

namespace Dialtone.Core.Services;

public sealed record ArtworkResult(byte[]? Data, string Source, string AccentHex);
public sealed class ArtworkService
{
    private static readonly string[] Names = { "cover", "folder", "front", "album", "albumart", "artwork" };
    private readonly HttpClient client;
    private readonly string cacheDirectory;
    public ArtworkService(HttpClient? client = null, string? cacheDirectory = null) { this.client = client ?? new HttpClient(); this.client.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("Dialtone", "1.0")); this.cacheDirectory = cacheDirectory ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Dialtone", "Cache"); Directory.CreateDirectory(this.cacheDirectory); }
    public ArtworkResult Default(string accentHex) => new(null, "default", accentHex);
    public async Task<ArtworkResult> ForTrackAsync(MusicTrack track, CancellationToken cancellationToken = default)
    {
        if (!string.IsNullOrWhiteSpace(track.PlaybackPath))
        {
            using var audioFile = TagLib.File.Create(track.PlaybackPath);
            var pictures = audioFile.Tag.Pictures;
            var picture = pictures.FirstOrDefault(item => item.Type == TagLib.PictureType.FrontCover)
                ?? pictures.FirstOrDefault();
            if (picture?.Data.Data is { Length: > 0 } embedded)
                return new(embedded, "embedded", track.AccentHex);

            var directory = Path.GetDirectoryName(track.PlaybackPath)!;
            foreach (var stem in Names)
            foreach (var ext in new[] { ".jpg", ".jpeg", ".png" })
            {
                var path = Path.Combine(directory, stem + ext);
                if (File.Exists(path))
                    return new(await File.ReadAllBytesAsync(path, cancellationToken), "local", track.AccentHex);
            }
        }

        var key = MusicCatalogService.StableHash($"{track.ArtistName}|{track.AlbumTitle}").ToString("x"); var cached = Directory.EnumerateFiles(cacheDirectory, key + ".*").FirstOrDefault(); if (cached is not null) return new(await File.ReadAllBytesAsync(cached, cancellationToken), "cache", track.AccentHex);
        return Default(track.AccentHex);
    }
    public async Task<ArtworkResult> FindOnlineAsync(MusicTrack track, string? fanartKey, bool enabled, CancellationToken cancellationToken = default)
    {
        var local = await ForTrackAsync(track, cancellationToken); if (local.Source is "local" or "cache" || !enabled) return local;
        try
        {
            if (!string.IsNullOrWhiteSpace(fanartKey))
            {
                using var fanart = await client.GetAsync($"https://webservice.fanart.tv/v3/music/{Uri.EscapeDataString(track.ArtistName)}?api_key={Uri.EscapeDataString(fanartKey)}", cancellationToken);
                if (fanart.IsSuccessStatusCode) { using var json = JsonDocument.Parse(await fanart.Content.ReadAsStreamAsync(cancellationToken)); var image = json.RootElement.TryGetProperty("artistthumb", out var thumbs) && thumbs.GetArrayLength() > 0 ? thumbs[0].GetProperty("url").GetString() : null; var result = await DownloadAsync(image, "fanart", track.AccentHex, cancellationToken); if (result is not null) return result; }
            }
            using var search = await client.GetAsync($"https://musicbrainz.org/ws/2/artist/?query=artist:{Uri.EscapeDataString(track.ArtistName)}&fmt=json&limit=5", cancellationToken);
            if (search.IsSuccessStatusCode) { using var json = JsonDocument.Parse(await search.Content.ReadAsStreamAsync(cancellationToken)); foreach (var artist in json.RootElement.GetProperty("artists").EnumerateArray()) if (TextMatching.Normalize(artist.GetProperty("name").GetString() ?? "") == TextMatching.Normalize(track.ArtistName)) { var id = artist.GetProperty("id").GetString(); var result = await DownloadAsync($"https://coverartarchive.org/release-group/{id}/front-500", "cover-art-archive", track.AccentHex, cancellationToken); if (result is not null) return result; break; } }
        }
        catch (HttpRequestException) { }
        catch (JsonException) { }
        return local;
    }
    private async Task<ArtworkResult?> DownloadAsync(string? url, string source, string accent, CancellationToken cancellationToken) { if (string.IsNullOrWhiteSpace(url)) return null; using var response = await client.GetAsync(url, cancellationToken); if (!response.IsSuccessStatusCode || response.Content.Headers.ContentLength > 8 * 1024 * 1024) return null; var bytes = await response.Content.ReadAsByteArrayAsync(cancellationToken); if (bytes.Length == 0) return null; return new ArtworkResult(bytes, source, accent); }
    public void ClearCache() { if (Directory.Exists(cacheDirectory)) foreach (var file in Directory.EnumerateFiles(cacheDirectory)) File.Delete(file); }
}
