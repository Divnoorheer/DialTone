import Foundation

/// App volume and mute, saved between launches. Pass `defaults: nil` for an in-memory instance (tests, previews).
///
/// The slider position (`level`) is linear, but loudness is perceived roughly logarithmically, so the audio gain is the
/// square of the level. That makes the lower half of the slider useful instead of squeezing every change into the top.
@MainActor
final class VolumeSettings: ObservableObject {
    private enum Keys {
        static let level = "volume.level"
        static let muted = "volume.muted"
    }

    static let step: Float = 0.05

    private let defaults: UserDefaults?
    /// Called with the new audio gain whenever level or mute changes.
    var onChange: ((Float) -> Void)?

    @Published private(set) var level: Float {
        didSet {
            guard oldValue != level else { return }
            defaults?.set(level, forKey: Keys.level)
            onChange?(effectiveGain)
        }
    }

    @Published private(set) var isMuted: Bool {
        didSet {
            guard oldValue != isMuted else { return }
            defaults?.set(isMuted, forKey: Keys.muted)
            onChange?(effectiveGain)
        }
    }

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        let stored = defaults?.object(forKey: Keys.level) as? Float
        level = Self.clamp(stored ?? 0.8)
        isMuted = defaults?.bool(forKey: Keys.muted) ?? false
    }

    /// 0 when muted or at the bottom of the slider, otherwise `level` squared.
    var effectiveGain: Float {
        isMuted ? 0 : level * level
    }

    /// What the speaker icon should show.
    var isSilent: Bool { isMuted || level == 0 }

    /// Setting a level while muted unmutes, as dragging the slider means "I want to hear it".
    func setLevel(_ value: Float) {
        level = Self.clamp(value)
        if level > 0 { isMuted = false }
    }

    func toggleMute() {
        if level == 0 {
            // Unmuting from zero would stay silent, so go back to a normal listening level.
            level = 0.5
            isMuted = false
        } else {
            isMuted.toggle()
        }
    }

    func nudge(by delta: Float) {
        setLevel((level / Self.step).rounded() * Self.step + delta)
    }

    private static func clamp(_ value: Float) -> Float {
        guard value.isFinite else { return 0.8 }
        return min(max(value, 0), 1)
    }
}
