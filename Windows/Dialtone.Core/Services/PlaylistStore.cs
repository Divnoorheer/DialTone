using System.Globalization;
using System.Text;
using Dialtone.Core.Models;

namespace Dialtone.Core.Services;

public sealed record UserPlaylist(string Id, string Name, List<string> TrackIds, DateTime CreatedAt, string? CoverImagePath = null);
public enum PlaylistError { EmptyName, NameTooLong, DuplicateName, NotFound }
public sealed class PlaylistStore
{
    private readonly string path; public List<UserPlaylist> Playlists { get; private set; } = new();
    public PlaylistStore(string? directory = null) { var root = directory ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Dialtone"); Directory.CreateDirectory(root); path = Path.Combine(root, "playlists.json"); Load(); }
    public void Load() { try { Playlists = File.Exists(path) ? System.Text.Json.JsonSerializer.Deserialize<List<UserPlaylist>>(File.ReadAllText(path)) ?? new() : new(); } catch { Playlists = new(); } }
    private void Save() => File.WriteAllText(path, System.Text.Json.JsonSerializer.Serialize(Playlists, new System.Text.Json.JsonSerializerOptions { WriteIndented = true }));
    public (UserPlaylist? Playlist, PlaylistError? Error) Create(string name) { var error = Validate(name); if (error is not null) return (null, error); var item = new UserPlaylist(Guid.NewGuid().ToString("N"), TextMatching.Flatten(name), new(), DateTime.UtcNow); Playlists.Add(item); Save(); return (item, null); }
    public PlaylistError? Rename(string id, string name) { var error = Validate(name, id); if (error is not null) return error; var i = Playlists.FindIndex(x => x.Id == id); if (i < 0) return PlaylistError.NotFound; Playlists[i] = Playlists[i] with { Name = TextMatching.Flatten(name) }; Save(); return null; }
    public bool Delete(string id) { var removed = Playlists.RemoveAll(x => x.Id == id) > 0; if (removed) Save(); return removed; }
    public bool Add(string id, string trackId) { var i = Playlists.FindIndex(x => x.Id == id); if (i < 0 || Playlists[i].TrackIds.Contains(trackId)) return false; Playlists[i].TrackIds.Add(trackId); Save(); return true; }
    public bool Remove(string id, string trackId) { var p = Playlists.FirstOrDefault(x => x.Id == id); if (p is null) return false; var removed = p.TrackIds.Remove(trackId); if (removed) Save(); return removed; }
    public bool Move(string id, int from, int to) { var p = Playlists.FirstOrDefault(x => x.Id == id); if (p is null || from < 0 || from >= p.TrackIds.Count || to < 0 || to >= p.TrackIds.Count) return false; var value = p.TrackIds[from]; p.TrackIds.RemoveAt(from); p.TrackIds.Insert(to, value); Save(); return true; }
    private PlaylistError? Validate(string value, string? sameId = null) { var name = TextMatching.Flatten(value); if (name.Length == 0) return PlaylistError.EmptyName; if (name.Length > 60) return PlaylistError.NameTooLong; var key = TextMatching.Normalize(name); if (Playlists.Any(x => x.Id != sameId && TextMatching.Normalize(x.Name) == key)) return PlaylistError.DuplicateName; return null; }
}
