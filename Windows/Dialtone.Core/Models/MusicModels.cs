using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using Dialtone.Core.Services;

namespace Dialtone.Core.Models;

public enum BrowseCategory { Songs, Albums, Artists, Genres, Playlists, LikedSongs }
public enum BrowseDestination { Home, Songs, Albums, Artists, Genres, Playlists, Library, Search, PlaylistDetail }

public sealed record MusicTrack(string Id, string Title, string ArtistId, string ArtistName, string AlbumId, string AlbumTitle, string Genre, double Duration, string AccentHex, int ArtworkSeed, string? PlaybackPath = null);
public sealed record MusicAlbum(string Id, string Title, string ArtistId, string ArtistName, IReadOnlyList<string> TrackIds, int ReleaseYear, string AccentHex, int ArtworkSeed, bool IsTagged = true, string? MusicBrainzId = null);
public sealed record MusicArtist(string Id, string Name, string Genre, string AccentHex, int ArtworkSeed);
public sealed record MusicGenre(string Id, string Name, IReadOnlyList<string> TrackIds, string AccentHex, int ArtworkSeed);
public sealed record MusicPlaylist(string Id, string Name, string Description, IReadOnlyList<string> TrackIds, string AccentHex, int ArtworkSeed, bool IsUserCreated = false, string? CoverImagePath = null);

public abstract record MusicSearchResult(string Id, string Title, string Subtitle, string AccentHex, int ArtworkSeed)
{
    public sealed record Playlist(MusicPlaylist Value) : MusicSearchResult($"playlist:{Value.Id}", Value.Name, Value.Description, Value.AccentHex, Value.ArtworkSeed);
    public sealed record Album(MusicAlbum Value) : MusicSearchResult($"album:{Value.Id}", Value.Title, Value.ArtistName, Value.AccentHex, Value.ArtworkSeed);
    public sealed record Artist(MusicArtist Value) : MusicSearchResult($"artist:{Value.Id}", Value.Name, Value.Genre, Value.AccentHex, Value.ArtworkSeed);
    public sealed record Track(MusicTrack Value) : MusicSearchResult($"track:{Value.Id}", Value.Title, $"{Value.ArtistName} · {Value.AlbumTitle}", Value.AccentHex, Value.ArtworkSeed);
}

public sealed class MusicNavigationState
{
    public BrowseDestination Destination { get; private set; } = BrowseDestination.Home;
    public MusicPlaylist? SelectedPlaylist { get; private set; }
    public bool IsHome => Destination == BrowseDestination.Home;
    public void Navigate(BrowseDestination destination) { Destination = destination; if (destination != BrowseDestination.PlaylistDetail) SelectedPlaylist = null; }
    public void OpenPlaylist(MusicPlaylist playlist) { SelectedPlaylist = playlist; Destination = BrowseDestination.PlaylistDetail; }
    public void ReturnHome() { Destination = BrowseDestination.Home; SelectedPlaylist = null; }
}

public sealed class MusicCatalog
{
    public IReadOnlyList<MusicTrack> Tracks { get; }
    public IReadOnlyList<MusicAlbum> Albums { get; }
    public IReadOnlyList<MusicArtist> Artists { get; }
    public IReadOnlyList<MusicPlaylist> Playlists { get; }
    public string? ScanNote { get; init; }
    public MusicCatalog(IEnumerable<MusicTrack> tracks, IEnumerable<MusicAlbum> albums, IEnumerable<MusicArtist> artists, IEnumerable<MusicPlaylist> playlists, string? scanNote = null)
    { Tracks = tracks.ToList(); Albums = albums.ToList(); Artists = artists.ToList(); Playlists = playlists.ToList(); ScanNote = scanNote; }
    public IReadOnlyList<MusicGenre> Genres => Tracks.Where(t => !string.IsNullOrWhiteSpace(t.Genre)).GroupBy(t => TextMatching.Normalize(t.Genre)).Select((g, i) => new MusicGenre($"genre-{MusicCatalogService.StableHash(g.Key):x}", g.First().Genre.Trim(), g.Select(t => t.Id).ToList(), new[] { "#2B1B6B", "#1A237E", "#4A148C", "#7B123E", "#0D47A1", "#1B5E20" }[i % 6], (int)(MusicCatalogService.StableHash(g.Key) % 997) + 300)).OrderByDescending(g => g.TrackIds.Count).ThenBy(g => g.Name).ToList();
    public IReadOnlyList<MusicArtist> ArtistsAlphabetical => Artists.OrderBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
    public IReadOnlyList<MusicSearchResult> AllSearchResults => Playlists.Select(x => new MusicSearchResult.Playlist(x)).Cast<MusicSearchResult>().Concat(Albums.Select(x => new MusicSearchResult.Album(x))).Concat(Artists.Select(x => new MusicSearchResult.Artist(x))).Concat(Tracks.Select(x => new MusicSearchResult.Track(x))).ToList();
    public IReadOnlyList<MusicSearchResult> Search(string query)
    {
        var normalized = TextMatching.Normalize(query); if (normalized.Length == 0) return AllSearchResults;
        var words = normalized.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        return AllSearchResults.Where(r => { var text = TextMatching.Normalize($"{r.Title} {r.Subtitle}"); return words.All(w => text.Contains(w, StringComparison.Ordinal) || text.Replace(" ", "").Contains(w.Replace(" ", ""), StringComparison.Ordinal)); }).ToList();
    }
}

public sealed record LyricLine(double Time, string Text);
public static class LyricsTimeline { public static int? CurrentIndex(double time, IReadOnlyList<LyricLine> lines) { int? result = null; for (var i = 0; i < lines.Count && lines[i].Time <= time; i++) result = i; return result; } }
public static class TextMatching
{
    public static string Normalize(string value) => string.Join(' ', value.Normalize(NormalizationForm.FormD).Where(c => CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark).ToArray()).ToLowerInvariant().Trim().Replace("  ", " ");
    public static string Flatten(string value) => Regex.Replace(value.Trim(), @"\s+", " ");
}
