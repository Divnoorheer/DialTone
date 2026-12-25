import Foundation

/// The user's choice of music provider, persisted in `UserDefaults`.
/// `onChange` runs after a change has been applied and stored, so listeners always read the new values.
@MainActor
final class MusicSourceSettings: ObservableObject {
    private enum Keys {
        static let kind = "musicSource.kind"
        static let folderPath = "musicSource.localFolderPath"
    }

    private let defaults: UserDefaults
    var onChange: (() -> Void)?

    @Published private(set) var selectedKind: MusicProviderKind {
        didSet {
            guard oldValue != selectedKind else { return }
            defaults.set(selectedKind.rawValue, forKey: Keys.kind)
            onChange?()
        }
    }

    @Published private(set) var localFolderURL: URL? {
        didSet {
            guard oldValue != localFolderURL else { return }
            if let localFolderURL {
                defaults.set(localFolderURL.path, forKey: Keys.folderPath)
            } else {
                defaults.removeObject(forKey: Keys.folderPath)
            }
            onChange?()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.string(forKey: Keys.kind).flatMap(MusicProviderKind.init(rawValue:))
        if let stored, stored.isAvailable {
            selectedKind = stored
        } else {
            selectedKind = .localFolder
        }
        localFolderURL = defaults.string(forKey: Keys.folderPath).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Ignores providers that are not available yet.
    func select(_ kind: MusicProviderKind) {
        guard kind.isAvailable else { return }
        selectedKind = kind
    }

    func setLocalFolder(_ url: URL?) {
        localFolderURL = url
    }

    /// Nil when the selection cannot produce a catalog yet (for example, no folder has been chosen).
    func makeProvider() -> MusicProvider? {
        switch selectedKind {
        case .localFolder:
            return localFolderURL.map { LocalFolderMusicProvider(folderURL: $0) }
        case .iTunes, .youtubeMusic, .spotify, .appleMusic:
            return nil
        }
    }
}
