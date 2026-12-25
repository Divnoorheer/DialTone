import Foundation

/// Where the app gets its music from. Only `available` kinds can be selected in Settings.
enum MusicProviderKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case localFolder
    case iTunes
    case youtubeMusic
    case spotify
    case appleMusic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .localFolder: return "Local Music Folder"
        case .iTunes: return "iTunes Store Previews"
        case .youtubeMusic: return "YouTube Music"
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        }
    }

    var summary: String {
        switch self {
        case .localFolder: return "Play audio files from a folder on this Mac: MP3, M4A/AAC, ALAC, FLAC, WAV, AIFF, CAF and more. OGG, Opus and WMA are not supported by macOS."
        case .iTunes: return "Search the iTunes Store and play 30-second previews."
        case .youtubeMusic: return "Search and play through YouTube's official API and embedded player."
        case .spotify: return "Browse and search your Spotify library with your own app credentials."
        case .appleMusic: return "Full playback and playlists through MusicKit and your subscription."
        }
    }

    var isAvailable: Bool {
        self == .localFolder
    }

    var unavailableReason: String? {
        isAvailable ? nil : "Coming soon"
    }
}

/// A source of catalog data. Implementations load their content asynchronously so remote providers fit the same shape.
protocol MusicProvider: Sendable {
    var kind: MusicProviderKind { get }
    func loadCatalog() async throws -> MusicCatalog
}

/// Used when a provider has no lyrics source.
struct EmptyLyricsProvider: LyricsProviding {
    func lyrics(for track: MusicTrack) -> [LyricLine] { [] }
}

enum MusicSourceState: Equatable {
    case ready
    case loading
    case failed(String)
}
