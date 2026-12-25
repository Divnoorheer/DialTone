using Dialtone.Core.Services;

namespace Dialtone.Tests;

public class SettingsStoreTests
{
    [Fact]
    public void FavoriteTrackIdsArePersistedWithSettings()
    {
        using var directory = new TemporaryDirectory();
        var store = new SettingsStore(directory.Path);

        store.Save(new DialtoneSettings { FavoriteTrackIds = ["track-b", "track-a"] });

        Assert.Equal(new[] { "track-b", "track-a" }, store.Load().FavoriteTrackIds);
    }

    [Fact]
    public void RecentlyPlayedTrackIdsArePersistedWithSettings()
    {
        using var directory = new TemporaryDirectory();
        var store = new SettingsStore(directory.Path);

        store.Save(new DialtoneSettings { RecentlyPlayedTrackIds = ["track-b", "track-a"] });

        Assert.Equal(new[] { "track-b", "track-a" }, store.Load().RecentlyPlayedTrackIds);
    }

    private sealed class TemporaryDirectory : IDisposable
    {
        public string Path { get; } = System.IO.Path.Combine(System.IO.Path.GetTempPath(), Guid.NewGuid().ToString());

        public TemporaryDirectory() => Directory.CreateDirectory(Path);

        public void Dispose() => Directory.Delete(Path, true);
    }
}
