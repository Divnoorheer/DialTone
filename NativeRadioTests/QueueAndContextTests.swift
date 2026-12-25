import XCTest
@testable import NativeRadio

@MainActor
final class QueueAndContextTests: XCTestCase {
    private func tracks(_ n: Int) -> [MusicTrack] {
        (0..<n).map { i in
            MusicTrack(id: "t\(i)", title: "T\(i)", artistID: "a", artistName: "A", albumID: "al", albumTitle: "Album",
                       genre: "g", duration: 100, accentHex: "#fff", artworkSeed: i)
        }
    }

    /// A controller showing an album's song list.
    private func controllerInAlbum(_ songs: Int) -> (MusicOverlayController, [MusicTrack]) {
        let list = tracks(songs)
        let album = MusicAlbum(id: "al", title: "Album", artistID: "a", artistName: "A", trackIDs: list.map(\.id),
                               releaseYear: 0, accentHex: "#fff", artworkSeed: 1)
        let catalog = MusicCatalog(tracks: list, albums: [album], artists: [], playlists: [])
        let controller = MusicOverlayController(catalog: catalog, lyricsProvider: EmptyLyricsProvider(), audio: FakeAudioPlayback())
        controller.selectCategory(.albums)
        controller.confirmSelection() // open the album
        return (controller, list)
    }

    // MARK: Playing a track in the context of its list

    func testPlayingATrackInAnAlbumQueuesTheRestAfterIt() {
        let (controller, list) = controllerInAlbum(5)
        XCTAssertEqual(controller.navigationState.destination, .playlistDetail)

        controller.playFromCurrentList(startingAt: list[2])

        XCTAssertEqual(controller.playerState.currentTrack?.id, list[2].id, "starts on the picked song")
        XCTAssertTrue(controller.playerState.isPlaying)
        // 2,3,4 then wraps to 0,1
        XCTAssertEqual(controller.playerState.queue.map(\.id), ["t2", "t3", "t4", "t0", "t1"])
    }

    func testConfirmingAHighlightedTrackPlaysItInContext() {
        let (controller, list) = controllerInAlbum(4)
        // Arrow down past PLAY ALL onto track 1, the way the keyboard reaches it.
        controller.selectNext() // PLAY ALL -> track 0
        controller.selectNext() // track 0 -> track 1
        XCTAssertFalse(controller.detailPlayAllFocused)

        controller.confirmSelection()

        XCTAssertEqual(controller.playerState.currentTrack?.id, list[1].id)
        XCTAssertEqual(controller.playerState.queue.map(\.id), ["t1", "t2", "t3", "t0"])
    }

    func testPlayAllStartsFromTheTopWithTheWholeAlbumQueued() throws {
        let (controller, list) = controllerInAlbum(4)
        controller.playPlaylist(try XCTUnwrap(controller.currentPlaylist))
        XCTAssertEqual(controller.playerState.currentTrack?.id, list[0].id)
        XCTAssertEqual(controller.playerState.queue.map(\.id), list.map(\.id))
        XCTAssertTrue(controller.playerState.isPlaying)
    }

    func testPlayingFromTheSongsCarouselDoesNotQueueTheWholeCatalog() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectCategory(.songs)
        let pick = MockMusicData.tracks[4]
        let before = controller.playerState.queue.count
        controller.select(result: .track(pick))
        XCTAssertEqual(controller.playerState.currentTrack?.id, pick.id)
        // Outside a song list, selecting a track just plays it (appending to the small queue), rather than
        // replacing the queue with every song in the catalog the way a song list does.
        XCTAssertLessThanOrEqual(controller.playerState.queue.count, before + 1)
        XCTAssertLessThan(controller.playerState.queue.count, MockMusicData.tracks.count)
    }

    // MARK: Add to / remove from queue

    func testAddAndRemoveFromQueue() {
        let (controller, list) = controllerInAlbum(4)
        controller.playFromCurrentList(startingAt: list[0]) // queue = all four, playing t0

        XCTAssertTrue(controller.isInQueue(list[2]))
        controller.removeFromQueue(list[2])
        XCTAssertFalse(controller.isInQueue(list[2]))
        XCTAssertEqual(controller.playerState.queue.map(\.id), ["t0", "t1", "t3"])

        controller.addToQueue(list[2])
        XCTAssertTrue(controller.isInQueue(list[2]))
        XCTAssertEqual(controller.playerState.queue.last?.id, "t2", "re-added at the end")
    }

    func testThePlayingTrackCannotBeRemovedFromTheQueue() {
        let (controller, list) = controllerInAlbum(3)
        controller.playFromCurrentList(startingAt: list[1])
        let playing = try! XCTUnwrap(controller.playerState.currentTrack)

        controller.removeFromQueue(playing)

        XCTAssertTrue(controller.isInQueue(playing), "the current track stays in the queue")
        XCTAssertEqual(controller.queueMessage, "CAN'T REMOVE THE PLAYING TRACK")
    }

    func testToggleInQueueAddsThenRemoves() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        let track = MockMusicData.tracks[3]
        let wasQueued = controller.isInQueue(track)
        controller.toggleInQueue(track)
        XCTAssertNotEqual(controller.isInQueue(track), wasQueued)
        controller.toggleInQueue(track)
        XCTAssertEqual(controller.isInQueue(track), wasQueued)
    }

    func testAddingATrackAlreadyInTheQueueReportsIt() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        let track = MockMusicData.tracks[0] // the demo queue starts with the first track
        controller.selectTrack(track)
        controller.addToQueue(track)
        XCTAssertTrue(controller.queueMessage?.contains("ALREADY IN QUEUE") == true)
    }

    // MARK: Carousel selection (arrows) and the per-row options menu

    func testSelectNextAndPreviousMoveThroughTheSongsCarousel() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectCategory(.songs)
        XCTAssertEqual(controller.selectionIndex, 0)

        controller.selectNext()          // Down / Right
        XCTAssertEqual(controller.selectionIndex, 1)
        controller.selectNext()
        XCTAssertEqual(controller.selectionIndex, 2)
        controller.selectPrevious()      // Up / Left
        XCTAssertEqual(controller.selectionIndex, 1)

        let total = controller.currentBrowseResults.count
        controller.select(index: total - 1)
        controller.selectNext()
        XCTAssertEqual(controller.selectionIndex, 0, "wraps round")
    }

    func testRowMenuOpensForOneTrackAndTogglesClosed() {
        let (controller, list) = controllerInAlbum(3)
        XCTAssertNil(controller.rowMenuTrackID)

        controller.openRowMenu(for: list[1])
        XCTAssertEqual(controller.rowMenuTrackID, list[1].id)

        controller.openRowMenu(for: list[2])
        XCTAssertEqual(controller.rowMenuTrackID, list[2].id, "opening another row moves the menu there")

        controller.openRowMenu(for: list[2])
        XCTAssertNil(controller.rowMenuTrackID, "pressing the same row again closes it")
    }

    func testRowMenuClosesWhenNavigatingAway() {
        let (controller, list) = controllerInAlbum(3)
        controller.openRowMenu(for: list[0])
        controller.closeDetail()
        XCTAssertNil(controller.rowMenuTrackID, "leaving the list closes the menu")
    }

    func testRowMenuActionsPlayLikeAndQueue() {
        let (controller, list) = controllerInAlbum(4)
        let track = list[2]
        controller.openRowMenu(for: track)

        XCTAssertFalse(controller.playerState.favoriteTrackIDs.contains(track.id))
        controller.toggleFavorite(for: track)
        XCTAssertTrue(controller.playerState.favoriteTrackIDs.contains(track.id))

        controller.toggleInQueue(track) // already in the album queue? no queue yet, so this adds
        XCTAssertTrue(controller.isInQueue(track))

        controller.playFromCurrentList(startingAt: track)
        XCTAssertEqual(controller.playerState.currentTrack?.id, track.id)
    }

    // MARK: Keyboard highlight inside an album's song list

    func testOpeningAnAlbumStartsTheHighlightOnPlayAll() {
        let (controller, _) = controllerInAlbum(4)
        XCTAssertTrue(controller.detailPlayAllFocused, "nothing plays until you choose; the highlight starts on PLAY ALL")
    }

    func testArrowsMoveFromPlayAllThroughTheSongsAndBack() {
        let (controller, list) = controllerInAlbum(3)

        controller.selectNext()   // PLAY ALL -> track 0
        XCTAssertFalse(controller.detailPlayAllFocused)
        XCTAssertEqual(controller.selectionIndex, 0)

        controller.selectNext()   // track 0 -> 1
        controller.selectNext()   // track 1 -> 2
        XCTAssertEqual(controller.selectionIndex, 2)
        controller.selectNext()   // at the last track, stays put
        XCTAssertEqual(controller.selectionIndex, 2)

        controller.selectPrevious() // 2 -> 1
        XCTAssertEqual(controller.selectionIndex, 1)
        controller.selectPrevious() // 1 -> 0
        controller.selectPrevious() // 0 -> PLAY ALL
        XCTAssertTrue(controller.detailPlayAllFocused)
        controller.selectPrevious() // already at the top, stays
        XCTAssertTrue(controller.detailPlayAllFocused)
        _ = list
    }

    func testConfirmOnPlayAllPlaysTheWholeAlbum() {
        let (controller, list) = controllerInAlbum(4)
        XCTAssertTrue(controller.detailPlayAllFocused)

        controller.confirmSelection()

        XCTAssertEqual(controller.playerState.currentTrack?.id, list[0].id)
        XCTAssertEqual(controller.playerState.queue.map(\.id), list.map(\.id))
        XCTAssertTrue(controller.playerState.isPlaying)
    }

    func testConfirmOnAHighlightedSongPlaysThatSongInContext() {
        let (controller, list) = controllerInAlbum(4)
        controller.selectNext() // onto track 0
        controller.selectNext() // track 1
        controller.selectNext() // track 2
        XCTAssertFalse(controller.detailPlayAllFocused)

        controller.confirmSelection()

        XCTAssertEqual(controller.playerState.currentTrack?.id, list[2].id)
        XCTAssertEqual(controller.playerState.queue.first?.id, list[2].id, "plays from the highlighted song with the rest queued")
    }

    // MARK: Quick-action bar under the selected song in the carousel

    func testCarouselActionsToggleOpenAndClosed() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectCategory(.songs)
        XCTAssertFalse(controller.carouselActionsShown)

        controller.toggleCarouselActions()
        XCTAssertTrue(controller.carouselActionsShown)
        controller.toggleCarouselActions()
        XCTAssertFalse(controller.carouselActionsShown, "pressing the button again closes the bar")
    }

    func testMovingTheCarouselSelectionClosesTheActionBar() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectCategory(.songs)
        controller.toggleCarouselActions()
        XCTAssertTrue(controller.carouselActionsShown)

        controller.selectNext()
        XCTAssertFalse(controller.carouselActionsShown, "the bar belonged to the previous song, so it closes")
    }

    func testChangingCategoryClosesTheActionBar() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectCategory(.songs)
        controller.toggleCarouselActions()
        controller.selectCategory(.albums)
        XCTAssertFalse(controller.carouselActionsShown)
    }

    func testQuickActionsPlayQueueAndLikeTheSelectedSong() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectCategory(.songs)
        controller.select(index: 2)
        guard case .track(let track)? = controller.selectedBrowseResult else { return XCTFail("expected a song") }

        controller.toggleFavorite(for: track)
        XCTAssertTrue(controller.playerState.favoriteTrackIDs.contains(track.id))

        let queuedBefore = controller.isInQueue(track)
        controller.toggleInQueue(track)
        XCTAssertNotEqual(controller.isInQueue(track), queuedBefore)

        controller.selectTrack(track)
        XCTAssertEqual(controller.playerState.currentTrack?.id, track.id)
        XCTAssertTrue(controller.playerState.isPlaying)
    }

    // MARK: Songs-carousel options menu (same actions as a song row)

    func testCarouselMenuPlaysLikesAndQueuesTheSelectedSong() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectCategory(.songs)
        controller.select(index: 1)
        controller.toggleCarouselActions()
        XCTAssertTrue(controller.carouselActionsShown)
        guard case .track(let track)? = controller.selectedBrowseResult else { return XCTFail("expected a song") }

        controller.toggleFavorite(for: track)
        XCTAssertTrue(controller.playerState.favoriteTrackIDs.contains(track.id))

        let before = controller.isInQueue(track)
        controller.toggleInQueue(track)
        XCTAssertNotEqual(controller.isInQueue(track), before)

        controller.selectTrack(track)
        controller.closeCarouselActions()
        XCTAssertFalse(controller.carouselActionsShown)
        XCTAssertEqual(controller.playerState.currentTrack?.id, track.id)
    }
}
