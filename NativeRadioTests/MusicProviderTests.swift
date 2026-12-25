import XCTest
@testable import NativeRadio

/// Stands in for the audio engine: records what the controller asks for and lets a test set the "audio clock".
@MainActor
final class FakeAudioPlayback: AudioPlayback {
    private(set) var loadedURL: URL?
    private(set) var isPlaying = false
    private(set) var seeks: [TimeInterval] = []
    private(set) var equalizer: EqualizerState?
    private(set) var volume: Float?
    private(set) var transitions: [(URL?, Bool, TimeInterval)] = []
    var duration: TimeInterval = 100
    var currentTime: TimeInterval = 0
    var finished = false

    var hasItem: Bool { loadedURL != nil }

    func load(_ url: URL?) {
        loadedURL = url
        currentTime = 0
        finished = false
    }

    func transition(to url: URL?, playing: Bool, fadeDuration: TimeInterval) {
        transitions.append((url, playing, fadeDuration))
        load(url)
        if playing { play() } else { pause() }
    }

    func play() { if hasItem { isPlaying = true } }
    func pause() { isPlaying = false }
    func pauseAndRewind() {
        isPlaying = false
        currentTime = 0
        finished = false
    }

    func seek(to seconds: TimeInterval) {
        seeks.append(seconds)
        currentTime = seconds
    }

    func hasFinished(duration: TimeInterval) -> Bool { isPlaying && finished }
    func apply(equalizer state: EqualizerState) { equalizer = state }
    func setVolume(_ gain: Float) { volume = gain }
}

@MainActor
final class MusicProviderTests: XCTestCase {
    private var cleanup: [() -> Void] = []

    override func tearDown() async throws {
        cleanup.forEach { $0() }
        cleanup = []
        // super.tearDown() is a no-op; calling it from this @MainActor context would
        // "send" the non-Sendable XCTestCase across isolation under Swift 6.
    }

    private func isolatedDefaults() -> UserDefaults {
        let name = "NativeRadioTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        cleanup.append { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("NativeRadioMusic-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        cleanup.append { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Writes a valid 8 kHz mono silent WAV so AVFoundation can read its duration.
    private func writeWAV(at url: URL, seconds: Int = 1) throws {
        let sampleRate = 8000
        let dataSize = sampleRate * seconds
        var data = Data()
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(Data("RIFF".utf8)); append32(UInt32(36 + dataSize)); data.append(Data("WAVE".utf8))
        data.append(Data("fmt ".utf8)); append32(16); append16(1); append16(1)
        append32(UInt32(sampleRate)); append32(UInt32(sampleRate)); append16(1); append16(8)
        data.append(Data("data".utf8)); append32(UInt32(dataSize))
        data.append(Data(repeating: 128, count: dataSize))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    func testSwitchingTracksWhilePausedResetsAudioPosition() throws {
        let folder = try temporaryFolder()
        let firstURL = folder.appendingPathComponent("first.wav")
        let secondURL = folder.appendingPathComponent("second.wav")
        try writeWAV(at: firstURL, seconds: 3)
        try writeWAV(at: secondURL, seconds: 3)

        let engine = AudioPlaybackEngine()
        engine.load(firstURL)
        engine.seek(to: 1.5)
        XCTAssertEqual(engine.currentTime, 1.5, accuracy: 0.001)

        engine.transition(to: secondURL, playing: false, fadeDuration: 0)

        XCTAssertEqual(engine.loadedURL, secondURL)
        XCTAssertEqual(engine.currentTime, 0, accuracy: 0.001)
    }

    // MARK: Settings

    func testSettingsDefaultToLocalFolderAndIgnoreUnavailableProviders() {
        let settings = MusicSourceSettings(defaults: isolatedDefaults())
        XCTAssertEqual(settings.selectedKind, .localFolder)

        settings.select(.spotify)
        settings.select(.youtubeMusic)
        XCTAssertEqual(settings.selectedKind, .localFolder)
        XCTAssertFalse(MusicProviderKind.spotify.isAvailable)
        XCTAssertEqual(MusicProviderKind.spotify.unavailableReason, "Coming soon")
        XCTAssertNil(MusicProviderKind.localFolder.unavailableReason)
    }

    func testSettingsPersistChoiceAndFolderAndNotifyAfterApplying() throws {
        let defaults = isolatedDefaults()
        let folder = try temporaryFolder()
        let settings = MusicSourceSettings(defaults: defaults)
        var observedKinds: [MusicProviderKind] = []
        settings.onChange = { observedKinds.append(settings.selectedKind) }

        settings.select(.localFolder)
        settings.setLocalFolder(folder)
        XCTAssertEqual(observedKinds, [.localFolder], "listeners must see the already-applied value")

        let restored = MusicSourceSettings(defaults: defaults)
        XCTAssertEqual(restored.selectedKind, .localFolder)
        XCTAssertEqual(restored.localFolderURL?.path, folder.path)

        restored.setLocalFolder(nil)
        XCTAssertNil(MusicSourceSettings(defaults: defaults).localFolderURL)
    }

    func testStoredUnavailableOrRemovedProviderFallsBackToLocalFolder() {
        let defaults = isolatedDefaults()
        defaults.set(MusicProviderKind.appleMusic.rawValue, forKey: "musicSource.kind")
        XCTAssertEqual(MusicSourceSettings(defaults: defaults).selectedKind, .localFolder)

        defaults.set("demo", forKey: "musicSource.kind")
        XCTAssertEqual(MusicSourceSettings(defaults: defaults).selectedKind, .localFolder)
    }

    func testMakeProviderNeedsAFolderForLocalSource() throws {
        let settings = MusicSourceSettings(defaults: isolatedDefaults())
        XCTAssertNil(settings.makeProvider())

        settings.select(.localFolder)
        XCTAssertNil(settings.makeProvider())

        settings.setLocalFolder(try temporaryFolder())
        XCTAssertEqual(settings.makeProvider()?.kind, .localFolder)
    }

    // MARK: Local folder provider

    func testStableHashIsDeterministic() {
        XCTAssertEqual(LocalFolderMusicProvider.stableHash(""), 0xcbf29ce484222325)
        XCTAssertEqual(LocalFolderMusicProvider.stableHash("a"), 0xaf63dc4c8601ec8c)
    }

    func testLocalFolderBuildsCatalogFromAudioFilesAndSkipsOthers() async throws {
        let root = try temporaryFolder()
        try writeWAV(at: root.appendingPathComponent("Loose Song.wav"))
        try writeWAV(at: root.appendingPathComponent("Road Mix/01 First.wav"))
        try writeWAV(at: root.appendingPathComponent("Road Mix/02 Second.wav"), seconds: 2)
        try Data("not audio".utf8).write(to: root.appendingPathComponent("notes.txt"))
        try Data("broken".utf8).write(to: root.appendingPathComponent("Broken.mp3"))

        let catalog = try await LocalFolderMusicProvider(folderURL: root).loadCatalog()

        XCTAssertEqual(catalog.tracks.count, 3, "text and unreadable files are skipped")
        XCTAssertTrue(catalog.tracks.allSatisfy { $0.playbackURL != nil && $0.duration > 0 })
        XCTAssertEqual(Set(catalog.tracks.map(\.id)).count, 3)
        XCTAssertTrue(catalog.tracks.contains { $0.title == "01 First" && $0.albumTitle == "Road Mix" && $0.artistName == "Unknown Artist" })

        let all = try XCTUnwrap(catalog.playlists.first { $0.id == "local-all" })
        XCTAssertEqual(all.trackIDs.count, 3)
        XCTAssertTrue(catalog.playlists.contains { $0.name == "Road Mix" && $0.trackIDs.count == 2 })
        XCTAssertFalse(catalog.albums.isEmpty)
        XCTAssertEqual(Set(catalog.albums.flatMap(\.trackIDs)), Set(catalog.tracks.map(\.id)))
    }

    func testLocalFolderIdsAreStableAcrossScans() async throws {
        let root = try temporaryFolder()
        try writeWAV(at: root.appendingPathComponent("Song.wav"))
        let provider = LocalFolderMusicProvider(folderURL: root)
        let first = try await provider.loadCatalog()
        let second = try await provider.loadCatalog()
        XCTAssertEqual(first.tracks.map(\.id), second.tracks.map(\.id))
        XCTAssertEqual(first.tracks.map(\.artworkSeed), second.tracks.map(\.artworkSeed))
    }

    func testSupportedFormatsIncludeFlacAndCommonCodecs() {
        for ext in ["flac", "mp3", "m4a", "aac", "wav", "aiff", "aif", "caf", "ac3", "mp2", "m4b"] {
            XCTAssertTrue(LocalFolderMusicProvider.audioExtensions.contains(ext), ext)
        }
        for ext in ["ogg", "opus", "wma", "ape"] {
            XCTAssertFalse(LocalFolderMusicProvider.audioExtensions.contains(ext), "\(ext) cannot be decoded by macOS")
            XCTAssertTrue(LocalFolderMusicProvider.unsupportedExtensions.contains(ext), ext)
        }
        XCTAssertTrue(LocalFolderMusicProvider.audioExtensions.isDisjoint(with: LocalFolderMusicProvider.unsupportedExtensions))
    }

    func testScanSeparatesSupportedAndUnsupportedFilesCaseInsensitively() throws {
        let root = try temporaryFolder()
        for name in ["a.flac", "B.FLAC", "c.mp3", "d.ogg", "e.WMA", "f.opus", "notes.txt", "cover.jpg"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
        let scan = LocalFolderMusicProvider.scan(folder: root)
        XCTAssertEqual(scan.supported.map(\.lastPathComponent), ["a.flac", "B.FLAC", "c.mp3"])
        XCTAssertEqual(Set(scan.unsupported.map(\.lastPathComponent)), ["d.ogg", "e.WMA", "f.opus"])
    }

    func testScanNoteDescribesSkippedFiles() {
        XCTAssertNil(LocalFolderMusicProvider.scanNote(unsupported: [], unreadable: 0))
        let urls = ["a.ogg", "b.ogg", "c.wma"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        let note = LocalFolderMusicProvider.scanNote(unsupported: urls, unreadable: 2)
        XCTAssertEqual(note, "3 files skipped because macOS cannot decode them (.ogg ×2, .wma ×1); 2 unreadable files skipped.")
        XCTAssertEqual(
            LocalFolderMusicProvider.scanNote(unsupported: [], unreadable: 1),
            "1 unreadable file skipped."
        )
    }

    func testCatalogReportsSkippedFilesInItsNote() async throws {
        let root = try temporaryFolder()
        try writeWAV(at: root.appendingPathComponent("Good.wav"))
        try Data("x".utf8).write(to: root.appendingPathComponent("Skip.ogg"))
        try Data("broken".utf8).write(to: root.appendingPathComponent("Broken.flac"))

        let catalog = try await LocalFolderMusicProvider(folderURL: root).loadCatalog()
        XCTAssertEqual(catalog.tracks.count, 1)
        XCTAssertEqual(catalog.scanNote, "1 file skipped because macOS cannot decode them (.ogg ×1); 1 unreadable file skipped.")
    }

    func testFolderOfOnlyUnsupportedFilesExplainsWhyItIsEmpty() async throws {
        let root = try temporaryFolder()
        try Data("x".utf8).write(to: root.appendingPathComponent("Song.ogg"))
        let settings = MusicSourceSettings(defaults: isolatedDefaults())
        let controller = MusicOverlayController(sourceSettings: settings, audio: FakeAudioPlayback())
        settings.select(.localFolder)
        settings.setLocalFolder(root)
        await controller.waitForReload()

        XCTAssertTrue(controller.catalog.tracks.isEmpty)
        XCTAssertTrue(controller.emptyCatalogMessage.hasPrefix("No playable audio files found."))
        XCTAssertTrue(controller.emptyCatalogMessage.contains(".ogg"))
    }

    func testMissingFolderReportsAReadableError() async {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)")
        do {
            _ = try await LocalFolderMusicProvider(folderURL: missing).loadCatalog()
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("could not be found"))
        }
    }

    // MARK: Controller

    func testControllerStartsEmptyAndLoadsLocalFolderTracks() async throws {
        let root = try temporaryFolder()
        try writeWAV(at: root.appendingPathComponent("One.wav"))
        try writeWAV(at: root.appendingPathComponent("Two.wav"))

        let settings = MusicSourceSettings(defaults: isolatedDefaults())
        let controller = MusicOverlayController(sourceSettings: settings, audio: FakeAudioPlayback())
        XCTAssertTrue(controller.catalog.tracks.isEmpty)
        XCTAssertNil(controller.playerState.currentTrack)
        XCTAssertEqual(controller.emptyCatalogMessage, "Choose a music folder in Settings.")

        settings.setLocalFolder(root)
        XCTAssertEqual(controller.sourceState, .loading)
        XCTAssertEqual(controller.emptyCatalogMessage, "Loading your music…")
        await controller.waitForReload()

        XCTAssertEqual(controller.sourceState, .ready)
        XCTAssertEqual(controller.catalog.tracks.count, 2)
        XCTAssertNotNil(controller.playerState.currentTrack?.playbackURL)
        XCTAssertTrue(controller.currentLyrics.isEmpty, "local files have no bundled sample lyrics")
    }

    func testControllerShowsFolderErrorAndEmptyFolderMessage() async throws {
        let settings = MusicSourceSettings(defaults: isolatedDefaults())
        let controller = MusicOverlayController(sourceSettings: settings, audio: FakeAudioPlayback())
        let empty = try temporaryFolder()

        settings.setLocalFolder(empty)
        await controller.waitForReload()
        XCTAssertEqual(controller.emptyCatalogMessage, "No audio files found in that folder.")

        settings.setLocalFolder(FileManager.default.temporaryDirectory.appendingPathComponent("gone-\(UUID().uuidString)"))
        await controller.waitForReload()
        guard case .failed(let message) = controller.sourceState else { return XCTFail("expected failure") }
        XCTAssertTrue(message.contains("could not be found"))
    }

    func testLoadingMusicFolderResetsBrowseSearchAndPlayerState() async throws {
        let settings = MusicSourceSettings(defaults: isolatedDefaults())
        let controller = MusicOverlayController(sourceSettings: settings, audio: FakeAudioPlayback())
        controller.selectCategory(.albums)
        controller.openSearch()
        controller.updateSearchQuery("glass")
        controller.selectTrack(MockMusicData.tracks[2])

        settings.setLocalFolder(try temporaryFolder())
        await controller.waitForReload()

        XCTAssertFalse(controller.isSearchPresented)
        XCTAssertEqual(controller.navigationState.destination, .home)
        XCTAssertEqual(controller.searchQuery, "")
        XCTAssertFalse(controller.playerState.isPlaying)
    }
}

@MainActor
final class AudioSyncTests: XCTestCase {
    private func makeTracks() -> [MusicTrack] {
        (1...3).map { number in
            MusicTrack(
                id: "t\(number)", title: "Song \(number)", artistID: "a", artistName: "Band", albumID: "al", albumTitle: "Album",
                genre: "Test", duration: 200, accentHex: "#8D7BFF", artworkSeed: number,
                playbackURL: URL(fileURLWithPath: "/music/song\(number).flac")
            )
        }
    }

    private func setUpController() -> (MusicOverlayController, FakeAudioPlayback, [MusicTrack]) {
        let tracks = makeTracks()
        let audio = FakeAudioPlayback()
        let catalog = MusicCatalog(tracks: tracks, albums: [], artists: [], playlists: [])
        let controller = MusicOverlayController(catalog: catalog, lyricsProvider: EmptyLyricsProvider(), audio: audio)
        return (controller, audio, tracks)
    }

    func testSelectingATrackLoadsAndPlaysItsFile() {
        let (controller, audio, tracks) = setUpController()
        XCTAssertNil(audio.loadedURL, "nothing is loaded until playback starts")

        controller.selectTrack(tracks[1])

        XCTAssertEqual(audio.loadedURL, tracks[1].playbackURL)
        XCTAssertTrue(audio.isPlaying)
    }

    func testPauseResumeAndTrackChangesAreForwarded() {
        let (controller, audio, tracks) = setUpController()
        controller.selectTrack(tracks[0])
        controller.enqueue(tracks[1]) // the queue starts with one song, so give "next" somewhere to go
        controller.togglePlayPause()
        XCTAssertFalse(audio.isPlaying)
        controller.togglePlayPause()
        XCTAssertTrue(audio.isPlaying)

        controller.playNext()
        XCTAssertEqual(audio.loadedURL, tracks[1].playbackURL, "the next queued track is loaded")
        XCTAssertTrue(audio.isPlaying, "a track change keeps playing")

        controller.togglePlayPause()
        controller.playPrevious()
        XCTAssertFalse(audio.isPlaying, "a track change while paused stays paused")
    }

    func testSeekingMovesTheAudioButClockTicksDoNot() {
        let (controller, audio, tracks) = setUpController()
        controller.selectTrack(tracks[0])
        audio.seek(to: 0)
        let before = audio.seeks.count

        controller.setProgress(0.25)
        XCTAssertEqual(audio.seeks.count, before + 1)
        XCTAssertEqual(audio.seeks.last ?? -1, 25, accuracy: 0.001, "progress is scaled by the audio's own length")

        audio.currentTime = 60
        controller.tickPlaybackClock(elapsed: 0.25)
        XCTAssertEqual(controller.playerState.progress, 0.6, accuracy: 0.0001, "progress follows the audio clock, not wall time")
        XCTAssertEqual(audio.seeks.count, before + 1, "following the audio must not seek it again")
    }

    func testReachingTheEndAdvancesToTheNextTrack() {
        let (controller, audio, tracks) = setUpController()
        controller.selectTrack(tracks[0])
        controller.selectTrack(tracks[1])
        controller.selectTrack(tracks[0])
        audio.finished = true

        controller.tickPlaybackClock(elapsed: 0.25)

        XCTAssertEqual(controller.playerState.currentTrack?.id, tracks[1].id)
        XCTAssertEqual(audio.loadedURL, tracks[1].playbackURL)
        XCTAssertTrue(audio.isPlaying)
    }

    func testAFinishedSingleTrackStopsWithRepeatOffAndReplaysWithRepeatOne() {
        let (controller, audio, tracks) = setUpController()
        controller.selectTrack(tracks[0])
        audio.currentTime = 99
        audio.finished = true

        // Repeat off: a single song stops at its end instead of looping.
        controller.tickPlaybackClock(elapsed: 0.25)
        XCTAssertEqual(controller.playerState.currentTrack?.id, tracks[0].id)
        XCTAssertFalse(controller.playerState.isPlaying)
        XCTAssertFalse(audio.isPlaying)

        // Repeat one: the same song restarts from the beginning and keeps playing.
        controller.selectTrack(tracks[0])
        controller.cycleRepeatMode(); controller.cycleRepeatMode() // off -> all -> one
        XCTAssertEqual(controller.repeatMode, .one)
        audio.finished = true
        controller.tickPlaybackClock(elapsed: 0.25)
        XCTAssertEqual(controller.playerState.currentTrack?.id, tracks[0].id)
        XCTAssertEqual(audio.seeks.last, 0)
        XCTAssertTrue(audio.isPlaying)
        XCTAssertEqual(controller.playerState.progress, 0, accuracy: 0.0001)
    }

    func testEqualizerChangesReachTheAudioBackend() {
        let audio = FakeAudioPlayback()
        let equalizer = EqualizerSettings(defaults: nil)
        let controller = MusicOverlayController(equalizer: equalizer, audio: audio)
        XCTAssertEqual(audio.equalizer, .flat, "the saved setting is applied at start")

        equalizer.apply(EqualizerPreset.all[1])
        XCTAssertEqual(audio.equalizer, equalizer.state)
        equalizer.setEnabled(false)
        XCTAssertEqual(audio.equalizer?.isEnabled, false)
        _ = controller
    }

    func testSwitchingSourceStopsAndUnloadsTheAudio() async throws {
        let audio = FakeAudioPlayback()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NRAudio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let defaultsName = "NRAudioTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        addTeardownBlock { defaults.removePersistentDomain(forName: defaultsName) }
        let settings = MusicSourceSettings(defaults: defaults)
        let controller = MusicOverlayController(sourceSettings: settings, audio: audio)

        controller.selectTrack(MockMusicData.tracks[0])
        XCTAssertNil(audio.loadedURL, "demo tracks have no audio file")

        settings.select(.localFolder)
        XCTAssertNil(audio.loadedURL)
        XCTAssertFalse(audio.isPlaying)
    }
}
