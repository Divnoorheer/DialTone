import Foundation

enum BrowseCategory: String, CaseIterable, Codable, Equatable, Hashable {
    case songs
    case albums
    case artists
    case genres
    case playlists
    case likedSongs

    var title: String {
        self == .likedSongs ? "Liked Songs" : rawValue.capitalized
    }

    var destination: BrowseDestination {
        switch self {
        case .songs: return .songs
        case .albums: return .albums
        case .artists: return .artists
        case .genres: return .genres
        case .playlists: return .playlists
        case .likedSongs: return .library
        }
    }
}

enum BrowseDestination: String, CaseIterable, Codable, Equatable, Hashable {
    case home
    case songs
    case albums
    case artists
    case genres
    case playlists
    case library
    case search
    case playlistDetail

    var title: String {
        switch self {
        case .home: return "Home"
        case .songs: return "Songs"
        case .albums: return "Albums"
        case .artists: return "Artists"
        case .genres: return "Genres"
        case .playlists: return "Playlists"
        case .library: return "Liked Songs"
        case .search: return "Search"
        case .playlistDetail: return "Playlist"
        }
    }

    var category: BrowseCategory? {
        switch self {
        case .songs: return .songs
        case .albums: return .albums
        case .artists: return .artists
        case .genres: return .genres
        case .playlists: return .playlists
        case .library: return .likedSongs
        default: return nil
        }
    }
}

struct MusicTrack: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let title: String
    let artistID: String
    let artistName: String
    let albumID: String
    let albumTitle: String
    let genre: String
    let duration: TimeInterval
    let accentHex: String
    let artworkSeed: Int
    /// Audio to play for this track. Nil for catalog-only tracks.
    var playbackURL: URL? = nil
}

struct MusicAlbum: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let title: String
    let artistID: String
    let artistName: String
    let trackIDs: [String]
    let releaseYear: Int
    let accentHex: String
    let artworkSeed: Int
    /// False when the files had no album tag and the folder name was used instead.
    var isTagged: Bool = true
    /// MusicBrainz release-group ID once the album has been matched online. Also used to fetch its cover.
    var musicBrainzID: String? = nil
}

struct MusicArtist: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let name: String
    let genre: String
    let accentHex: String
    let artworkSeed: Int
}

/// A genre as the files describe it. Built from the songs' genre tags, so there is no separate list to keep in step.
struct MusicGenre: Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let trackIDs: [String]
    let accentHex: String
    let artworkSeed: Int
}

struct MusicPlaylist: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let name: String
    let description: String
    let trackIDs: [String]
    let accentHex: String
    let artworkSeed: Int
    /// True for playlists the user made, which can be renamed, edited and deleted.
    var isUserCreated: Bool = false
    /// A cover image the user chose, if any. Shown instead of the generated artwork.
    var coverImagePath: String? = nil
}

enum MusicSearchResult: Identifiable, Equatable, Hashable {
    case playlist(MusicPlaylist)
    case album(MusicAlbum)
    case artist(MusicArtist)
    case track(MusicTrack)

    var id: String {
        switch self {
        case .playlist(let playlist): return "playlist:\(playlist.id)"
        case .album(let album): return "album:\(album.id)"
        case .artist(let artist): return "artist:\(artist.id)"
        case .track(let track): return "track:\(track.id)"
        }
    }

    var title: String {
        switch self {
        case .playlist(let playlist): return playlist.name
        case .album(let album): return album.title
        case .artist(let artist): return artist.name
        case .track(let track): return track.title
        }
    }

    var subtitle: String {
        switch self {
        case .playlist(let playlist): return playlist.description
        case .album(let album): return album.artistName
        case .artist(let artist): return artist.genre
        case .track(let track): return "\(track.artistName) · \(track.albumTitle)"
        }
    }

    var artworkSeed: Int {
        switch self {
        case .playlist(let playlist): return playlist.artworkSeed
        case .album(let album): return album.artworkSeed
        case .artist(let artist): return artist.artworkSeed
        case .track(let track): return track.artworkSeed
        }
    }

    var accentHex: String {
        switch self {
        case .playlist(let playlist): return playlist.accentHex
        case .album(let album): return album.accentHex
        case .artist(let artist): return artist.accentHex
        case .track(let track): return track.accentHex
        }
    }
}

struct MusicNavigationState: Equatable {
    private(set) var destination: BrowseDestination = .home
    private(set) var selectedPlaylist: MusicPlaylist?

    var isHome: Bool { destination == .home }

    mutating func navigate(to destination: BrowseDestination) {
        self.destination = destination
        if destination != .playlistDetail {
            selectedPlaylist = nil
        }
    }

    mutating func openPlaylist(_ playlist: MusicPlaylist) {
        selectedPlaylist = playlist
        destination = .playlistDetail
    }

    mutating func returnHome() {
        destination = .home
        selectedPlaylist = nil
    }
}

struct MusicCatalog: Equatable {
    let tracks: [MusicTrack]
    let albums: [MusicAlbum]
    let artists: [MusicArtist]
    let playlists: [MusicPlaylist]
    /// Human-readable remark from loading, for example files that were skipped. Nil for a clean load.
    var scanNote: String? = nil

    init(
        tracks: [MusicTrack],
        albums: [MusicAlbum],
        artists: [MusicArtist],
        playlists: [MusicPlaylist],
        scanNote: String? = nil
    ) {
        self.tracks = tracks
        self.albums = albums
        self.artists = artists
        self.playlists = playlists
        self.scanNote = scanNote
    }

    static let mock = MusicCatalog(
        tracks: MockMusicData.tracks,
        albums: MockMusicData.albums,
        artists: MockMusicData.artists,
        playlists: MockMusicData.playlists
    )

    /// Genres with at least one song, biggest first. Spellings that differ only in case or punctuation are one genre.
    var genres: [MusicGenre] {
        var order: [String] = []
        var members: [String: [String]] = [:]
        var names: [String: [String]] = [:]
        for track in tracks {
            let key = TextMatching.normalize(track.genre)
            guard !key.isEmpty else { continue }
            if members[key] == nil { order.append(key) }
            members[key, default: []].append(track.id)
            names[key, default: []].append(track.genre.trimmingCharacters(in: .whitespaces))
        }
        // Deep royal tones. White text sits on these, so each is dark and saturated rather than pale.
        let palette = ["#2B1B6B", "#1A237E", "#4A148C", "#7B123E", "#0D47A1", "#1B5E20", "#6B4E0E", "#7A1F1F"]
        return order.compactMap { key -> MusicGenre? in
            guard let ids = members[key], let name = names[key]?.first else { return nil }
            let hash = LocalFolderMusicProvider.stableHash("genre:" + key)
            return MusicGenre(
                id: "genre-" + String(hash, radix: 16), name: name, trackIDs: ids,
                accentHex: palette[Int(hash % UInt64(palette.count))], artworkSeed: Int(hash % 997) + 300
            )
        }
        .sorted { ($0.trackIDs.count, $1.name) > ($1.trackIDs.count, $0.name) }
    }

    /// Artists in alphabetical order, the way people look for them.
    var artistsAlphabetical: [MusicArtist] {
        artists.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var allSearchResults: [MusicSearchResult] {
        playlists.map(MusicSearchResult.playlist)
            + albums.map(MusicSearchResult.album)
            + artists.map(MusicSearchResult.artist)
            + tracks.map(MusicSearchResult.track)
    }

    func search(_ query: String) -> [MusicSearchResult] {
        search(query: query)
    }

    func search(query: String) -> [MusicSearchResult] {
        let normalizedQuery = Self.normalizedSearchText(query)
        guard !normalizedQuery.isEmpty else { return allSearchResults }
        let compactQuery = Self.compactSearchText(normalizedQuery)
        let queryWords = normalizedQuery.split(separator: " ").map(String.init)

        return allSearchResults.filter { result in
            let searchableText: String
            switch result {
            case .playlist(let playlist):
                searchableText = [playlist.name, playlist.description].joined(separator: " ")
            case .album(let album):
                searchableText = [album.title, album.artistName].joined(separator: " ")
            case .artist(let artist):
                searchableText = [artist.name, artist.genre].joined(separator: " ")
            case .track(let track):
                searchableText = [track.title, track.artistName, track.albumTitle, track.genre].joined(separator: " ")
            }

            let normalizedText = Self.normalizedSearchText(searchableText)
            let compactText = Self.compactSearchText(normalizedText)
            return queryWords.allSatisfy { word in
                normalizedText.contains(word) || compactText.contains(Self.compactSearchText(word))
            } || compactText.contains(compactQuery)
        }
    }

    func filteredResults(for query: String) -> [MusicSearchResult] {
        search(query: query)
    }

    static func normalizedSearchText(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .lowercased()
    }

    private static func compactSearchText(_ value: String) -> String {
        value.filter { !$0.isWhitespace }
    }
}

/// One time-stamped lyric line. `time` is the offset in seconds from the start of the track.
struct LyricLine: Codable, Equatable, Hashable {
    let time: TimeInterval
    let text: String
}

/// Source of synced lyrics. The mock implementation is local; a real provider can supply LRC-style lines later.
protocol LyricsProviding {
    func lyrics(for track: MusicTrack) -> [LyricLine]
}

enum LyricsTimeline {
    /// Index of the line being sung at `time`, or nil before the first line starts.
    static func currentIndex(at time: TimeInterval, in lines: [LyricLine]) -> Int? {
        var current: Int?
        for (index, line) in lines.enumerated() {
            if line.time <= time { current = index } else { break }
        }
        return current
    }
}

/// Direction is +1 when moving down the category list and -1 when moving up. `id` makes repeats observable.
struct CategoryTransition: Equatable {
    var id: Int
    var direction: Int
}
