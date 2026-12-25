import Foundation

/// Opt-out switches for features that send artist, album and title text to third-party servers.
@MainActor
final class OnlineServicesSettings: ObservableObject {
    private enum Keys {
        static let lyrics = "online.lyricsEnabled"
        static let artwork = "online.artworkEnabled"
        static let albums = "online.albumMatchingEnabled"
        static let contact = "online.contact"
        static let fanartKey = "online.fanartKey"
    }

    private let defaults: UserDefaults?
    var onChange: (() -> Void)?

    @Published private(set) var isLyricsEnabled: Bool {
        didSet {
            guard oldValue != isLyricsEnabled else { return }
            defaults?.set(isLyricsEnabled, forKey: Keys.lyrics)
            onChange?()
        }
    }

    @Published private(set) var isArtworkEnabled: Bool {
        didSet {
            guard oldValue != isArtworkEnabled else { return }
            defaults?.set(isArtworkEnabled, forKey: Keys.artwork)
            onChange?()
        }
    }

    @Published private(set) var isAlbumMatchingEnabled: Bool {
        didSet {
            guard oldValue != isAlbumMatchingEnabled else { return }
            defaults?.set(isAlbumMatchingEnabled, forKey: Keys.albums)
            onChange?()
        }
    }

    /// Email or URL sent to the online services so they can contact whoever runs this copy. Empty = the neutral default.
    @Published private(set) var contact: String {
        didSet {
            guard oldValue != contact else { return }
            defaults?.set(contact, forKey: Keys.contact)
            AppIdentity.contact = contact
            onChange?()
        }
    }

    /// Optional free fanart.tv personal API key. When set, artist photos come from fanart.tv first. Empty = disabled.
    @Published private(set) var fanartKey: String {
        didSet {
            guard oldValue != fanartKey else { return }
            defaults?.set(fanartKey, forKey: Keys.fanartKey)
            AppIdentity.fanartKey = fanartKey
            onChange?()
        }
    }

    /// All are on by default. Pass `defaults: nil` for an in-memory instance.
    init(defaults: UserDefaults? = .standard, lyricsEnabled: Bool = true, artworkEnabled: Bool = true, albumMatchingEnabled: Bool = true) {
        self.defaults = defaults
        isLyricsEnabled = defaults?.object(forKey: Keys.lyrics) as? Bool ?? lyricsEnabled
        isArtworkEnabled = defaults?.object(forKey: Keys.artwork) as? Bool ?? artworkEnabled
        isAlbumMatchingEnabled = defaults?.object(forKey: Keys.albums) as? Bool ?? albumMatchingEnabled
        contact = defaults?.string(forKey: Keys.contact) ?? ""
        fanartKey = defaults?.string(forKey: Keys.fanartKey) ?? ""
        AppIdentity.contact = contact // apply the saved values on launch
        AppIdentity.fanartKey = fanartKey
    }

    func setLyricsEnabled(_ enabled: Bool) { isLyricsEnabled = enabled }
    func setArtworkEnabled(_ enabled: Bool) { isArtworkEnabled = enabled }
    func setAlbumMatchingEnabled(_ enabled: Bool) { isAlbumMatchingEnabled = enabled }
    func setContact(_ value: String) { contact = value.trimmingCharacters(in: .whitespacesAndNewlines) }
    func setFanartKey(_ value: String) { fanartKey = value.trimmingCharacters(in: .whitespacesAndNewlines) }
}
