import MediaPlayer
import XCTest
@testable import NativeRadio

@MainActor
final class VolumeAndMediaTests: XCTestCase {
    private func isolatedDefaults() -> UserDefaults {
        let name = "NativeRadioVolumeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    // MARK: Volume

    func testVolumeDefaultsAndPerceptualGain() {
        let volume = VolumeSettings(defaults: nil)
        XCTAssertEqual(volume.level, 0.8, accuracy: 0.0001)
        XCTAssertEqual(volume.effectiveGain, 0.64, accuracy: 0.0001, "gain is the level squared")

        volume.setLevel(1)
        XCTAssertEqual(volume.effectiveGain, 1, accuracy: 0.0001)
        volume.setLevel(0.5)
        XCTAssertEqual(volume.effectiveGain, 0.25, accuracy: 0.0001)
        volume.setLevel(0)
        XCTAssertEqual(volume.effectiveGain, 0)
        XCTAssertTrue(volume.isSilent)
    }

    func testVolumeIsClampedAndIgnoresGarbage() {
        let volume = VolumeSettings(defaults: nil)
        volume.setLevel(5)
        XCTAssertEqual(volume.level, 1)
        volume.setLevel(-2)
        XCTAssertEqual(volume.level, 0)
        volume.setLevel(.nan)
        XCTAssertEqual(volume.level, 0.8, accuracy: 0.0001, "an invalid value falls back to the default")
    }

    func testMuteAndUnmuteBehaviour() {
        let volume = VolumeSettings(defaults: nil)
        volume.setLevel(0.6)
        volume.toggleMute()
        XCTAssertTrue(volume.isMuted)
        XCTAssertEqual(volume.effectiveGain, 0)
        XCTAssertEqual(volume.level, 0.6, accuracy: 0.0001, "muting remembers the level")

        volume.toggleMute()
        XCTAssertFalse(volume.isMuted)
        XCTAssertEqual(volume.effectiveGain, 0.36, accuracy: 0.0001)

        volume.toggleMute()
        volume.setLevel(0.3)
        XCTAssertFalse(volume.isMuted, "moving the slider while muted unmutes")

        volume.setLevel(0)
        volume.toggleMute()
        XCTAssertEqual(volume.level, 0.5, accuracy: 0.0001, "unmuting from zero would stay silent, so it goes to a normal level")
        XCTAssertFalse(volume.isSilent)
    }

    func testNudgeMovesInStepsAndStopsAtTheEnds() {
        let volume = VolumeSettings(defaults: nil)
        volume.setLevel(0.52)
        volume.nudge(by: VolumeSettings.step)
        XCTAssertEqual(volume.level, 0.55, accuracy: 0.0001, "snaps to the step grid")
        volume.nudge(by: -VolumeSettings.step)
        volume.nudge(by: -VolumeSettings.step)
        XCTAssertEqual(volume.level, 0.45, accuracy: 0.0001)
        for _ in 0..<40 { volume.nudge(by: VolumeSettings.step) }
        XCTAssertEqual(volume.level, 1)
        for _ in 0..<40 { volume.nudge(by: -VolumeSettings.step) }
        XCTAssertEqual(volume.level, 0)
    }

    func testVolumePersistsAndNotifiesWithTheEffectiveGain() {
        let defaults = isolatedDefaults()
        let volume = VolumeSettings(defaults: defaults)
        var gains: [Float] = []
        volume.onChange = { gains.append($0) }

        volume.setLevel(0.5)
        volume.toggleMute()
        volume.setLevel(0.5) // unchanged level, but it unmutes
        XCTAssertEqual(gains.count, 3)
        XCTAssertEqual(gains[0], 0.25, accuracy: 0.0001)
        XCTAssertEqual(gains[1], 0)
        XCTAssertEqual(gains[2], 0.25, accuracy: 0.0001)

        volume.setLevel(0.9)
        volume.toggleMute()
        let restored = VolumeSettings(defaults: defaults)
        XCTAssertEqual(restored.level, 0.9, accuracy: 0.0001)
        XCTAssertTrue(restored.isMuted)
    }

    func testControllerSendsVolumeToTheAudioBackend() {
        let audio = FakeAudioPlayback()
        let volume = VolumeSettings(defaults: nil)
        volume.setLevel(0.5)
        let controller = MusicOverlayController(volume: volume, audio: audio)
        XCTAssertEqual(audio.volume ?? -1, 0.25, accuracy: 0.0001, "the saved volume is applied at start")

        volume.setLevel(1)
        XCTAssertEqual(audio.volume ?? -1, 1, accuracy: 0.0001)
        volume.toggleMute()
        XCTAssertEqual(audio.volume, 0)
        _ = controller
    }

    // MARK: Reporting to the system and Discord

    private func controller(reporter: RecordingReporter, audio: FakeAudioPlayback = FakeAudioPlayback()) -> MusicOverlayController {
        MusicOverlayController(audio: audio, reporters: [reporter])
    }

    func testChangingTrackAndPlayStateIsReported() {
        let reporter = RecordingReporter()
        let controller = controller(reporter: reporter)
        let tracks = MockMusicData.tracks

        controller.selectTrack(tracks[2])
        XCTAssertEqual(reporter.snapshots.count, 1)
        let first = try? XCTUnwrap(reporter.snapshots.last ?? nil)
        XCTAssertEqual(first?.title, tracks[2].title)
        XCTAssertEqual(first?.artist, tracks[2].artistName)
        XCTAssertEqual(first?.album, tracks[2].albumTitle)
        XCTAssertEqual(first?.duration, tracks[2].duration)
        XCTAssertEqual(first?.isPlaying, true)

        controller.togglePlayPause()
        XCTAssertEqual(reporter.snapshots.count, 2)
        XCTAssertEqual(reporter.snapshots.last??.isPlaying, false)

        controller.selectTrack(tracks[3])
        XCTAssertEqual(reporter.snapshots.last??.title, tracks[3].title)
    }

    func testClockTicksAreNotReportedButSeeksAre() {
        let reporter = RecordingReporter()
        let controller = controller(reporter: reporter)
        controller.selectTrack(MockMusicData.tracks[0])
        let reported = reporter.snapshots.count

        for _ in 0..<20 { controller.tickPlaybackClock(elapsed: 0.25) }
        XCTAssertEqual(reporter.snapshots.count, reported, "listeners extrapolate between updates")

        controller.setProgress(0.5)
        XCTAssertEqual(reporter.snapshots.count, reported + 1)
        let duration = MockMusicData.tracks[0].duration
        XCTAssertEqual(reporter.snapshots.last??.elapsed ?? -1, duration * 0.5, accuracy: 0.001)
    }

    func testTrackEndingIsReportedAsANewTrack() {
        let reporter = RecordingReporter()
        let controller = controller(reporter: reporter)
        controller.selectTrack(MockMusicData.tracks[0])
        controller.enqueue(MockMusicData.tracks[1])
        let reported = reporter.snapshots.count

        controller.tickPlaybackClock(elapsed: 10_000)

        XCTAssertGreaterThan(reporter.snapshots.count, reported)
        XCTAssertEqual(reporter.snapshots.last??.title, MockMusicData.tracks[1].title)
        XCTAssertEqual(reporter.snapshots.last??.elapsed ?? -1, 0, accuracy: 0.001)
    }

    func testAddingAReporterLaterReportsTheCurrentState() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        controller.selectTrack(MockMusicData.tracks[1])
        let late = RecordingReporter()
        controller.addReporter(late)
        XCTAssertEqual(late.snapshots.count, 1)
        XCTAssertEqual(late.snapshots.first??.title, MockMusicData.tracks[1].title)
    }

    func testEmptyCatalogReportsNothingPlaying() async throws {
        let defaultsName = "NRMediaTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        addTeardownBlock { defaults.removePersistentDomain(forName: defaultsName) }
        let settings = MusicSourceSettings(defaults: defaults)
        let reporter = RecordingReporter()
        let controller = MusicOverlayController(sourceSettings: settings, audio: FakeAudioPlayback(), reporters: [reporter])
        controller.selectTrack(MockMusicData.tracks[0])

        settings.setLocalFolder(FileManager.default.temporaryDirectory.appendingPathComponent("empty-\(UUID().uuidString)"))
        await controller.waitForReload()

        XCTAssertNotNil(reporter.snapshots.last, "the report list has entries")
        XCTAssertNil(reporter.snapshots.last!, "Control Center and Discord are told playback stopped")
    }

    // MARK: Media key commands

    func testMediaCommandsControlPlayback() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        let handlers = controller.mediaCommandHandlers
        controller.enqueue(MockMusicData.tracks[1])

        handlers.play()
        XCTAssertTrue(controller.playerState.isPlaying)
        handlers.play()
        XCTAssertTrue(controller.playerState.isPlaying, "play while playing does nothing, it must not toggle")

        handlers.pause()
        XCTAssertFalse(controller.playerState.isPlaying)
        handlers.pause()
        XCTAssertFalse(controller.playerState.isPlaying)

        handlers.togglePlayPause()
        XCTAssertTrue(controller.playerState.isPlaying)

        let first = controller.playerState.currentTrack?.id
        handlers.next()
        XCTAssertNotEqual(controller.playerState.currentTrack?.id, first)
        handlers.previous()
        XCTAssertEqual(controller.playerState.currentTrack?.id, first)
    }

    func testMediaSeekMovesPlaybackAndIgnoresBadInput() {
        let controller = MusicOverlayController(audio: FakeAudioPlayback())
        let handlers = controller.mediaCommandHandlers
        controller.selectTrack(MockMusicData.tracks[0])
        let duration = MockMusicData.tracks[0].duration

        handlers.seek(duration / 4)
        XCTAssertEqual(controller.playerState.progress, 0.25, accuracy: 0.0001)
        handlers.seek(duration * 10)
        XCTAssertEqual(controller.playerState.progress, 1, "past the end is clamped")
        handlers.seek(-5)
        XCTAssertEqual(controller.playerState.progress, 0)
    }

    func testMediaCommandsWithNothingToPlayAreHarmless() async throws {
        let defaultsName = "NRMediaEmpty.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        addTeardownBlock { defaults.removePersistentDomain(forName: defaultsName) }
        let settings = MusicSourceSettings(defaults: defaults)
        let controller = MusicOverlayController(sourceSettings: settings, audio: FakeAudioPlayback())
        settings.select(.localFolder)
        let handlers = controller.mediaCommandHandlers

        handlers.play()
        handlers.togglePlayPause()
        handlers.next()
        handlers.previous()
        handlers.seek(10)

        XCTAssertNil(controller.playerState.currentTrack)
        XCTAssertFalse(controller.playerState.isPlaying)
    }

    // MARK: System callbacks from other threads
    //
    // macOS calls the media-key handlers and the artwork provider on its own threads. A closure written inside a
    // @MainActor class is treated as main-actor-only in Swift 6, and calling it from another thread traps the app
    // (EXC_BREAKPOINT, "brk #0x1"). These tests call the real closures from a background thread; they crash if a
    // closure ever becomes main-actor-isolated again.

    private func backgroundCall<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(returning: work()) }
        }
    }

    /// Carries a system object to another thread. The tests only hand it to the code under test.
    private final class Unchecked<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    /// The handlers ignore the event they are given, so a stand-in object is enough to call them.
    private func stubEvent() -> Unchecked<MPRemoteCommandEvent> {
        Unchecked(unsafeBitCast(NSObject(), to: MPRemoteCommandEvent.self))
    }

    func testMediaKeyHandlerCanBeCalledFromAnyThreadAndRunsTheActionOnTheMainActor() async {
        let ran = expectation(description: "action ran on the main actor")
        let handler = SystemMediaControls.simpleHandler {
            XCTAssertTrue(Thread.isMainThread)
            ran.fulfill()
        }
        let event = stubEvent()

        let status = await backgroundCall { handler(event.value) }

        XCTAssertEqual(status, .success)
        await fulfillment(of: [ran], timeout: 2)
    }

    func testSeekHandlerCanBeCalledFromAnyThreadAndRejectsOtherEvents() async {
        let handler = SystemMediaControls.seekHandler { _ in XCTFail("not a seek event, so nothing should be seeked") }
        let event = stubEvent()

        let status = await backgroundCall { handler(event.value) }

        XCTAssertEqual(status, .commandFailed)
    }

    func testNowPlayingArtworkCanBeRequestedFromAnyThread() async {
        let image = NSImage(size: NSSize(width: 12, height: 12))
        let artwork = Unchecked(SystemMediaControls.makeArtwork(ImageBox(image)))
        let size = CGSize(width: 12, height: 12)

        let delivered = await backgroundCall { artwork.value.image(at: size) != nil }

        XCTAssertTrue(delivered)
    }
}
