using Dialtone.Core.Models;
using Dialtone.Core.Services;

namespace Dialtone.Tests;
public class CatalogTests
{
    [Fact] public void SearchIsCaseAndWhitespaceTolerant() => Assert.Contains(MockMusicData.Catalog.Search("  GLASS   frequency "), r => r.Title == "Glass Frequency");
    [Fact] public void MockCatalogHasExpectedCategories() { var c = MockMusicData.Catalog; Assert.Equal(8, c.Tracks.Count); Assert.Equal(4, c.Albums.Count); Assert.Equal(5, c.Artists.Count); Assert.Equal(4, c.Playlists.Count); Assert.Equal(4, c.Genres.Count); }
    [Fact] public void StableHashIsDeterministic() => Assert.Equal(MusicCatalogService.StableHash("Dialtone"), MusicCatalogService.StableHash("Dialtone"));
    [Fact] public void CategorySelectionWraps() { var s = new MusicCatalogService(); s.SetCatalog(MockMusicData.Catalog); s.MoveSelection(-1); Assert.Equal(7, s.SelectedIndex); }
    [Fact] public void CatalogStartsEmptyUntilMusicIsLoaded() => Assert.Empty(new MusicCatalogService().Catalog.Tracks);
    [Fact] public void LyricsFollowTimeline() { var lines = MockMusicData.Lyrics(MockMusicData.Tracks[0]); Assert.Equal(0, LyricsTimeline.CurrentIndex(lines[0].Time, lines)); Assert.Null(LyricsTimeline.CurrentIndex(0, lines)); }
    [Fact] public void LocalCatalogScanHonorsCancellationBeforeEnumeratingFiles()
    {
        using var cancellation = new CancellationTokenSource();
        cancellation.Cancel();

        Assert.ThrowsAny<OperationCanceledException>(() =>
            new LocalFolderCatalogProvider().Scan(Path.GetTempPath(), cancellation.Token));
    }
}
