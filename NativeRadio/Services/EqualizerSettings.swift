import Foundation

/// Holds the equalizer state and saves it. Pass `defaults: nil` for an in-memory instance (tests, previews).
@MainActor
final class EqualizerSettings: ObservableObject {
    private static let key = "equalizer.state"

    private let defaults: UserDefaults?
    /// Called after every change so the audio engine can follow.
    var onChange: ((EqualizerState) -> Void)?

    @Published private(set) var state: EqualizerState {
        didSet {
            guard oldValue != state else { return }
            persist()
            onChange?(state)
        }
    }

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode(EqualizerState.self, from: data) {
            state = stored
        } else {
            state = .flat
        }
    }

    func setEnabled(_ isEnabled: Bool) { state.isEnabled = isEnabled }
    func setGain(_ value: Float, forBand band: Int) { state.setGain(value, forBand: band) }
    func setPreamp(_ value: Float) { state.setPreamp(value) }
    func apply(_ preset: EqualizerPreset) { state.apply(preset) }

    /// Back to flat, keeping the on/off choice.
    func reset() {
        let wasEnabled = state.isEnabled
        state.reset()
        state.isEnabled = wasEnabled
    }

    private func persist() {
        guard let defaults, let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
