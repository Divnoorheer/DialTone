import XCTest
@testable import NativeRadio

@MainActor
final class PlaylistTests: XCTestCase {
    private func isolatedDefaults() -> UserDefaults {
        let name = "NativeRadioPlaylistTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DialtonePlaylistTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private var tracks: [MusicTrack] { MockMusicData.tracks }

    // MARK: Store

    func testCreateRenameDeleteAndValidation() throws {
        let store = PlaylistStore(defaults: nil)
        let created = try store.create(name: "  Road Trip  ")
        XCTAssertEqual(created.name, "Road Trip")
        XCTAssertTrue(created.id.hasPrefix("user-"))

        XCTAssertThrowsError(try store.create(name: "   ")) { XCTAssertEqual($0 as? PlaylistError, .emptyName) }
        XCTAssertThrowsError(try store.create(name: String(repeating: "x", count: 61))) { XCTAssertEqual($0 as? PlaylistError, .nameTooLong) }
        XCTAssertNoThrow(try store.create(name: String(repeating: "x", count: 60)))
        XCTAssertThrowsError(try store.create(name: "road TRIP")) { XCTAssertEqual($0 as? PlaylistError, .duplicateName) }

        try store.rename(id: created.id, to: "Road Trip") // keeping its own name is fine
        try store.rename(id: created.id, to: "Night Drive")
        XCTAssertEqual(store.playlist(withID: created.id)?.name, "Night Drive")
        XCTAssertThrowsError(try store.rename(id: "missing", to: "Anything")) { XCTAssertEqual($0 as? PlaylistError, .notFound) }

        let other = try store.create(name: "Other")
        XCTAssertThrowsError(try store.rename(id: other.id, to: "night drive")) { XCTAssertEqual($0 as? PlaylistError, .duplicateName) }

        store.delete(id: created.id)
        XCTAssertNil(store.playlist(withID: created.id))
        XCTAssertNoThrow(try store.create(name: "Night Drive"), "a deleted playlist's name is free again")
    }

    func testNewlinesInNamesAreFlattened() throws {
        let store = PlaylistStore(defaults: nil)
        XCTAssertEqual(try store.create(name: "Line one\nLine two").name, "Line one Line two")
    }

    func testAddingRemovingAndMovingTracks() throws {
        let store = PlaylistStore(defaults: nil)
        let playlist = try store.create(name: "Mix", trackIDs: ["a", "b", "a"])
        XCTAssertEqual(playlist.trackIDs, ["a", "b"], "duplicates are dropped on creation")

        XCTAssertEqual(try store.add(trackIDs: ["b", "c", "c", "d"], to: playlist.id), 2)
        XCTAssertEqual(store.playlist(withID: playlist.id)?.trackIDs, ["a", "b", "c", "d"])
        XCTAssertEqual(try store.add(trackIDs: ["a"], to: playlist.id), 0)
        XCTAssertThrowsError(try store.add(trackIDs: ["a"], to: "missing")) { XCTAssertEqual($0 as? PlaylistError, .notFound) }

        store.move(trackID: "d", in: playlist.id, by: -2)
        XCTAssertEqual(store.playlist(withID: playlist.id)?.trackIDs, ["a", "d", "b", "c"])
        store.move(trackID: "a", in: playlist.id, by: -1)
        XCTAssertEqual(store.playlist(withID: playlist.id)?.trackIDs, ["a", "d", "b", "c"], "cannot move past the start")
        store.move(trackID: "c", in: playlist.id, by: 5)
        XCTAssertEqual(store.playlist(withID: playlist.id)?.trackIDs, ["a", "d", "b", "c"], "cannot move past the end")

        store.remove(trackID: "d", from: playlist.id)
        XCTAssertEqual(store.playlist(withID: playlist.id)?.trackIDs, ["a", "b", "c"])
    }

    func testPlaylistsPersistAcrossInstances() throws {
        let defaults = isolatedDefaults()
        let store = PlaylistStore(defaults: defaults)
        let playlist = try store.create(name: "Keep Me", trackIDs: ["x", "y"])
        try store.rename(id: playlist.id, to: "Kept")

        let restored = PlaylistStore(defaults: defaults)
        XCTAssertEqual(restored.playlists.map(\.name), ["Kept"])
        XCTAssertEqual(restored.playlists.first?.trackIDs, ["x", "y"])
        XCTAssertEqual(restored.playlists.first?.id, playlist.id)
    }

    func testM3UImportMatchesRelativeAndFileURLPathsAndExportRoundTrips() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let firstURL = folder.appendingPathComponent("01 First.mp3")
        let secondURL = folder.appendingPathComponent("02 Second.mp3")
        let tracks = [
            MusicTrack(id: "first", title: "First", artistID: "artist", artistName: "Artist",
                       albumID: "album", albumTitle: "Album", genre: "Pop", duration: 91,
                       accentHex: "#fff", artworkSeed: 1, playbackURL: firstURL),
            MusicTrack(id: "second", title: "Second", artistID: "artist", artistName: "Artist",
                       albumID: "album", albumTitle: "Album", genre: "Pop", duration: 123,
                       accentHex: "#fff", artworkSeed: 2, playbackURL: secondURL)
        ]
        let source = folder.appendingPathComponent("Road Trip.m3u8")
        let contents = """
        \u{feff}#EXTM3U
        #EXTINF:91,Artist - First
        01 First.mp3
        \(secondURL.absoluteString)
        missing.mp3
        https://example.invalid/stream
        """
        try contents.write(to: source, atomically: true, encoding: .utf8)

        let store = PlaylistStore(defaults: nil)
        let catalog = MusicCatalog(tracks: tracks, albums: [], artists: [], playlists: [])
        let controller = MusicOverlayController(catalog: catalog, playlistStore: store)
        let imported = try controller.importPlaylist(from: source)

        XCTAssertEqual(imported.playlist.name, "Road Trip")
        XCTAssertEqual(imported.playlist.trackIDs, ["first", "second"])
        XCTAssertEqual(imported.skippedEntryCount, 2)

        let exported = folder.appendingPathComponent("Road Trip Export.m3u8")
        let playlist = try XCTUnwrap(controller.userPlaylists.first)
        try controller.exportPlaylist(playlist, to: exported)
        let exportedContents = try String(contentsOf: exported, encoding: .utf8)
        XCTAssertTrue(exportedContents.hasPrefix("#EXTM3U\n"))
        XCTAssertTrue(exportedContents.contains("#EXTINF:91,Artist - First\n\(firstURL.path)"))
        XCTAssertTrue(exportedContents.contains("#EXTINF:123,Artist - Second\n\(secondURL.path)"))
        XCTAssertEqual(try PlaylistStore.M3UPlaylistFile.read(from: exported, tracks: tracks).trackIDs, ["first", "second"])
    }

    func testM3UImportRejectsAPlaylistWithNoLibraryMatches() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let playlistURL = folder.appendingPathComponent("Missing.m3u")
        let contents = "#EXTM3U\nmissing.mp3\n"

        XCTAssertThrowsError(
            try PlaylistStore.M3UPlaylistFile.parse(contents, playlistURL: playlistURL, tracks: tracks)
        ) {
            XCTAssertEqual($0 as? PlaylistStore.M3UPlaylistFileError, .noLibraryMatches)
        }
    }

    // MARK: Controller

    private func controller(store: PlaylistStore = PlaylistStore(defaults: nil)) -> MusicOverlayController {
        MusicOverlayController(playlistStore: store)
    }

    func testUserPlaylistsAppearFirstInThePlaylistsCategoryAndAreEditable() throws {
        let store = PlaylistStore(defaults: nil)
        let created = try store.create(name: "Mine", trackIDs: [tracks[0].id, "not-in-this-catalog", tracks[1].id])
        let controller = controller(store: store)

        controller.selectCategory(.playlists)
        let first = try XCTUnwrap(controller.currentBrowseResults.first)
        guard case .playlist(let playlist) = first else { return XCTFail("expected a playlist") }
        XCTAssertEqual(playlist.id, created.id)
        XCTAssertTrue(playlist.isUserCreated)
        XCTAssertEqual(playlist.trackIDs, [tracks[0].id, tracks[1].id], "tracks missing from the loaded catalog are hidden, not deleted")
        XCTAssertEqual(store.playlist(withID: created.id)?.trackIDs.count, 3)
        XCTAssertEqual(controller.currentBrowseResults.count, MockMusicData.playlists.count + 1)
        XCTAssertFalse(MockMusicData.playlists.contains { $0.isUserCreated })
    }

    func testAddToPlaylistReportsWhatHappened() throws {
        let store = PlaylistStore(defaults: nil)
        _ = try store.create(name: "Mine")
        let controller = controller(store: store)
        let playlist = try XCTUnwrap(controller.userPlaylists.first)

        controller.addToPlaylist(playlist, tracks: [tracks[0], tracks[1]])
        XCTAssertEqual(controller.queueMessage, "ADDED 2 SONGS TO MINE")
        XCTAssertEqual(controller.userPlaylists.first?.trackIDs, [tracks[0].id, tracks[1].id])

        controller.addToPlaylist(playlist, tracks: [tracks[0]])
        XCTAssertEqual(controller.queueMessage, "ALREADY IN MINE")
        controller.addToPlaylist(playlist, tracks: [tracks[0], tracks[1]])
        XCTAssertEqual(controller.queueMessage, "ALL 2 SONGS ALREADY IN MINE")

        let notUserOwned = MockMusicData.playlists[0]
        let before = store.playlists
        controller.addToPlaylist(notUserOwned, tracks: [tracks[2]])
        XCTAssertEqual(store.playlists, before, "built-in playlists cannot be edited")
    }

    func testCreateFlowWithPendingTracksAndValidationErrors() throws {
        let store = PlaylistStore(defaults: nil)
        let controller = controller(store: store)

        controller.beginCreatePlaylist(adding: [tracks[0], tracks[1]])
        XCTAssertEqual(controller.playlistEditor?.mode, .create)
        XCTAssertEqual(controller.playlistEditor?.pendingTrackIDs.count, 2)

        controller.submitPlaylistEditor()
        XCTAssertEqual(controller.playlistEditorError, PlaylistError.emptyName.errorDescription)
        XCTAssertNotNil(controller.playlistEditor, "the editor stays open so the name can be fixed")
        XCTAssertTrue(store.playlists.isEmpty)

        controller.updatePlaylistDraft("Road Trip")
        XCTAssertNil(controller.playlistEditorError, "typing clears the error")
        controller.submitPlaylistEditor()
        XCTAssertNil(controller.playlistEditor)
        XCTAssertEqual(store.playlists.first?.name, "Road Trip")
        XCTAssertEqual(store.playlists.first?.trackIDs, [tracks[0].id, tracks[1].id])
        XCTAssertEqual(controller.queueMessage, "CREATED ROAD TRIP WITH 2 SONGS")

        controller.beginCreatePlaylist()
        controller.updatePlaylistDraft("road trip")
        controller.submitPlaylistEditor()
        XCTAssertEqual(controller.playlistEditorError, PlaylistError.duplicateName.errorDescription)
        controller.cancelPlaylistEditor()
        XCTAssertNil(controller.playlistEditor)
        XCTAssertEqual(controller.playlistDraftName, "")
        XCTAssertEqual(store.playlists.count, 1)
    }

    func testOpeningTheEditorClosesLyricsAndEqualizerPanels() {
        let controller = controller()
        controller.toggleEqualizer()
        controller.beginCreatePlaylist()
        XCTAssertFalse(controller.isEqualizerPresented)
        controller.cancelPlaylistEditor()
    }

    func testRenameFlow() throws {
        let store = PlaylistStore(defaults: nil)
        _ = try store.create(name: "Old")
        let controller = controller(store: store)
        let playlist = try XCTUnwrap(controller.userPlaylists.first)

        controller.beginRename(MockMusicData.playlists[0])
        XCTAssertNil(controller.playlistEditor, "built-in playlists cannot be renamed")

        controller.beginRename(playlist)
        XCTAssertEqual(controller.playlistDraftName, "Old")
        controller.updatePlaylistDraft("New")
        controller.submitPlaylistEditor()
        XCTAssertEqual(store.playlists.first?.name, "New")
        XCTAssertNil(controller.playlistEditor)
    }

    func testDetailReflectsEditsRemovalAndReordering() throws {
        let store = PlaylistStore(defaults: nil)
        let created = try store.create(name: "Mine", trackIDs: [tracks[0].id, tracks[1].id, tracks[2].id])
        let controller = controller(store: store)
        controller.openPlaylist(try XCTUnwrap(controller.userPlaylists.first { $0.id == created.id }))

        XCTAssertEqual(controller.selectedPlaylistTracks.map(\.id), [tracks[0].id, tracks[1].id, tracks[2].id])

        controller.moveInCurrentPlaylist(tracks[2], by: -2)
        XCTAssertEqual(controller.selectedPlaylistTracks.map(\.id), [tracks[2].id, tracks[0].id, tracks[1].id])

        controller.removeFromCurrentPlaylist(tracks[0])
        XCTAssertEqual(controller.selectedPlaylistTracks.map(\.id), [tracks[2].id, tracks[1].id])
        XCTAssertEqual(controller.currentBrowseResults.count, 2, "keyboard navigation follows the live list")

        controller.addToPlaylist(try XCTUnwrap(controller.currentPlaylist), tracks: [tracks[5]])
        XCTAssertEqual(controller.selectedPlaylistTracks.count, 3)
    }

    func testBuiltInPlaylistsCannotBeEditedFromTheDetailView() throws {
        let store = PlaylistStore(defaults: nil)
        _ = try store.create(name: "Mine", trackIDs: [tracks[0].id])
        let controller = controller(store: store)
        controller.openPlaylist(MockMusicData.playlists[0])
        let original = controller.selectedPlaylistTracks.map(\.id)

        controller.removeFromCurrentPlaylist(tracks[0])
        controller.moveInCurrentPlaylist(tracks[0], by: 1)
        controller.requestDeleteCurrentPlaylist()

        XCTAssertEqual(controller.selectedPlaylistTracks.map(\.id), original)
        XCTAssertFalse(controller.isConfirmingPlaylistDelete)
        XCTAssertEqual(store.playlists.first?.trackIDs, [tracks[0].id])
    }

    func testDeleteNeedsConfirmationAndReturnsToPlaylists() throws {
        let store = PlaylistStore(defaults: nil)
        let created = try store.create(name: "Doomed", trackIDs: [tracks[0].id])
        let controller = controller(store: store)
        controller.openPlaylist(try XCTUnwrap(controller.userPlaylists.first))

        controller.confirmDeleteCurrentPlaylist()
        XCTAssertNotNil(store.playlist(withID: created.id), "a single tap without confirmation deletes nothing")

        controller.requestDeleteCurrentPlaylist()
        XCTAssertTrue(controller.isConfirmingPlaylistDelete)
        controller.cancelDeletePlaylist()
        XCTAssertFalse(controller.isConfirmingPlaylistDelete)
        XCTAssertNotNil(store.playlist(withID: created.id))

        controller.requestDeleteCurrentPlaylist()
        controller.goHome()
        XCTAssertFalse(controller.isConfirmingPlaylistDelete, "leaving the playlist cancels a pending delete")

        controller.openPlaylist(try XCTUnwrap(controller.userPlaylists.first))
        controller.requestDeleteCurrentPlaylist()
        controller.confirmDeleteCurrentPlaylist()
        XCTAssertNil(store.playlist(withID: created.id))
        XCTAssertEqual(controller.navigationState.destination, .playlists)
        XCTAssertEqual(controller.queueMessage, "DELETED DOOMED")
    }

    func testSearchFindsUserPlaylistsAndTracksResolveForEveryResultKind() throws {
        let store = PlaylistStore(defaults: nil)
        _ = try store.create(name: "Zebra Zone", trackIDs: [tracks[0].id])
        let controller = controller(store: store)

        controller.openSearch()
        controller.updateSearchQuery("zebra")
        guard case .playlist(let found)? = controller.searchResults.first else { return XCTFail("expected the user playlist first") }
        XCTAssertEqual(found.name, "Zebra Zone")
        XCTAssertTrue(found.isUserCreated)

        XCTAssertEqual(controller.tracks(for: .track(tracks[0])).map(\.id), [tracks[0].id])
        let album = MockMusicData.albums[0]
        XCTAssertEqual(controller.tracks(for: .album(album)).map(\.id), album.trackIDs)
        XCTAssertEqual(controller.tracks(for: .playlist(found)).map(\.id), [tracks[0].id])
        XCTAssertFalse(controller.tracks(for: .artist(MockMusicData.artists[0])).isEmpty)
    }

    func testPlayPlaylistStartsTheFirstTrackAndQueuesTheRest() throws {
        let store = PlaylistStore(defaults: nil)
        _ = try store.create(name: "Queue Me", trackIDs: [tracks[3].id, tracks[4].id, tracks[5].id])
        let controller = controller(store: store)

        controller.playPlaylist(try XCTUnwrap(controller.userPlaylists.first))

        XCTAssertEqual(controller.playerState.currentTrack?.id, tracks[3].id)
        XCTAssertTrue(controller.playerState.isPlaying)
        let queued = controller.playerState.queue.map(\.id)
        XCTAssertTrue(queued.contains(tracks[4].id) && queued.contains(tracks[5].id))

        let empty = MusicPlaylist(id: "e", name: "E", description: "", trackIDs: [], accentHex: "#fff", artworkSeed: 1)
        let before = controller.playerState.queue
        controller.playPlaylist(empty)
        XCTAssertEqual(controller.playerState.queue, before)
    }

    func testPlaylistsRemainSavedWhenNoMusicFolderIsLoaded() async throws {
        let defaults = isolatedDefaults()
        let store = PlaylistStore(defaults: defaults)
        _ = try store.create(name: "Saved Picks", trackIDs: [tracks[0].id])
        let settings = MusicSourceSettings(defaults: isolatedDefaults())
        let controller = MusicOverlayController(sourceSettings: settings, playlistStore: store, audio: FakeAudioPlayback())

        await controller.waitForReload()
        XCTAssertEqual(controller.userPlaylists.first?.trackIDs, [])
        XCTAssertEqual(store.playlists.first?.trackIDs, [tracks[0].id])
    }

    // MARK: Artists and genres

    func testArtistsCategoryListsEveryArtistAlphabetically() throws {
        let controller = MusicOverlayController()
        controller.selectCategory(.artists)
        let names = controller.currentBrowseResults.map(\.title)
        XCTAssertEqual(names.count, MockMusicData.artists.count)
        XCTAssertEqual(names, names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })

        controller.select(index: 0)
        controller.confirmSelection()
        XCTAssertEqual(controller.navigationState.destination, .playlistDetail)
        XCTAssertFalse(controller.selectedPlaylistTracks.isEmpty)
        XCTAssertEqual(Set(controller.selectedPlaylistTracks.map(\.artistID)).count, 1, "an artist's page only lists that artist's songs")
    }

    func testGenresAreBuiltFromTheSongsTagsBiggestFirst() throws {
        let catalog = MusicCatalog(
            tracks: [("a", "Rock"), ("b", "rock"), ("c", "Rock "), ("d", "Jazz"), ("e", "Film Soundtracks"), ("f", "Jazz")].map { id, genre in
                MusicTrack(id: id, title: id, artistID: "x", artistName: "X", albumID: "al", albumTitle: "Al", genre: genre,
                           duration: 100, accentHex: "#fff", artworkSeed: 1)
            },
            albums: [], artists: [], playlists: []
        )
        let genres = catalog.genres
        XCTAssertEqual(genres.map(\.name), ["Rock", "Jazz", "Film Soundtracks"], "spellings that differ in case are one genre, biggest first")
        XCTAssertEqual(genres.first?.trackIDs, ["a", "b", "c"])
        XCTAssertEqual(Set(genres.map(\.id)).count, 3)
        XCTAssertEqual(catalog.genres, catalog.genres, "stable between calls")

        let blank = MusicCatalog(tracks: [MusicTrack(id: "z", title: "z", artistID: "x", artistName: "X", albumID: "a", albumTitle: "A", genre: "  ", duration: 1, accentHex: "#fff", artworkSeed: 1)], albums: [], artists: [], playlists: [])
        XCTAssertTrue(blank.genres.isEmpty, "songs without a genre are not listed under an empty genre")
    }

    func testGenresCategoryOpensASongListForTheGenre() throws {
        let controller = MusicOverlayController()
        controller.selectCategory(.genres)
        XCTAssertEqual(controller.currentBrowseResults.count, MusicCatalog.mock.genres.count)
        let first = try XCTUnwrap(controller.selectedBrowseResult)
        XCTAssertTrue(first.subtitle.hasSuffix("song") || first.subtitle.hasSuffix("songs"))

        controller.confirmSelection()

        XCTAssertEqual(controller.navigationState.destination, .playlistDetail)
        let genreName = first.title
        XCTAssertFalse(controller.selectedPlaylistTracks.isEmpty)
        XCTAssertTrue(controller.selectedPlaylistTracks.allSatisfy { TextMatching.normalize($0.genre) == TextMatching.normalize(genreName) })
        XCTAssertTrue(controller.currentPlaylist?.id.hasPrefix("genre:") == true)

        controller.closeDetail()
        XCTAssertEqual(controller.navigationState.destination, .genres, "back returns to the Genres carousel")
    }

    func testGenreAndArtistPagesAreNotEditable() throws {
        let store = PlaylistStore(defaults: nil)
        _ = try store.create(name: "Mine")
        let controller = MusicOverlayController(playlistStore: store)
        controller.selectCategory(.genres)
        controller.confirmSelection()
        let before = controller.selectedPlaylistTracks.map(\.id)

        controller.requestDeleteCurrentPlaylist()
        controller.beginRename(try XCTUnwrap(controller.currentPlaylist))
        controller.removeFromCurrentPlaylist(try XCTUnwrap(controller.selectedPlaylistTracks.first))

        XCTAssertEqual(controller.selectedPlaylistTracks.map(\.id), before)
        XCTAssertNil(controller.playlistEditor)
        XCTAssertFalse(controller.isConfirmingPlaylistDelete)
    }

    func testFeaturedArtistsAreListedUnderTheLeadArtist() {
        XCTAssertEqual(AlbumGrouping.leadArtist(of: "Daft Punk feat. Pharrell Williams & Nile Rodgers"), "Daft Punk")
        XCTAssertEqual(AlbumGrouping.leadArtist(of: "Yung Lean (feat. Future)"), "Yung Lean", "a featuring credit in brackets is dropped too")
        XCTAssertEqual(AlbumGrouping.leadArtist(of: "Simon & Garfunkel"), "Simon & Garfunkel", "a duo is one act")
        XCTAssertEqual(AlbumGrouping.leadArtist(of: "A FT. B"), "A")
        XCTAssertEqual(AlbumGrouping.leadArtist(of: "Solo"), "Solo")

        let raw = [
            LocalFolderMusicProvider.RawTrack(url: URL(fileURLWithPath: "/m/1.flac"), title: "One", artist: "Daft Punk", album: "A", albumArtist: nil, isCompilation: false, hasAlbumTag: true, genre: "Pop", duration: 10),
            LocalFolderMusicProvider.RawTrack(url: URL(fileURLWithPath: "/m/2.flac"), title: "Two", artist: "Daft Punk feat. Pharrell Williams", album: "A", albumArtist: nil, isCompilation: false, hasAlbumTag: true, genre: "Pop", duration: 10)
        ]
        let catalog = LocalFolderMusicProvider.makeCatalog(from: raw, root: URL(fileURLWithPath: "/m", isDirectory: true))
        XCTAssertEqual(catalog.artists.map(\.name), ["Daft Punk"], "one artist, not a second one for the featuring credit")
        XCTAssertEqual(Set(catalog.tracks.map(\.artistID)).count, 1)
        XCTAssertEqual(catalog.tracks.last?.artistName, "Daft Punk feat. Pharrell Williams", "the song still shows its full credit")
    }

    // MARK: The add-to-playlist menu

    private func controllerWithPlaylists(_ names: [String]) throws -> (MusicOverlayController, PlaylistStore) {
        let store = PlaylistStore(defaults: nil)
        for name in names { _ = try store.create(name: name) }
        return (MusicOverlayController(playlistStore: store), store)
    }

    func testPickerListsNewPlaylistFirstThenYourPlaylists() throws {
        let (controller, _) = try controllerWithPlaylists(["Road Trip", "Gym"])
        XCTAssertNil(controller.playlistPicker)

        controller.beginAddToPlaylist([tracks[0], tracks[1]])

        XCTAssertEqual(controller.playlistPicker?.trackIDs, [tracks[0].id, tracks[1].id])
        XCTAssertEqual(controller.playlistPicker?.summary, "2 songs")
        XCTAssertEqual(controller.pickerRowCount, 3, "new playlist + 2 playlists")
        XCTAssertEqual(controller.pickerIndex, 0)

        controller.cancelPlaylistPicker()
        controller.beginAddToPlaylist([tracks[2]])
        XCTAssertEqual(controller.playlistPicker?.summary, tracks[2].title, "one song is named")
    }

    func testPickerSelectionWrapsAndIsBoundsChecked() throws {
        let (controller, _) = try controllerWithPlaylists(["A", "B"])
        controller.beginAddToPlaylist([tracks[0]])
        controller.movePicker(by: -1)
        XCTAssertEqual(controller.pickerIndex, 2, "up from the first row wraps to the last")
        controller.movePicker(by: 1)
        XCTAssertEqual(controller.pickerIndex, 0)
        controller.setPickerIndex(99)
        XCTAssertEqual(controller.pickerIndex, 0, "a row that does not exist is ignored")
        controller.setPickerIndex(2)
        XCTAssertEqual(controller.pickerIndex, 2)
    }

    func testPickerAddsToTheChosenPlaylist() throws {
        let (controller, store) = try controllerWithPlaylists(["A", "B"])
        controller.beginAddToPlaylist([tracks[0], tracks[1]])
        controller.movePicker(by: 2) // row 2 is the second playlist, "B"

        controller.confirmPicker()

        XCTAssertNil(controller.playlistPicker, "the menu closes")
        XCTAssertEqual(store.playlists.first { $0.name == "B" }?.trackIDs, [tracks[0].id, tracks[1].id])
        XCTAssertEqual(store.playlists.first { $0.name == "A" }?.trackIDs, [])
        XCTAssertEqual(controller.queueMessage, "ADDED 2 SONGS TO B")
    }

    func testPickerNewPlaylistRowOpensTheNameEditorWithTheSongs() throws {
        let (controller, store) = try controllerWithPlaylists(["A"])
        controller.beginAddToPlaylist([tracks[3]])

        controller.confirmPicker(at: 0)

        XCTAssertNil(controller.playlistPicker)
        XCTAssertEqual(controller.playlistEditor?.mode, .create)
        XCTAssertEqual(controller.playlistEditor?.pendingTrackIDs, [tracks[3].id])
        controller.updatePlaylistDraft("Fresh")
        controller.submitPlaylistEditor()
        XCTAssertEqual(store.playlists.last?.name, "Fresh")
        XCTAssertEqual(store.playlists.last?.trackIDs, [tracks[3].id])
    }

    func testPickerWithNoPlaylistsStillOffersNewPlaylist() throws {
        let (controller, _) = try controllerWithPlaylists([])
        controller.beginAddToPlaylist([tracks[0]])
        XCTAssertEqual(controller.pickerRowCount, 1)
        controller.movePicker(by: 1)
        XCTAssertEqual(controller.pickerIndex, 0, "one row: moving stays on it")
        controller.confirmPicker()
        XCTAssertEqual(controller.playlistEditor?.pendingTrackIDs, [tracks[0].id])
    }

    func testPickerIgnoresEmptySelectionsAndStaleRows() throws {
        let (controller, store) = try controllerWithPlaylists(["A"])
        controller.beginAddToPlaylist([])
        XCTAssertNil(controller.playlistPicker, "nothing to add, so no menu")

        controller.beginAddToPlaylist([tracks[0]])
        controller.confirmPicker(at: 7) // a row that is not there
        XCTAssertNil(controller.playlistPicker)
        XCTAssertEqual(store.playlists.first?.trackIDs, [])
        XCTAssertNil(controller.playlistEditor)
    }

    func testAddToPlaylistButtonTogglesOffWhenPressedAgain() throws {
        let (controller, _) = try controllerWithPlaylists(["A"])
        controller.beginAddToPlaylist([tracks[0]])
        XCTAssertNotNil(controller.playlistPicker)

        controller.beginAddToPlaylist([tracks[0]]) // same button again
        XCTAssertNil(controller.playlistPicker, "pressing the same add-to-playlist button closes the menu")

        controller.beginAddToPlaylist([tracks[0]])
        controller.beginAddToPlaylist([tracks[1]]) // a different song reopens, does not just close
        XCTAssertEqual(controller.playlistPicker?.trackIDs, [tracks[1].id])
    }

    func testPickerClosesWhenNavigatingElsewhere() throws {
        let (controller, _) = try controllerWithPlaylists(["A"])

        controller.beginAddToPlaylist([tracks[0]])
        controller.selectCategory(.albums)           // switching away
        XCTAssertNil(controller.playlistPicker, "the menu closes when you open something else")

        controller.beginAddToPlaylist([tracks[0]])
        controller.openSearch()
        XCTAssertNil(controller.playlistPicker)

        controller.closeSearch()
        controller.beginAddToPlaylist([tracks[0]])
        controller.selectCategory(.albums)
        controller.confirmSelection()                // open an album
        XCTAssertNil(controller.playlistPicker, "opening an album closes it too")
    }

    func testPickerCancelLeavesEverythingAlone() throws {
        let (controller, store) = try controllerWithPlaylists(["A"])
        controller.beginAddToPlaylist([tracks[0]])
        controller.movePicker(by: 1)
        controller.cancelPlaylistPicker()
        XCTAssertNil(controller.playlistPicker)
        XCTAssertEqual(controller.pickerIndex, 0)
        XCTAssertEqual(store.playlists.first?.trackIDs, [])
    }

    func testAlbumsAndGenresCanBeSentToThePickerAsWholeLists() throws {
        let (controller, store) = try controllerWithPlaylists(["Mine"])
        let album = MockMusicData.albums[0]
        controller.beginAddToPlaylist(controller.tracks(for: .album(album)))
        XCTAssertEqual(controller.playlistPicker?.trackIDs.count, album.trackIDs.count)
        controller.confirmPicker(at: 1)
        XCTAssertEqual(store.playlists.first?.trackIDs, album.trackIDs)
    }

    func testOpeningTheEditorOrPickerClosesTheOtherPanels() throws {
        let (controller, _) = try controllerWithPlaylists(["A"])
        controller.beginAddToPlaylist([tracks[0]])
        controller.beginCreatePlaylist()
        XCTAssertNil(controller.playlistPicker, "only one dialog at a time")
        XCTAssertNotNil(controller.playlistEditor)
    }

    // MARK: Custom playlist covers

    func testStoreKeepsAndClearsACoverPath() throws {
        let store = PlaylistStore(defaults: nil)
        let playlist = try store.create(name: "Mine")
        XCTAssertNil(store.playlist(withID: playlist.id)?.coverImagePath)

        store.setCoverImagePath("/tmp/cover.jpg", for: playlist.id)
        XCTAssertEqual(store.playlist(withID: playlist.id)?.coverImagePath, "/tmp/cover.jpg")

        store.setCoverImagePath(nil, for: playlist.id)
        XCTAssertNil(store.playlist(withID: playlist.id)?.coverImagePath)

        store.setCoverImagePath("/x.png", for: "missing") // no crash, no effect
    }

    func testCoverPathPersistsAcrossInstances() throws {
        let defaults = isolatedDefaults()
        let store = PlaylistStore(defaults: defaults)
        let playlist = try store.create(name: "Keep")
        store.setCoverImagePath("/tmp/art.png", for: playlist.id)
        XCTAssertEqual(PlaylistStore(defaults: defaults).playlist(withID: playlist.id)?.coverImagePath, "/tmp/art.png")
    }

    func testControllerSetsTheCoverOnlyForUserPlaylists() throws {
        let store = PlaylistStore(defaults: nil)
        let created = try store.create(name: "Mine")
        let controller = MusicOverlayController(playlistStore: store, audio: FakeAudioPlayback())
        controller.openPlaylist(try XCTUnwrap(controller.userPlaylists.first))

        controller.setPlaylistCover("/tmp/pic.heic")
        XCTAssertEqual(store.playlist(withID: created.id)?.coverImagePath, "/tmp/pic.heic")
        XCTAssertEqual(controller.currentPlaylist?.coverImagePath, "/tmp/pic.heic", "the browse model carries it so the view can show it")

        controller.setPlaylistCover(nil)
        XCTAssertNil(store.playlist(withID: created.id)?.coverImagePath)

        // A built-in playlist cannot get a cover.
        controller.openPlaylist(MockMusicData.playlists[0])
        controller.setPlaylistCover("/tmp/x.jpg")
        XCTAssertNil(controller.currentPlaylist?.coverImagePath)
    }

    func testGenreColoursAreDarkEnoughForWhiteText() {
        // White text sits on the genre tile, so each colour must be dark (low luminance).
        for genre in MusicCatalog.mock.genres {
            let hex = genre.accentHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            var value: UInt64 = 0
            Scanner(string: hex).scanHexInt64(&value)
            let r = Double((value >> 16) & 0xFF) / 255, g = Double((value >> 8) & 0xFF) / 255, b = Double(value & 0xFF) / 255
            let luminance = 0.299 * r + 0.587 * g + 0.114 * b
            XCTAssertLessThan(luminance, 0.45, "genre colour \(genre.accentHex) is too light for white text")
        }
    }

    func testGenrePlaylistHasNoCoverAndIsMarkedByItsID() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectCategory(.genres)
        let genre = try! XCTUnwrap(controller.selectedBrowseResult)
        if case .playlist(let playlist) = genre {
            XCTAssertTrue(playlist.id.hasPrefix("genre:"), "the view uses this prefix to draw a solid colour")
            XCTAssertNil(playlist.coverImagePath)
            XCTAssertFalse(playlist.accentHex.isEmpty, "a genre still has a colour")
        } else {
            XCTFail("a genre browses as a playlist")
        }
    }
}
