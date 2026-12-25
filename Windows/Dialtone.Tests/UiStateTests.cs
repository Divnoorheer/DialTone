using Dialtone.Core.Models;
using Dialtone.Core.Services;

namespace Dialtone.Tests;
public class UiStateTests
{
    [Fact] public void CatalogServiceResetsSelectionOnCategoryChange() { var service = new MusicCatalogService(); service.SetCatalog(MockMusicData.Catalog); service.MoveSelection(3); service.SetCategory(BrowseCategory.Albums); Assert.Equal(0, service.SelectedIndex); }
    [Fact] public void NavigationTracksPlaylistDetails() { var state = new MusicNavigationState(); var playlist = MockMusicData.Playlists[0]; state.OpenPlaylist(playlist); Assert.Equal(BrowseDestination.PlaylistDetail, state.Destination); Assert.Equal(playlist, state.SelectedPlaylist); }
}
