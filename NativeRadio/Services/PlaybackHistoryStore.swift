import Combine
import Foundation

@MainActor
final class PlaybackHistoryStore: ObservableObject {
    private static let storageKey = "playbackHistoryTrackIDs.v1"
    private let defaults: UserDefaults?

    @Published private(set) var trackIDs: [String]

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        self.trackIDs = defaults?.stringArray(forKey: Self.storageKey) ?? []
    }

    func record(trackID: String) {
        guard !trackID.isEmpty, trackIDs.first != trackID else { return }
        trackIDs.removeAll { $0 == trackID }
        trackIDs.insert(trackID, at: 0)
        if trackIDs.count > 100 {
            trackIDs = Array(trackIDs.prefix(100))
        }
        persist()
    }

    func clear() {
        guard !trackIDs.isEmpty else { return }
        trackIDs = []
        persist()
    }

    private func persist() {
        defaults?.set(trackIDs, forKey: Self.storageKey)
    }
}
