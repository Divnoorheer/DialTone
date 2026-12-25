using Dialtone.Core.Models;
using TagLib;

namespace Dialtone.Core.Services;

public sealed record ScanResult(MusicCatalog Catalog, IReadOnlyList<string> SkippedFiles);
public sealed class LocalFolderCatalogProvider
{
    private static readonly HashSet<string> Supported = new(StringComparer.OrdinalIgnoreCase) { ".mp3", ".wav", ".aif", ".aiff", ".m4a", ".m4b", ".aac", ".wma", ".flac" };
    public ScanResult Scan(string folder, CancellationToken cancellationToken = default)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var skipped = new List<string>(); var files = Directory.EnumerateFiles(folder, "*.*", SearchOption.AllDirectories);
        var tracks = new List<MusicTrack>();
        foreach (var path in files)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (!Supported.Contains(Path.GetExtension(path))) { skipped.Add(path); continue; }
            try { var file = TagLib.File.Create(path); var tag = file.Tag; var title = string.IsNullOrWhiteSpace(tag.Title) ? Path.GetFileNameWithoutExtension(path) : tag.Title; var artist = tag.Performers?.FirstOrDefault() ?? Directory.GetParent(path)?.Name ?? "Unknown Artist"; var album = string.IsNullOrWhiteSpace(tag.Album) ? Directory.GetParent(path)?.Name ?? "Unknown Album" : tag.Album; var genre = tag.Genres?.FirstOrDefault() ?? ""; var id = MusicCatalogService.StableId(path); tracks.Add(new MusicTrack(id, title, MusicCatalogService.StableId(artist), artist, MusicCatalogService.StableId(album + artist), album, genre, file.Properties.Duration.TotalSeconds, "#3C4B78", (int)(MusicCatalogService.StableHash(id) % 997), path)); cancellationToken.ThrowIfCancellationRequested(); }
            catch (OperationCanceledException) { throw; }
            catch { skipped.Add(path); }
        }
        var albums = tracks.GroupBy(t => t.AlbumId).Select(g => { var first = g.First(); return new MusicAlbum(g.Key, first.AlbumTitle, first.ArtistId, first.ArtistName, g.Select(t => t.Id).ToList(), 0, first.AccentHex, first.ArtworkSeed, !string.IsNullOrWhiteSpace(first.AlbumTitle)); }).ToList();
        var artists = tracks.GroupBy(t => t.ArtistId).Select(g => { var first = g.First(); return new MusicArtist(g.Key, first.ArtistName, first.Genre, first.AccentHex, first.ArtworkSeed); }).ToList();
        var all = new MusicPlaylist("all-files", "All Files", $"{tracks.Count} local tracks", tracks.Select(t => t.Id).ToList(), "#3C4B78", 1);
        var playlists = new List<MusicPlaylist> { all };
        playlists.AddRange(tracks.GroupBy(t => Path.GetFileName(Path.GetDirectoryName(t.PlaybackPath!)!)).Where(g => g.Count() >= 2).Select(g => new MusicPlaylist("folder-" + MusicCatalogService.StableHash(g.Key).ToString("x"), g.Key, "Local folder", g.Select(t => t.Id).ToList(), "#263238", 2)));
        var note = skipped.Count == 0 ? null : $"{skipped.Count} files could not be read or are unsupported.";
        return new ScanResult(new MusicCatalog(tracks, albums, artists, playlists, note), skipped);
    }
    public static IReadOnlyCollection<string> SupportedExtensions => Supported;
}
