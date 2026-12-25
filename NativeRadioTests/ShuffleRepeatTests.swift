import XCTest
@testable import NativeRadio

@MainActor
final class ShuffleRepeatTests: XCTestCase {
    private func tracks(_ n: Int) -> [MusicTrack] {
        (0..<n).map { i in
            MusicTrack(id: "t\(i)", title: "T\(i)", artistID: "a", artistName: "A", albumID: "al", albumTitle: "Al",
                       genre: "g", duration: 100, accentHex: "#fff", artworkSeed: i)
        }
    }

    private func state(_ n: Int) -> MusicPlayerState {
        MusicPlayerState(queue: tracks(n), currentIndex: 0)
    }

    // MARK: Repeat

    func testRepeatModeCyclesOffAllOne() {
        XCTAssertEqual(RepeatMode.off.next, .all)
        XCTAssertEqual(RepeatMode.all.next, .one)
        XCTAssertEqual(RepeatMode.one.next, .off)
        XCTAssertEqual(RepeatMode.allCases, [.off, .all, .one])
    }

    func testAutoAdvanceStopsAtTheEndWhenRepeatIsOff() {
        var s = state(3)
        s.setRepeatMode(.off)
        XCTAssertTrue(s.next(auto: true))   // 0 -> 1
        XCTAssertTrue(s.next(auto: true))   // 1 -> 2
        XCTAssertFalse(s.next(auto: true), "the queue is finished, so do not wrap")
        XCTAssertEqual(s.currentIndex, 2, "stays on the last song")
    }

    func testAutoAdvanceWrapsWithRepeatAll() {
        var s = state(3)
        s.setRepeatMode(.all)
        XCTAssertTrue(s.next(auto: true))
        XCTAssertTrue(s.next(auto: true))
        XCTAssertTrue(s.next(auto: true), "wraps")
        XCTAssertEqual(s.currentIndex, 0)
    }

    func testRepeatOneReplaysOnAutoAdvanceButNotOnManualNext() {
        var s = state(3)
        s.setRepeatMode(.one)
        s.setProgress(0.9)
        XCTAssertTrue(s.next(auto: true), "a finished song under Repeat One replays")
        XCTAssertEqual(s.currentIndex, 0)
        XCTAssertEqual(s.progress, 0, accuracy: 0.0001)

        XCTAssertTrue(s.next(auto: false), "pressing Next still moves on")
        XCTAssertEqual(s.currentIndex, 1)
    }

    func testManualNextAlwaysWrapsEvenWithRepeatOff() {
        var s = state(2)
        s.setRepeatMode(.off)
        s.nextTrack()            // 0 -> 1
        s.nextTrack()            // 1 -> 0, a deliberate press wraps
        XCTAssertEqual(s.currentIndex, 0)
    }

    func testFinishingTrackRemovesItAndLeavesUpcomingTrackAtTheFront() {
        var s = state(3)
        s.play()
        s.setProgress(0.7)

        XCTAssertEqual(s.finishCurrentTrack()?.id, "t0")
        XCTAssertEqual(s.queue.map(\.id), ["t1", "t2"])
        XCTAssertEqual(s.currentTrack?.id, "t1")
        XCTAssertEqual(s.progress, 0, accuracy: 0.0001)
        XCTAssertTrue(s.isPlaying)
    }

    func testFinishedTrackCanBeEnqueuedAgainAtTheEnd() {
        var s = state(2)
        let finished = s.currentTrack!
        s.play()

        XCTAssertEqual(s.finishCurrentTrack()?.id, finished.id)
        XCTAssertEqual(s.queue.map(\.id), ["t1"])
        XCTAssertEqual(s.enqueue(finished), .enqueued)
        XCTAssertEqual(s.queue.map(\.id), ["t1", "t0"])
    }

    func testFinishingLastTrackKeepsItAsStoppedNowPlayingButRemovesItFromQueue() {
        var s = state(1)
        s.play()
        s.setProgress(0.8)

        XCTAssertEqual(s.finishCurrentTrack()?.id, "t0")
        XCTAssertTrue(s.queue.isEmpty)
        XCTAssertEqual(s.currentTrack?.id, "t0")
        XCTAssertEqual(s.progress, 0, accuracy: 0.0001)
        XCTAssertFalse(s.isPlaying)

        s.togglePlayPause()

        XCTAssertEqual(s.queue.map(\.id), ["t0"])
        XCTAssertEqual(s.currentTrack?.id, "t0")
        XCTAssertTrue(s.isPlaying)
    }

    func testClearingQueueKeepsCurrentTrackProgressAndPlayback() {
        var s = MusicPlayerState(queue: tracks(3), currentIndex: 1)
        s.play()
        s.setProgress(0.4)
        XCTAssertTrue(s.canClearQueue)

        s.clearQueue()

        XCTAssertFalse(s.canClearQueue)
        XCTAssertEqual(s.queue.map(\.id), ["t1"])
        XCTAssertEqual(s.currentTrack?.id, "t1")
        XCTAssertEqual(s.progress, 0.4, accuracy: 0.0001)
        XCTAssertTrue(s.isPlaying)
    }

    func testFinishCurrentTrackPreservesRepeatBehavior() {
        var repeatOne = state(2)
        repeatOne.setRepeatMode(.one)
        repeatOne.play()
        repeatOne.setProgress(0.8)
        XCTAssertEqual(repeatOne.finishCurrentTrack()?.id, "t0")
        XCTAssertEqual(repeatOne.queue.map(\.id), ["t0", "t1"])
        XCTAssertEqual(repeatOne.currentTrack?.id, "t0")
        XCTAssertEqual(repeatOne.progress, 0, accuracy: 0.0001)

        var repeatAll = state(3)
        repeatAll.setRepeatMode(.all)
        repeatAll.play()
        XCTAssertEqual(repeatAll.finishCurrentTrack()?.id, "t0")
        XCTAssertEqual(repeatAll.queue.map(\.id), ["t1", "t2", "t0"])
        XCTAssertEqual(repeatAll.currentTrack?.id, "t1")
    }

    func testRefreshingCatalogPreservesCurrentPlaybackAndDropsMissingUpcomingTracks() {
        var s = state(2)
        s.play()
        s.setProgress(0.3)
        let updated = MusicTrack(id: "t0", title: "Updated", artistID: "a", artistName: "A", albumID: "al",
                                 albumTitle: "Al", genre: "g", duration: 100, accentHex: "#fff", artworkSeed: 0)

        s.refreshTracks(with: [updated])

        XCTAssertEqual(s.currentTrack?.title, "Updated")
        XCTAssertEqual(s.queue.map(\.id), ["t0"])
        XCTAssertEqual(s.progress, 0.3, accuracy: 0.0001)
        XCTAssertTrue(s.isPlaying)
    }

    // MARK: Previous

    func testPreviousRestartsThenGoesBack() {
        var s = state(3)
        s.nextTrack()                      // on song 1
        s.setProgress(0.5)
        s.previous()
        XCTAssertEqual(s.currentIndex, 1, "mid-song, Previous restarts the current song")
        XCTAssertEqual(s.progress, 0, accuracy: 0.0001)
        s.previous()
        XCTAssertEqual(s.currentIndex, 0, "at the start, Previous goes to the song before")
    }

    func testPreviousWrapsToTheEnd() {
        var s = state(3)
        s.previous()
        XCTAssertEqual(s.currentIndex, 2)
    }

    // MARK: Shuffle

    func testShuffleKeepsTheCurrentSongAndVisitsEveryOtherOnce() {
        var s = state(6)
        s.nextTrack()                      // start on song 1
        s.setShuffled(true)
        XCTAssertTrue(s.isShuffled)
        XCTAssertEqual(s.currentTrack?.id, "t1", "the song you were on keeps playing")

        var visited: [Int] = [1]
        s.setRepeatMode(.all)
        for _ in 0..<5 {
            s.nextTrack()
            visited.append(Int(s.currentTrack!.id.dropFirst())!)
        }
        XCTAssertEqual(Set(visited), Set(0..<6), "every song is played once before repeating")
        s.nextTrack()
        XCTAssertEqual(s.currentTrack?.id, "t1", "then it wraps to the start of the shuffle")
    }

    func testTurningShuffleOffReturnsToQueueOrder() {
        var s = state(4)
        s.setShuffled(true)
        s.setShuffled(false)
        XCTAssertFalse(s.isShuffled)
        s.nextTrack()
        XCTAssertEqual(s.currentIndex, 1, "back to 0,1,2,3 order")
    }

    func testEnqueuedSongJoinsTheShuffleAndRemovalKeepsItValid() {
        var s = MusicPlayerState(queue: tracks(3), currentIndex: 0)
        s.setShuffled(true)
        let extra = MusicTrack(id: "t9", title: "T9", artistID: "a", artistName: "A", albumID: "al", albumTitle: "Al", genre: "g", duration: 100, accentHex: "#fff", artworkSeed: 9)
        XCTAssertEqual(s.enqueue(extra), .enqueued)
        s.setRepeatMode(.all)
        var seen = Set<String>()
        for _ in 0..<4 { seen.insert(s.currentTrack!.id); s.nextTrack() }
        XCTAssertEqual(seen, ["t0", "t1", "t2", "t9"], "the added song is part of the shuffle")

        s.removeFromQueue(trackID: "t1")
        s.setShuffled(true) // still consistent: no crash, still visits each remaining song
        var remaining = Set<String>()
        for _ in 0..<3 { remaining.insert(s.currentTrack!.id); s.nextTrack() }
        XCTAssertEqual(remaining, ["t0", "t2", "t9"])
    }

    // MARK: Controller + engine

    func testControllerExposesAndTogglesShuffleAndRepeat() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        XCTAssertFalse(controller.isShuffled)
        XCTAssertEqual(controller.repeatMode, .off)

        controller.toggleShuffle()
        XCTAssertTrue(controller.isShuffled)
        controller.cycleRepeatMode()
        XCTAssertEqual(controller.repeatMode, .all)
        controller.cycleRepeatMode()
        controller.cycleRepeatMode()
        XCTAssertEqual(controller.repeatMode, .off)
    }

    func testFinishingTheLastSongWithRepeatOffKeepsThePlayerReadyToReplay() {
        let audio = FakeAudioPlayback()
        let one = MusicTrack(id: "only", title: "Only", artistID: "a", artistName: "A", albumID: "al", albumTitle: "Al", genre: "g", duration: 100, accentHex: "#fff", artworkSeed: 1, playbackURL: URL(fileURLWithPath: "/m/only.flac"))
        let next = MusicTrack(id: "next", title: "Next", artistID: "a", artistName: "A", albumID: "al", albumTitle: "Al", genre: "g", duration: 100, accentHex: "#fff", artworkSeed: 2, playbackURL: URL(fileURLWithPath: "/m/next.flac"))
        let controller = MusicOverlayController(catalog: MusicCatalog(tracks: [one, next], albums: [], artists: [], playlists: []), lyricsProvider: EmptyLyricsProvider(), audio: audio)
        controller.selectTrack(one)
        XCTAssertTrue(controller.playerState.isPlaying)

        audio.finished = true
        controller.tickPlaybackClock(elapsed: 0.25)

        XCTAssertFalse(controller.playerState.isPlaying, "a single song with Repeat off stops at the beginning")
        XCTAssertEqual(controller.playerState.currentTrack?.id, "only")
        XCTAssertTrue(controller.playerState.queue.isEmpty)
        XCTAssertEqual(controller.playerState.progress, 0)
        XCTAssertEqual(controller.recentlyPlayedTracks.map(\.id), ["only"])
        XCTAssertFalse(audio.isPlaying)

        controller.selectTrack(next)

        XCTAssertEqual(controller.playerState.queue.map(\.id), ["next"])
        XCTAssertEqual(controller.playerState.progress, 0)
        XCTAssertTrue(controller.playerState.isPlaying)
        XCTAssertTrue(audio.isPlaying, "selecting a new song after the queue ends starts it immediately")
    }

    func testKeyboardPlayRestartsTheLastFinishedSongAtTheBeginning() {
        let audio = FakeAudioPlayback()
        let only = MusicTrack(id: "only", title: "Only", artistID: "a", artistName: "A", albumID: "al",
                              albumTitle: "Al", genre: "g", duration: 100, accentHex: "#fff", artworkSeed: 1,
                              playbackURL: URL(fileURLWithPath: "/m/only.flac"))
        let controller = MusicOverlayController(
            catalog: MusicCatalog(tracks: [only], albums: [], artists: [], playlists: []),
            lyricsProvider: EmptyLyricsProvider(),
            audio: audio
        )
        controller.selectTrack(only)
        audio.currentTime = audio.duration
        audio.finished = true
        controller.tickPlaybackClock(elapsed: 0.25)

        XCTAssertEqual(controller.playerState.currentTrack?.id, "only")
        XCTAssertTrue(controller.playerState.queue.isEmpty)
        XCTAssertEqual(controller.playerState.progress, 0)
        XCTAssertFalse(controller.playerState.isPlaying)
        XCTAssertEqual(audio.currentTime, 0)
        XCTAssertFalse(audio.isPlaying)

        controller.setPlaying(true)

        XCTAssertEqual(controller.playerState.queue.map(\.id), ["only"])
        XCTAssertTrue(controller.playerState.isPlaying)
        XCTAssertTrue(audio.isPlaying)
        XCTAssertEqual(audio.currentTime, 0)
    }

    func testPlaybackHistoryIsDeduplicatedAndPersistsAcrossStoreInstances() {
        let suite = "PlaybackHistoryStoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let history = PlaybackHistoryStore(defaults: defaults)
        history.record(trackID: "first")
        history.record(trackID: "second")
        history.record(trackID: "first")

        XCTAssertEqual(history.trackIDs, ["first", "second"])
        XCTAssertEqual(PlaybackHistoryStore(defaults: defaults).trackIDs, ["first", "second"])
        history.clear()
        XCTAssertTrue(PlaybackHistoryStore(defaults: defaults).trackIDs.isEmpty)
    }

    func testRepeatAllKeepsPlayingPastTheLastSong() {
        let audio = FakeAudioPlayback()
        let list = tracks(2).map { MusicTrack(id: $0.id, title: $0.title, artistID: $0.artistID, artistName: $0.artistName, albumID: $0.albumID, albumTitle: $0.albumTitle, genre: $0.genre, duration: $0.duration, accentHex: $0.accentHex, artworkSeed: $0.artworkSeed, playbackURL: URL(fileURLWithPath: "/m/\($0.id).flac")) }
        let controller = MusicOverlayController(catalog: MusicCatalog(tracks: list, albums: [], artists: [], playlists: []), lyricsProvider: EmptyLyricsProvider(), audio: audio)
        controller.selectTrack(list[0])
        controller.enqueue(list[1])
        controller.cycleRepeatMode() // .all
        controller.playNext()        // now on the last song
        XCTAssertEqual(controller.playerState.currentTrack?.id, list[1].id)

        audio.finished = true
        controller.tickPlaybackClock(elapsed: 0.25)

        XCTAssertEqual(controller.playerState.currentTrack?.id, list[0].id, "wraps to the first song")
        XCTAssertTrue(controller.playerState.isPlaying)
    }
}
