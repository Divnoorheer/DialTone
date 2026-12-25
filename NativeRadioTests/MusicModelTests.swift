import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import NativeRadio

@MainActor
final class MusicModelTests: XCTestCase {
    func testMockCatalogHasFictionalMusicCollections() {
        let catalog = MockMusicData.catalog

        XCTAssertFalse(catalog.tracks.isEmpty)
        XCTAssertFalse(catalog.albums.isEmpty)
        XCTAssertFalse(catalog.artists.isEmpty)
        XCTAssertFalse(catalog.playlists.isEmpty)
        XCTAssertEqual(Set(catalog.allSearchResults.map(\.id)).count, catalog.allSearchResults.count)
    }

    func testSearchIsCaseInsensitiveAndWhitespaceTolerantAcrossEntities() {
        let catalog = MockMusicData.catalog

        let playlistResults = catalog.search(query: "  LATE   CHECKOUT ")
        let albumResults = catalog.search(query: "  gLaSs   fReQuEnCy ")
        let artistResults = catalog.search(query: "  JUNE   MERIDIAN ")
        let trackResults = catalog.search(query: "  NO   FIXED   ADDRESS ")

        XCTAssertTrue(playlistResults.contains { if case .playlist(let playlist) = $0 { return playlist.id == "late-checkout" }; return false })
        XCTAssertTrue(albumResults.contains { if case .album(let album) = $0 { return album.id == "glass-frequency" }; return false })
        XCTAssertTrue(artistResults.contains { if case .artist(let artist) = $0 { return artist.id == "june-meridian" }; return false })
        XCTAssertTrue(trackResults.contains { if case .track(let track) = $0 { return track.id == "no-fixed-address" }; return false })
    }

    func testSearchMatchesMetadataAndReturnsNoMatchesWhenNeeded() {
        let catalog = MockMusicData.catalog

        let metadataResults = catalog.search(query: "  LEFT   FIELD  ")
        XCTAssertTrue(metadataResults.contains { if case .artist(let artist) = $0 { return artist.id == "static-club" }; return false })
        XCTAssertTrue(metadataResults.contains { if case .track(let track) = $0 { return track.id == "glass-frequency" }; return false })
        XCTAssertEqual(catalog.search(query: "nothing from this catalog"), [])
        XCTAssertEqual(catalog.search(query: "   ").count, catalog.allSearchResults.count)
    }

    func testPrimaryCategoriesMapToLocalCatalogCollections() {
        let controller = MusicOverlayController()

        controller.selectCategory(.songs)
        XCTAssertEqual(controller.currentBrowseResults.count, controller.catalog.tracks.count)
        XCTAssertEqual(controller.navigationState.destination, .songs)

        controller.selectCategory(.albums)
        XCTAssertEqual(controller.currentBrowseResults.count, controller.catalog.albums.count)

        controller.selectCategory(.playlists)
        XCTAssertEqual(controller.currentBrowseResults.count, controller.catalog.playlists.count)

        controller.selectCategory(.likedSongs)
        XCTAssertEqual(controller.currentBrowseResults, [])
        XCTAssertEqual(controller.navigationState.destination, .library)
    }

    func testUpAndDownCycleCategoriesWithWrapAndResetSelection() {
        let controller = MusicOverlayController()
        XCTAssertEqual(BrowseCategory.allCases, [.songs, .albums, .artists, .genres, .playlists, .likedSongs])
        XCTAssertEqual(controller.activeCategory, .songs)
        controller.select(index: 2)

        controller.selectNextCategory()
        XCTAssertEqual(controller.activeCategory, .albums)
        XCTAssertEqual(controller.selectionIndex, 0)

        for expected in [BrowseCategory.artists, .genres, .playlists, .likedSongs, .songs] {
            controller.selectNextCategory()
            XCTAssertEqual(controller.activeCategory, expected)
        }

        controller.selectPreviousCategory()
        XCTAssertEqual(controller.activeCategory, .likedSongs, "up from the first wraps to the last")
    }

    func testLikedSongsCategoryShowsOnlyFavoritedTracksAndHasAnEmptyState() {
        let controller = MusicOverlayController()
        let favorite = controller.catalog.tracks[0]
        let otherTrack = controller.catalog.tracks[1]

        controller.toggleFavorite(for: favorite)
        controller.toggleFavorite(for: otherTrack)
        controller.selectCategory(.likedSongs)

        XCTAssertEqual(controller.currentBrowseResults, [.track(favorite), .track(otherTrack)])
        XCTAssertEqual(controller.activeCategory, .likedSongs)
        XCTAssertEqual(controller.navigationState.destination, .library)

        controller.toggleFavorite(for: favorite)
        controller.toggleFavorite(for: otherTrack)
        XCTAssertTrue(controller.currentBrowseResults.isEmpty)
        XCTAssertEqual(controller.emptyCatalogMessage, "Like a song to find it here.")
    }

    func testLikedSongsPersistAcrossControllersAndCatalogReloads() {
        let suiteName = "NativeRadioFavoritesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = FavoriteTrackStore(defaults: defaults)
        let first = MusicOverlayController(favoriteTrackStore: store)
        let likedTrack = first.catalog.tracks[0]

        first.toggleFavorite(for: likedTrack)

        let restored = MusicOverlayController(favoriteTrackStore: FavoriteTrackStore(defaults: defaults))
        XCTAssertTrue(restored.playerState.favoriteTrackIDs.contains(likedTrack.id))
        restored.applyCatalog(restored.catalog, lyrics: MockLyricsProvider())
        XCTAssertTrue(restored.playerState.favoriteTrackIDs.contains(likedTrack.id))
        restored.selectCategory(.likedSongs)
        XCTAssertEqual(restored.currentBrowseResults.filter {
            if case .track(let track) = $0 { return track.id == likedTrack.id }
            return false
        }.count, 1)
    }

    func testSelectingAnotherAudioTrackRequestsAShortFadeTransition() {
        let audio = FakeAudioPlayback()
        let controller = MusicOverlayController(audio: audio)
        let track = MusicTrack(
            id: "local-fade", title: "Fade Test", artistID: "artist", artistName: "Artist",
            albumID: "album", albumTitle: "Album", genre: "Test", duration: 30,
            accentHex: "#000000", artworkSeed: 1, playbackURL: URL(fileURLWithPath: "/tmp/fade-test.wav")
        )

        controller.selectTrack(track)

        XCTAssertEqual(audio.transitions.count, 1)
        XCTAssertEqual(audio.transitions[0].0, track.playbackURL)
        XCTAssertTrue(audio.transitions[0].1)
        XCTAssertEqual(audio.transitions[0].2, 0.35, accuracy: 0.001)
    }

    func testCategoryTransitionReportsDirectionIncludingWrap() {
        let controller = MusicOverlayController()
        let start = controller.categoryTransition.id

        controller.selectNextCategory()
        XCTAssertEqual(controller.categoryTransition.direction, 1)
        XCTAssertEqual(controller.categoryTransition.id, start + 1)

        controller.selectPreviousCategory()
        XCTAssertEqual(controller.categoryTransition.direction, -1)

        controller.selectPreviousCategory() // wraps Songs -> Liked Songs, still "up"
        XCTAssertEqual(controller.activeCategory, .likedSongs)
        XCTAssertEqual(controller.categoryTransition.direction, -1)

        controller.selectNextCategory() // wraps Liked Songs -> Songs, still "down"
        XCTAssertEqual(controller.activeCategory, .songs)
        XCTAssertEqual(controller.categoryTransition.direction, 1)
    }

    func testEveryMockTrackHasOrderedLyricsInsideItsDuration() {
        let provider = MockLyricsProvider()
        for track in MockMusicData.tracks {
            let lines = provider.lyrics(for: track)
            XCTAssertFalse(lines.isEmpty, "\(track.title) has no lyrics")
            XCTAssertEqual(lines, lines.sorted { $0.time < $1.time })
            XCTAssertLessThan(lines.last?.time ?? 0, track.duration)
        }
    }

    func testLyricsTimelinePicksTheLineBeingSung() {
        let lines = [LyricLine(time: 10, text: "a"), LyricLine(time: 20, text: "b"), LyricLine(time: 30, text: "c")]
        XCTAssertNil(LyricsTimeline.currentIndex(at: 5, in: lines))
        XCTAssertEqual(LyricsTimeline.currentIndex(at: 10, in: lines), 0)
        XCTAssertEqual(LyricsTimeline.currentIndex(at: 29.9, in: lines), 1)
        XCTAssertEqual(LyricsTimeline.currentIndex(at: 500, in: lines), 2)
        XCTAssertNil(LyricsTimeline.currentIndex(at: 1, in: []))
    }

    func testPlaybackClockAdvancesLyricsOnlyWhilePlaying() throws {
        let controller = MusicOverlayController()
        let track = try XCTUnwrap(controller.playerState.currentTrack)

        controller.tickPlaybackClock(elapsed: 30)
        XCTAssertEqual(controller.playerState.progress, 0, "paused player must not advance")

        controller.togglePlayPause()
        XCTAssertNil(controller.currentLyricIndex)
        controller.tickPlaybackClock(elapsed: 40)
        XCTAssertEqual(controller.playerState.progress, 40 / track.duration, accuracy: 0.0001)
        let index = try XCTUnwrap(controller.currentLyricIndex)
        XCTAssertGreaterThan(index, 0)

        controller.seekToLyric(at: 0)
        XCTAssertEqual(controller.currentLyricIndex, 0)
    }

    func testPlaybackClockMovesToNextTrackAtTheEnd() {
        let controller = MusicOverlayController()
        controller.selectTrack(MockMusicData.tracks[0])
        controller.selectTrack(MockMusicData.tracks[1])
        controller.selectTrack(MockMusicData.tracks[0])
        let first = controller.playerState.currentTrack?.id

        controller.tickPlaybackClock(elapsed: 10_000)

        XCTAssertNotEqual(controller.playerState.currentTrack?.id, first)
        XCTAssertTrue(controller.playerState.isPlaying)
        XCTAssertEqual(controller.playerState.progress, 0, accuracy: 0.0001)
    }

    func testGoBackStepsThroughOneLevelAtATime() throws {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectCategory(.albums)
        controller.confirmSelection() // opens an album song list
        XCTAssertEqual(controller.navigationState.destination, .playlistDetail)
        controller.toggleLyrics()
        XCTAssertTrue(controller.isLyricsPresented)

        // Backspace and Escape both peel back one layer: first the lyrics panel, then the song list.
        controller.goBack(closesOverlayWhenEmpty: false)
        XCTAssertFalse(controller.isLyricsPresented)
        XCTAssertEqual(controller.navigationState.destination, .playlistDetail, "only the panel closed")

        controller.goBack(closesOverlayWhenEmpty: false)
        XCTAssertEqual(controller.navigationState.destination, .albums, "then the song list")
    }

    func testBackspaceStaysInTheBrowserButEscapeClosesIt() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.present()
        XCTAssertTrue(controller.isPresented)

        controller.goBack(closesOverlayWhenEmpty: false) // Backspace at the top level
        XCTAssertTrue(controller.isPresented, "Backspace does not quit the overlay")

        controller.goBack(closesOverlayWhenEmpty: true) // Escape at the top level
        XCTAssertFalse(controller.isPresented, "Escape with nothing to go back from closes it")
    }

    func testGoBackClosesTheMenuBeforeThePanel() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.toggleEqualizer()
        controller.beginAddToPlaylist([MockMusicData.tracks[0]])
        XCTAssertNotNil(controller.playlistPicker)

        controller.goBack(closesOverlayWhenEmpty: false)
        XCTAssertNil(controller.playlistPicker, "the menu in front closes first")
    }

    func testOpeningAnAlbumClosesTheLyricsAndEqualizerPanels() throws {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectCategory(.albums)
        controller.toggleLyrics()
        XCTAssertTrue(controller.isLyricsPresented)

        controller.confirmSelection() // open the album's song list
        XCTAssertEqual(controller.navigationState.destination, .playlistDetail)
        XCTAssertFalse(controller.isLyricsPresented, "the panel must not float on top of the album")
        XCTAssertFalse(controller.isEqualizerPresented)
    }

    func testPanelsDoNotReopenByThemselvesWhenLeavingAList() throws {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectCategory(.albums)
        controller.toggleEqualizer()
        controller.confirmSelection() // open an album song list -> closes the panel
        XCTAssertFalse(controller.isEqualizerPresented)

        controller.closeDetail() // back to the carousel: it stays closed, as asked
        XCTAssertFalse(controller.isEqualizerPresented, "it stays closed until the user presses the button again")

        controller.toggleEqualizer()
        XCTAssertTrue(controller.isEqualizerPresented, "the button still works")
    }

    func testSwitchingBetweenCarouselsLeavesThePanelsOpen() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.toggleLyrics()
        controller.selectCategory(.albums)
        controller.selectCategory(.artists)
        controller.selectCategory(.songs)
        XCTAssertTrue(controller.isLyricsPresented, "moving between Songs/Albums/Artists keeps lyrics open")
        controller.goHome()
        XCTAssertTrue(controller.isLyricsPresented, "returning home keeps it open too")
    }

    func testOpeningSearchClosesThePanels() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.toggleEqualizer()
        controller.openSearch()
        XCTAssertFalse(controller.isEqualizerPresented, "search is a list, so it closes the panel")
    }

    func testLyricsToggle() {
        let controller = MusicOverlayController()
        XCTAssertFalse(controller.isLyricsPresented)
        controller.toggleLyrics()
        XCTAssertTrue(controller.isLyricsPresented)
        controller.toggleLyrics()
        XCTAssertFalse(controller.isLyricsPresented)
    }

    func testCarouselSelectionWrapsAndActivatesSelectedSong() throws {
        let controller = MusicOverlayController()
        controller.selectCategory(.songs)

        controller.select(index: -1)
        XCTAssertEqual(controller.selectionIndex, controller.catalog.tracks.count - 1)
        // Result IDs carry their kind as a prefix ("track:<id>").
        XCTAssertEqual(controller.previousBrowseResult?.id, "track:" + controller.catalog.tracks[controller.catalog.tracks.count - 2].id)
        XCTAssertEqual(controller.nextBrowseResult?.id, "track:" + controller.catalog.tracks[0].id)

        let firstTrack = try XCTUnwrap(controller.catalog.tracks.first)
        controller.select(index: 0)
        controller.confirmSelection()
        XCTAssertEqual(controller.playerState.currentTrack?.id, firstTrack.id)
        XCTAssertTrue(controller.playerState.isPlaying)
    }

    func testSearchPanelKeepsRecentSearchesAndReturnsToCarousel() {
        let controller = MusicOverlayController()
        controller.selectCategory(.albums)
        controller.openSearch()

        XCTAssertTrue(controller.isSearchPresented)
        XCTAssertEqual(controller.navigationState.destination, .search)
        let localTitles = Set(controller.catalog.playlists.map(\.name)
            + controller.catalog.albums.map(\.title)
            + controller.catalog.tracks.map(\.title))
        XCTAssertEqual(controller.suggestedSearches.count, 5)
        XCTAssertTrue(controller.suggestedSearches.allSatisfy { localTitles.contains($0) })

        controller.updateSearchQuery("  glass   frequency ")
        controller.commitSearch()

        XCTAssertEqual(controller.recentSearches, ["glass   frequency"])
        XCTAssertTrue(controller.searchResults.contains { $0.title == "Glass Frequency" })
        XCTAssertEqual(controller.navigationState.destination, .search)

        controller.closeSearch()
        XCTAssertFalse(controller.isSearchPresented)
        XCTAssertEqual(controller.navigationState.destination, .albums)
        XCTAssertTrue(controller.searchResults.isEmpty)
    }

    func testMultiWordReturnSubmissionRecordsRecentSearch() {
        let controller = MusicOverlayController()
        controller.openSearch()
        controller.updateSearchQuery("no fixed address")

        controller.commitSearch()

        XCTAssertEqual(controller.recentSearches, ["no fixed address"])
        XCTAssertTrue(controller.searchResults.contains { $0.title == "No Fixed Address" })
        XCTAssertEqual(controller.navigationState.destination, .search)
    }

    func testSearchDismissalAndDetailTransitionResetAllSearchState() throws {
        let controller = MusicOverlayController()
        controller.selectCategory(.playlists)
        controller.openSearch()
        controller.updateSearchQuery("late checkout")
        controller.closeSearch()

        XCTAssertEqual(controller.navigationState.destination, .playlists)
        XCTAssertEqual(controller.searchQuery, "")
        XCTAssertFalse(controller.isSearchPresented)
        XCTAssertTrue(controller.searchResults.isEmpty)

        controller.openSearch()
        controller.updateSearchQuery("late checkout")
        let result = try XCTUnwrap(controller.searchResults.first { $0.title == "Late Checkout" })
        controller.select(result: result)

        XCTAssertEqual(controller.navigationState.destination, .playlistDetail)
        XCTAssertEqual(controller.searchQuery, "")
        XCTAssertFalse(controller.isSearchPresented)
        XCTAssertTrue(controller.searchResults.isEmpty)
    }

    func testOpenSearchStaysOpenWhenInputIsEmptyOrWhitespace() {
        let controller = MusicOverlayController()
        controller.selectCategory(.albums)
        controller.openSearch()

        controller.updateSearchQuery("   \n  ")
        XCTAssertTrue(controller.isSearchPresented)
        XCTAssertEqual(controller.navigationState.destination, .search)
        XCTAssertTrue(controller.searchResults.isEmpty)

        controller.updateSearchQuery("glass")
        XCTAssertFalse(controller.searchResults.isEmpty)
        controller.updateSearchQuery("")
        XCTAssertTrue(controller.isSearchPresented)
        XCTAssertTrue(controller.searchResults.isEmpty)

        controller.closeSearch()
        XCTAssertFalse(controller.isSearchPresented)
        XCTAssertEqual(controller.navigationState.destination, .albums)
    }

    func testRedundantEmptyUpdateRightAfterOpeningDoesNotCloseSearch() {
        let controller = MusicOverlayController()
        controller.openSearch()
        controller.updateSearchQuery("")
        XCTAssertTrue(controller.isSearchPresented)
        XCTAssertEqual(controller.navigationState.destination, .search)
    }

    func testClearSearchEmptiesTextButKeepsSearchOpen() {
        let controller = MusicOverlayController()
        controller.openSearch()
        controller.updateSearchQuery("glass")
        controller.clearSearch()

        XCTAssertTrue(controller.isSearchPresented)
        XCTAssertEqual(controller.searchQuery, "")
        XCTAssertTrue(controller.searchResults.isEmpty)
    }

    func testControllerClearsSearchWhenBrowseChangesOrPlaylistOpens() throws {
        let controller = MusicOverlayController()
        controller.navigate(to: .songs)
        controller.updateSearchQuery("glass")
        XCTAssertEqual(controller.navigationState.destination, .search)

        controller.navigate(to: .albums)
        XCTAssertEqual(controller.searchQuery, "")
        XCTAssertTrue(controller.searchResults.isEmpty)
        XCTAssertEqual(controller.navigationState.destination, .albums)

        controller.updateSearchQuery("late checkout")
        let playlistResult = try XCTUnwrap(controller.searchResults.first { result in
            guard case .playlist(let playlist) = result else { return false }
            return playlist.id == "late-checkout"
        })
        controller.select(result: playlistResult)

        XCTAssertEqual(controller.navigationState.destination, .playlistDetail)
        XCTAssertEqual(controller.navigationState.selectedPlaylist?.id, "late-checkout")
        XCTAssertEqual(controller.searchQuery, "")
        XCTAssertTrue(controller.searchResults.isEmpty)
    }

    func testControllerTreatsWhitespaceSearchAsBrowseState() {
        let controller = MusicOverlayController()
        controller.navigate(to: .songs)
        controller.updateSearchQuery("   ")

        XCTAssertEqual(controller.navigationState.destination, .songs)
        XCTAssertEqual(controller.currentBrowseResults.count, controller.catalog.tracks.count)
    }

    func testControllerLeavesSelectionKeysForTextEntry() {
        XCTAssertTrue(MusicOverlayController.isTextEntryResponder(NSTextField()))
        XCTAssertTrue(MusicOverlayController.isTextEntryResponder(NSTextView()))
        XCTAssertFalse(MusicOverlayController.isTextEntryResponder(NSView()))
    }

    func testControllerEnqueueReportsAddedAndAlreadyQueuedStates() {
        let controller = MusicOverlayController()
        let track = controller.catalog.tracks[1]

        XCTAssertEqual(controller.enqueue(track), .enqueued)
        XCTAssertEqual(controller.playerState.queue.count, 2)
        XCTAssertTrue(controller.queueMessage?.contains("ADDED TO QUEUE") == true)
        XCTAssertEqual(controller.enqueue(track), .alreadyQueued)
        XCTAssertTrue(controller.queueMessage?.contains("ALREADY IN QUEUE") == true)
    }
    func testNavigationDestinationsPlaylistDetailAndHomeReturn() {
        var navigation = MusicNavigationState()

        for destination in [BrowseDestination.songs, .albums, .playlists, .library] {
            navigation.navigate(to: destination)
            XCTAssertEqual(navigation.destination, destination)
        }

        let playlist = try! XCTUnwrap(MockMusicData.playlists.first)
        navigation.openPlaylist(playlist)
        XCTAssertEqual(navigation.destination, .playlistDetail)
        XCTAssertEqual(navigation.selectedPlaylist, playlist)

        navigation.returnHome()
        XCTAssertTrue(navigation.isHome)
        XCTAssertNil(navigation.selectedPlaylist)
    }

    func testPlaylistDetailCanBeExitedByNavigatingToBrowseDestination() {
        var navigation = MusicNavigationState()
        navigation.openPlaylist(MockMusicData.playlists[0])
        navigation.navigate(to: .albums)

        XCTAssertEqual(navigation.destination, .albums)
        XCTAssertNil(navigation.selectedPlaylist)
    }

    func testPlayerControlsAndQueueWrapping() {
        let tracks = Array(MockMusicData.tracks.prefix(3))
        var player = MusicPlayerState(queue: tracks)

        XCTAssertEqual(player.currentTrack?.id, tracks[0].id)
        XCTAssertFalse(player.isPlaying)
        player.togglePlayPause()
        XCTAssertTrue(player.isPlaying)
        player.next()
        XCTAssertEqual(player.currentTrack?.id, tracks[1].id)
        player.previous()
        XCTAssertEqual(player.currentTrack?.id, tracks[0].id)
        player.previous()
        XCTAssertEqual(player.currentTrack?.id, tracks[2].id)
        player.nextTrack()
        XCTAssertEqual(player.currentTrack?.id, tracks[0].id)
    }

    func testPlayerSelectionProgressFavoritesAndQueueOperations() {
        let tracks = Array(MockMusicData.tracks.prefix(2))
        var player = MusicPlayerState(queue: tracks)

        player.setProgress(2)
        XCTAssertEqual(player.progress, 1)
        player.setProgress(-1)
        XCTAssertEqual(player.progress, 0)
        player.advance(by: tracks[0].duration / 2)
        XCTAssertEqual(player.progress, 0.5, accuracy: 0.001)

        player.toggleFavorite()
        XCTAssertTrue(player.isCurrentTrackFavorite)
        player.toggleFavorite(for: tracks[0])
        XCTAssertFalse(player.isCurrentTrackFavorite)

        let newTrack = MockMusicData.tracks[2]
        XCTAssertEqual(player.enqueue(newTrack), .enqueued)
        XCTAssertEqual(player.queue.count, 3)
        player.select(track: newTrack)
        XCTAssertEqual(player.currentTrack?.id, newTrack.id)
        XCTAssertTrue(player.isPlaying)
        player.removeFromQueue(trackID: newTrack.id)
        XCTAssertEqual(player.currentTrack?.id, tracks[1].id)
    }

    func testOverlayPanelCanBecomeKeyWithoutBecomingMain() {
        let panel = MusicOverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)

        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
    }

    func testOverlayHostingViewUsesFixedPanelSizing() {
        let controller = MusicOverlayController()
        let panel = controller.makePanel()

        guard let hostingView = panel.contentView as? NSHostingView<MusicOverlayView> else {
            return XCTFail("The overlay panel must host MusicOverlayView")
        }

        XCTAssertTrue(hostingView.sizingOptions.isEmpty)
        XCTAssertTrue(hostingView.autoresizingMask.contains(.width))
        XCTAssertTrue(hostingView.autoresizingMask.contains(.height))
    }

    func testDismissReversesPresentedState() {
        let controller = MusicOverlayController()
        controller.present()
        XCTAssertTrue(controller.isPresented)

        controller.dismiss()

        XCTAssertFalse(controller.isPresented)
    }

    func testStatusMenuExposesSelectorAndSettingsFallback() {
        let appDelegate = AppDelegate()
        let menu = appDelegate.makeStatusMenu()

        XCTAssertEqual(menu.items.map(\.title), ["Show Music Browser", "Settings…", "", "Quit Dialtone"])
        XCTAssertTrue(menu.item(withTitle: "Show Music Browser")?.target === appDelegate)
        XCTAssertEqual(menu.item(withTitle: "Show Music Browser")?.action, #selector(AppDelegate.showMusicBrowser))

        let settingsItem = try! XCTUnwrap(menu.item(withTitle: "Settings…"))
        XCTAssertTrue(settingsItem.target === appDelegate)
        XCTAssertEqual(settingsItem.action, #selector(AppDelegate.showSettings))
        XCTAssertNil(settingsItem.view, "a real menu action, not an embedded SwiftUI link")
    }

    func testDefaultShortcutIsOptionQ() {
        XCTAssertEqual(ShortcutBinding.defaultBinding.keyCode, 12)
        XCTAssertEqual(ShortcutBinding.defaultBinding.displayName, "⌥Q")
    }

    func testShortcutCodableRoundTrip() throws {
        let original = ShortcutBinding(keyCode: 13, carbonModifiers: 1 << 8 | 1 << 9)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ShortcutBinding.self, from: data)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.displayName, "⇧⌘W")
    }

    func testSuccessfulRegistrationStateSurvivesFailedReplacement() {
        var registrationAllowed = true
        let manager = GlobalShortcutManager(registrationOverride: { _ in registrationAllowed })
        let replacement = ShortcutBinding(keyCode: 13, carbonModifiers: UInt32(optionKey))

        manager.register(binding: replacement)
        XCTAssertTrue(manager.isShortcutRegistered)

        registrationAllowed = false
        manager.restoreDefault()

        XCTAssertTrue(manager.isShortcutRegistered)
        XCTAssertEqual(manager.binding, replacement)
    }

    func testShortcutPersistsAndRestoresDefault() {
        let suiteName = "NativeRadioTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let replacement = ShortcutBinding(keyCode: 13, carbonModifiers: UInt32(optionKey))
        let manager = GlobalShortcutManager(defaults: defaults, registrationOverride: { _ in true })

        XCTAssertEqual(manager.binding, .defaultBinding)
        XCTAssertFalse(manager.isShortcutRegistered)
        manager.register(binding: replacement)
        XCTAssertEqual(manager.binding, replacement)
        XCTAssertTrue(manager.isShortcutRegistered)

        let reloaded = GlobalShortcutManager(defaults: defaults, registrationOverride: { _ in true })
        XCTAssertEqual(reloaded.binding, replacement)
        XCTAssertFalse(reloaded.isShortcutRegistered)
        reloaded.restoreDefault()
        XCTAssertEqual(reloaded.binding, .defaultBinding)
        XCTAssertTrue(reloaded.isShortcutRegistered)

        let restored = GlobalShortcutManager(defaults: defaults, registrationOverride: { _ in true })
        XCTAssertEqual(restored.binding, .defaultBinding)
    }

    func testFailedShortcutRegistrationPreservesActiveBindingAndPreference() throws {
        let suiteName = "NativeRadioTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let savedBinding = ShortcutBinding(keyCode: 13, carbonModifiers: UInt32(optionKey))
        let writer = GlobalShortcutManager(defaults: defaults, registrationOverride: { _ in true })
        writer.register(binding: savedBinding)

        let manager = GlobalShortcutManager(defaults: defaults, registrationOverride: { _ in false })

        XCTAssertFalse(manager.isShortcutRegistered)
        manager.restoreDefault()

        XCTAssertFalse(manager.isShortcutRegistered)
        XCTAssertEqual(manager.binding, savedBinding)
        let persistedData = try XCTUnwrap(defaults.data(forKey: ShortcutBinding.userDefaultsKey))
        let persistedBinding = try XCTUnwrap(try? JSONDecoder().decode(ShortcutBinding.self, from: persistedData))
        XCTAssertEqual(persistedBinding, savedBinding)
    }
}
