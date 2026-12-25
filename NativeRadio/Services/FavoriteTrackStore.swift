import Foundation

/// Stores liked track IDs on this device. Pass `defaults: nil` for an in-memory store.
@MainActor
final class FavoriteTrackStore {
    private static let key = "favoriteTrackIDs.v1"

    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
    }

    var trackIDs: Set<String> {
        Set(defaults?.stringArray(forKey: Self.key) ?? [])
    }

    func save(_ trackIDs: Set<String>) {
        defaults?.set(trackIDs.sorted(), forKey: Self.key)
    }
}
