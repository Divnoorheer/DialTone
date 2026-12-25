using System.Text;
using Dialtone.Core.Models;

namespace Dialtone.Core.Services;

public sealed class MusicCatalogService
{
    public MusicCatalog Catalog { get; private set; } = new([], [], [], []);
    public BrowseCategory Category { get; private set; } = BrowseCategory.Songs;
    public int SelectedIndex { get; private set; }
    public void SetCatalog(MusicCatalog catalog) { Catalog = catalog; SelectedIndex = 0; }
    public void SetCategory(BrowseCategory category) { Category = category; SelectedIndex = 0; }
    public void MoveSelection(int delta) { var count = ItemsFor(Category).Count; if (count > 0) SelectedIndex = (SelectedIndex + delta % count + count) % count; }
    public IReadOnlyList<object> ItemsFor(BrowseCategory category) => category switch { BrowseCategory.Songs => Catalog.Tracks.Cast<object>().ToList(), BrowseCategory.Albums => Catalog.Albums.Cast<object>().ToList(), BrowseCategory.Artists => Catalog.ArtistsAlphabetical.Cast<object>().ToList(), BrowseCategory.Genres => Catalog.Genres.Cast<object>().ToList(), BrowseCategory.Playlists => Catalog.Playlists.Cast<object>().ToList(), _ => Array.Empty<object>() };
    public static ulong StableHash(string value) { unchecked { ulong hash = 14695981039346656037UL; foreach (var b in Encoding.UTF8.GetBytes(value.Normalize().ToLowerInvariant())) { hash ^= b; hash *= 1099511628211UL; } return hash; } }
    public static string StableId(string absolutePath) => $"local-{StableHash(Path.GetFullPath(absolutePath)):x16}";
}
