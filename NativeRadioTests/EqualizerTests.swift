import AVFoundation
import AudioToolbox
import XCTest
@testable import NativeRadio

@MainActor
final class EqualizerTests: XCTestCase {
    private func isolatedDefaults() -> UserDefaults {
        let name = "NativeRadioEQTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testPresetsAreWellFormed() {
        let names = EqualizerPreset.all.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(EqualizerPreset.all.first?.name, "Flat")
        for preset in EqualizerPreset.all {
            XCTAssertEqual(preset.gains.count, EqualizerState.bandFrequencies.count, preset.name)
            XCTAssertTrue(preset.gains.allSatisfy { EqualizerState.gainRange.contains($0) }, preset.name)
        }
        XCTAssertEqual(EqualizerState.bandLabels.count, EqualizerState.bandFrequencies.count)
    }

    func testGainsAreClampedAndNonFiniteValuesIgnored() {
        var state = EqualizerState.flat
        state.setGain(40, forBand: 3)
        XCTAssertEqual(state.gains[3], 12)
        state.setGain(-40, forBand: 3)
        XCTAssertEqual(state.gains[3], -12)
        state.setGain(.nan, forBand: 3)
        XCTAssertEqual(state.gains[3], 0)
        state.setGain(5, forBand: 99) // out of range band is ignored
        XCTAssertEqual(state.gains.count, 10)
        state.setPreamp(100)
        XCTAssertEqual(state.preamp, 12)
    }

    func testPresetNameTracksManualAdjustments() throws {
        var state = EqualizerState.flat
        let rock = try XCTUnwrap(EqualizerPreset.all.first { $0.name == "Rock" })
        state.apply(rock)
        XCTAssertEqual(state.presetName, "Rock")
        XCTAssertEqual(state.gains, rock.gains)

        state.setGain(state.gains[0] + 1, forBand: 0)
        XCTAssertNil(state.presetName, "hand-edited bands no longer match a preset")

        state.setGain(rock.gains[0], forBand: 0)
        XCTAssertEqual(state.presetName, "Rock", "returning to a preset's values selects it again")
    }

    func testSettingsPersistAndRestore() {
        let defaults = isolatedDefaults()
        let settings = EqualizerSettings(defaults: defaults)
        var observed: [EqualizerState] = []
        settings.onChange = { observed.append($0) }

        settings.apply(EqualizerPreset.all[1])
        settings.setPreamp(-3)
        settings.setEnabled(false)
        XCTAssertEqual(observed.count, 3)
        XCTAssertEqual(observed.last, settings.state)

        let restored = EqualizerSettings(defaults: defaults)
        XCTAssertEqual(restored.state, settings.state)
        XCTAssertFalse(restored.state.isEnabled)
        XCTAssertEqual(restored.state.preamp, -3)
    }

    func testResetReturnsToFlatButKeepsOnOffChoice() {
        let settings = EqualizerSettings(defaults: nil)
        settings.apply(EqualizerPreset.all[2])
        settings.setEnabled(false)
        settings.reset()
        XCTAssertEqual(settings.state.gains, EqualizerState.flat.gains)
        XCTAssertEqual(settings.state.presetName, "Flat")
        XCTAssertFalse(settings.state.isEnabled)
    }

    func testRedundantChangesDoNotNotify() {
        let settings = EqualizerSettings(defaults: nil)
        var count = 0
        settings.onChange = { _ in count += 1 }
        settings.setGain(0, forBand: 2)
        settings.setEnabled(true)
        XCTAssertEqual(count, 0)
    }

    func testAudioUnitConfigurationMatchesState() throws {
        // Needs the system's equalizer audio unit, which sandboxed or headless machines may not provide.
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_NBandEQ,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        )
        try XCTSkipIf(AudioComponentFindNext(nil, &description) == nil, "No audio components available in this environment")

        let eq = AVAudioUnitEQ(numberOfBands: EqualizerState.bandFrequencies.count)
        var state = EqualizerState.flat
        state.apply(try XCTUnwrap(EqualizerPreset.all.first { $0.name == "Bass Boost" }))
        state.setPreamp(-2)
        AudioPlaybackEngine.configure(eq, with: state)

        XCTAssertEqual(eq.bands.first?.filterType, .lowShelf)
        XCTAssertEqual(eq.bands.last?.filterType, .highShelf)
        XCTAssertEqual(eq.bands[4].filterType, .parametric)
        XCTAssertEqual(eq.bands.map(\.frequency), EqualizerState.bandFrequencies)
        XCTAssertEqual(eq.bands.map(\.gain), state.gains)
        XCTAssertEqual(eq.globalGain, -2)
        XCTAssertFalse(eq.bypass)

        state.isEnabled = false
        AudioPlaybackEngine.configure(eq, with: state)
        XCTAssertTrue(eq.bypass)
    }

    func testControllerTogglesPanelsExclusivelyAndForwardsEqualizerChanges() {
        let equalizer = EqualizerSettings(defaults: nil)
        let controller = MusicOverlayController(equalizer: equalizer)

        controller.toggleLyrics()
        XCTAssertTrue(controller.isLyricsPresented)
        controller.toggleEqualizer()
        XCTAssertTrue(controller.isEqualizerPresented)
        XCTAssertFalse(controller.isLyricsPresented, "only one center panel at a time")
        controller.toggleLyrics()
        XCTAssertFalse(controller.isEqualizerPresented)

        XCTAssertFalse(controller.equalizerAffectsCurrentTrack, "demo tracks have no audio")
        equalizer.apply(EqualizerPreset.all[1])
        XCTAssertEqual(equalizer.state.presetName, "Bass Boost")
    }
}
