using Dialtone.Core.Services;

namespace Dialtone.Tests;
public class PlaylistStoreTests
{
    [Fact] public void PlaylistNamesFlattenAndRejectDuplicates() { using var dir = new TempDirectory(); var store = new PlaylistStore(dir.Path); var made = store.Create("Night\n Drive"); Assert.Null(made.Error); Assert.Equal("Night Drive", made.Playlist!.Name); Assert.Equal(PlaylistError.DuplicateName, store.Create("night drive").Error); }
    [Fact] public void PlaylistSongsCanAddRemoveAndMove() { using var dir = new TempDirectory(); var store = new PlaylistStore(dir.Path); var p = store.Create("Mix").Playlist!; Assert.True(store.Add(p.Id, "one")); Assert.True(store.Add(p.Id, "two")); Assert.True(store.Move(p.Id, 1, 0)); Assert.True(store.Remove(p.Id, "one")); Assert.Single(store.Playlists[0].TrackIds); }
    private sealed class TempDirectory : IDisposable { public string Path { get; } = System.IO.Path.Combine(System.IO.Path.GetTempPath(), Guid.NewGuid().ToString()); public TempDirectory() => Directory.CreateDirectory(Path); public void Dispose() => Directory.Delete(Path, true); }
}
