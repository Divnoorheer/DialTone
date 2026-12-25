import Foundation

/// A ten-band graphic equalizer setting. Gains are in decibels.
struct EqualizerState: Codable, Equatable {
    static let bandFrequencies: [Float] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    static let bandLabels = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    static let gainRange: ClosedRange<Float> = -12...12

    var isEnabled = true
    private(set) var gains = [Float](repeating: 0, count: EqualizerState.bandFrequencies.count)
    private(set) var preamp: Float = 0
    /// Name of the matching preset, or nil when the bands were adjusted by hand.
    private(set) var presetName: String? = "Flat"

    static let flat = EqualizerState()

    mutating func setGain(_ value: Float, forBand band: Int) {
        guard gains.indices.contains(band) else { return }
        gains[band] = Self.clamp(value)
        presetName = EqualizerPreset.all.first { $0.gains == gains }?.name
    }

    mutating func setPreamp(_ value: Float) {
        preamp = Self.clamp(value)
    }

    mutating func apply(_ preset: EqualizerPreset) {
        gains = preset.gains.map(Self.clamp)
        presetName = preset.name
    }

    mutating func reset() {
        self = .flat
    }

    private static func clamp(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return min(max(value, gainRange.lowerBound), gainRange.upperBound)
    }
}

struct EqualizerPreset: Identifiable, Equatable {
    let name: String
    /// One gain per band in `EqualizerState.bandFrequencies`.
    let gains: [Float]
    var id: String { name }

    static let all: [EqualizerPreset] = [
        EqualizerPreset(name: "Flat", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EqualizerPreset(name: "Bass Boost", gains: [6, 5, 4, 2, 1, 0, 0, 0, 0, 0]),
        EqualizerPreset(name: "Treble Boost", gains: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        EqualizerPreset(name: "Vocal", gains: [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1]),
        EqualizerPreset(name: "Rock", gains: [5, 4, 2, -1, -2, -1, 2, 4, 5, 5]),
        EqualizerPreset(name: "Pop", gains: [-1, 2, 4, 4, 2, 0, -1, -1, -1, -1]),
        EqualizerPreset(name: "Jazz", gains: [3, 2, 1, 2, -2, -2, 0, 1, 2, 3]),
        EqualizerPreset(name: "Classical", gains: [4, 3, 2, 2, -1, -1, 0, 2, 3, 4]),
        EqualizerPreset(name: "Electronic", gains: [5, 4, 1, 0, -2, 2, 1, 1, 4, 5])
    ]
}
