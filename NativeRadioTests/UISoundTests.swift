import XCTest
@testable import NativeRadio

@MainActor
final class UISoundTests: XCTestCase {
    func testUISoundsPlayWhenMusicIsInactive() {
        let sounds = RecordingUISounds()
        let controller = MusicOverlayController(audio: FakeAudioPlayback(), uiSounds: sounds)

        controller.select(index: 1)
        controller.selectCategory(.albums)
        controller.confirmSelection()
        controller.goBack(closesOverlayWhenEmpty: false)

        XCTAssertEqual(sounds.played, [.scroll, .scroll, .select, .back])
    }

    func testUISoundsAreSuppressedWhileMusicIsPlaying() {
        let sounds = RecordingUISounds()
        let controller = MusicOverlayController(audio: FakeAudioPlayback(), uiSounds: sounds)
        controller.selectTrack(MockMusicData.tracks[1])

        controller.select(index: 1)
        controller.selectCategory(.albums)
        controller.confirmSelection()
        controller.goBack(closesOverlayWhenEmpty: false)

        XCTAssertTrue(sounds.played.isEmpty)
    }

    func testRapidScrollRequestsAreForwardedImmediately() {
        let sounds = RecordingUISounds()
        let controller = MusicOverlayController(audio: FakeAudioPlayback(), uiSounds: sounds)

        controller.select(index: 1)
        controller.select(index: 2)
        controller.select(index: 3)

        XCTAssertEqual(sounds.played, [.scroll, .scroll, .scroll])
    }
}

@MainActor
private final class RecordingUISounds: UISoundPlaying {
    private(set) var played: [UISound] = []

    func play(_ sound: UISound) {
        played.append(sound)
    }
}
