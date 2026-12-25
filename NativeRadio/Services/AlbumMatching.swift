import Foundation

/// What MusicBrainz says an album really is.
struct AlbumIdentity: Codable, Equatable, Sendable {
    /// MusicBrainz release-group ID. Every edition of an album (CD, vinyl, deluxe, regional) shares one.
    let releaseGroupID: String
    let title: String
    /// The album artist: one name for a normal album, "Various Artists" for a compilation or soundtrack.
    let artist: String
    let isCompilation: Bool
}

/// An album as found on disk, described by what the matcher needs: its title and the titles of some songs.
struct AlbumMatchRequest: Sendable, Equatable {
    let albumTitle: String
    let trackTitles: [String]
}

protocol OnlineAlbumMatching: Sendable {
    /// The album that most of `trackTitles` belong to, or nil when MusicBrainz does not agree on one.
    func identify(_ request: AlbumMatchRequest) async throws -> AlbumIdentity?
}

/// Pairs local albums with MusicBrainz release groups by song title and album title, never by track artist.
/// A song's artist credit changes with featured guests, but the release group it appears on does not.
struct MusicBrainzAlbumMatcher: OnlineAlbumMatching {
    static let baseURL = "https://musicbrainz.org"
    /// How many songs of an album are looked up. More songs make a wrong match less likely but cost more requests.
    static let sampleSize = 3

    private let fetcher: HTTPFetching
    private let throttle: RequestThrottle
    private let baseURL: String

    init(fetcher: HTTPFetching = URLSessionFetcher(), minimumInterval: Duration = .milliseconds(1_100), baseURL: String = MusicBrainzAlbumMatcher.baseURL) {
        self.fetcher = fetcher
        self.throttle = RequestThrottle(minimumInterval: minimumInterval)
        self.baseURL = baseURL
    }

    // MARK: Response shapes (checked against live MusicBrainz responses)

    private struct RecordingSearch: Decodable {
        struct Recording: Decodable {
            struct Release: Decodable {
                struct Group: Decodable {
                    let id: String
                    let title: String?
                    let primaryType: String?
                    let secondaryTypes: [String]?
                    private enum CodingKeys: String, CodingKey {
                        case id, title
                        case primaryType = "primary-type"
                        case secondaryTypes = "secondary-types"
                    }
                }
                let title: String?
                let releaseGroup: Group?
                private enum CodingKeys: String, CodingKey {
                    case title
                    case releaseGroup = "release-group"
                }
            }
            let title: String?
            let score: Int?
            let releases: [Release]?
        }
        let recordings: [Recording]
    }

    private struct ReleaseGroupLookup: Decodable {
        struct Credit: Decodable {
            let name: String?
            let joinphrase: String?
            let artist: Artist?
            struct Artist: Decodable { let name: String? }
        }
        let title: String?
        let primaryType: String?
        let secondaryTypes: [String]?
        let artistCredit: [Credit]?
        private enum CodingKeys: String, CodingKey {
            case title
            case primaryType = "primary-type"
            case secondaryTypes = "secondary-types"
            case artistCredit = "artist-credit"
        }

        var artistName: String {
            (artistCredit ?? []).map { ($0.name ?? $0.artist?.name ?? "") + ($0.joinphrase ?? "") }.joined().trimmingCharacters(in: .whitespaces)
        }
    }

    func identify(_ request: AlbumMatchRequest) async throws -> AlbumIdentity? {
        let samples = Self.pickSamples(from: request.trackTitles)
        guard !samples.isEmpty, !TextMatching.normalize(request.albumTitle).isEmpty else { return nil }

        // Each sampled song votes once for every release group it appears on that has this album's title.
        var votes: [String: Int] = [:]
        var firstSeen: [String: Int] = [:]
        for song in samples {
            for groupID in try await releaseGroups(ofSong: song, onAlbum: request.albumTitle) {
                if firstSeen[groupID] == nil { firstSeen[groupID] = firstSeen.count }
                votes[groupID, default: 0] += 1
            }
        }

        // One sampled song is enough for a small album, but a larger one must have at least two songs agreeing.
        let needed = samples.count >= 2 ? 2 : 1
        guard let winner = votes.filter({ $0.value >= needed }).max(by: {
            ($0.value, -(firstSeen[$0.key] ?? 0)) < ($1.value, -(firstSeen[$1.key] ?? 0))
        }) else { return nil }

        return try await describe(releaseGroup: winner.key)
    }

    /// Longest titles first: they are the least likely to match unrelated songs. Short ones like "Home" match too much.
    static func pickSamples(from titles: [String]) -> [String] {
        var seen = Set<String>()
        let unique = titles.filter { seen.insert(TextMatching.normalize($0)).inserted && !TextMatching.normalize($0).isEmpty }
        return Array(unique.sorted { $0.count > $1.count }.prefix(sampleSize))
    }

    private func releaseGroups(ofSong song: String, onAlbum album: String) async throws -> Set<String> {
        let query = "recording:\"\(MusicBrainzArtworkProvider.escape(song))\" AND release:\"\(MusicBrainzArtworkProvider.escape(album))\""
        guard let url = OnlineHTTP.url(baseURL, path: "/ws/2/recording", query: [("query", query), ("fmt", "json"), ("limit", "10")]) else {
            throw OnlineServiceError.invalidResponse
        }
        guard let search: RecordingSearch = try await fetch(url) else { return [] }

        var found = Set<String>()
        for recording in search.recordings where (recording.score ?? 0) >= 80 {
            // "Misirlou (single version)" is the song "Misirlou"; "Interview / Misirlou" is something else.
            guard let title = recording.title, TextMatching.equals(title, song) else { continue }
            for release in recording.releases ?? [] {
                guard let group = release.releaseGroup, group.primaryType == "Album" || group.primaryType == "EP" else { continue }
                if TextMatching.matches(group.title ?? release.title ?? "", album) { found.insert(group.id) }
            }
        }
        return found
    }

    private func describe(releaseGroup id: String) async throws -> AlbumIdentity? {
        guard let url = OnlineHTTP.url(baseURL, path: "/ws/2/release-group/\(id)", query: [("inc", "artist-credits"), ("fmt", "json")]) else {
            throw OnlineServiceError.invalidResponse
        }
        guard let group: ReleaseGroupLookup = try await fetch(url), let title = group.title, !title.isEmpty else { return nil }
        let types = group.secondaryTypes ?? []
        let isCompilation = types.contains("Compilation") || types.contains("Soundtrack") && group.artistName.lowercased() == "various artists"
        let artist = group.artistName.isEmpty ? "Unknown Artist" : group.artistName
        return AlbumIdentity(releaseGroupID: id, title: title, artist: artist, isCompilation: isCompilation || artist.lowercased() == "various artists")
    }

    private func fetch<T: Decodable>(_ url: URL) async throws -> T? {
        var request = URLRequest(url: url)
        request.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        await throttle.wait()
        let (data, response) = try await fetcher.fetch(request)
        try OnlineHTTP.validate(response)
        if response.statusCode == 404 { return nil }
        guard let decoded = try? JSONDecoder().decode(T.self, from: data) else { throw OnlineServiceError.invalidResponse }
        return decoded
    }
}

/// Remembers which albums have been matched so each is only looked up once. A miss is remembered too, for a while,
/// so albums MusicBrainz does not know are not asked about again every launch.
final class AlbumMatchCache: @unchecked Sendable {
    private struct Entry: Codable {
        let identity: AlbumIdentity?
        let date: Date
    }

    private let fileURL: URL?
    private let lock = NSLock()
    private var entries: [String: Entry]
    private let missLifetime: TimeInterval

    init(fileURL: URL?, missLifetime: TimeInterval = 14 * 24 * 3600) {
        self.fileURL = fileURL
        self.missLifetime = missLifetime
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let stored = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = stored
        } else {
            entries = [:]
        }
    }

    static func standard() -> AlbumMatchCache {
        let directory = CacheLocations.directory("Albums")
        if let directory { try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        return AlbumMatchCache(fileURL: directory?.appendingPathComponent("matches.json"))
    }

    /// Identifies an album by its title and song titles, so a changed folder name does not lose the match.
    static func key(for request: AlbumMatchRequest) -> String {
        let songs = request.trackTitles.map(TextMatching.normalize).sorted().joined(separator: "|")
        return String(LocalFolderMusicProvider.stableHash(TextMatching.normalize(request.albumTitle) + "||" + songs), radix: 16)
    }

    enum Lookup: Equatable {
        case unknown
        case matched(AlbumIdentity)
        case noMatch
    }

    func lookup(_ key: String, now: Date = Date()) -> Lookup {
        lock.lock(); defer { lock.unlock() }
        guard let entry = entries[key] else { return .unknown }
        if let identity = entry.identity { return .matched(identity) }
        return now.timeIntervalSince(entry.date) < missLifetime ? .noMatch : .unknown
    }

    func store(_ identity: AlbumIdentity?, for key: String, now: Date = Date()) {
        lock.lock()
        entries[key] = Entry(identity: identity, date: now)
        let snapshot = entries
        lock.unlock()
        if let fileURL, let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: fileURL, options: .atomic) }
    }

    func clear() {
        lock.lock(); entries = [:]; lock.unlock()
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }
}

/// Applies what MusicBrainz said: albums that resolved to the same release group are merged, and take its title and artist.
enum AlbumRefiner {
    static func refine(_ catalog: MusicCatalog, identities: [String: AlbumIdentity]) -> MusicCatalog {
        guard !identities.isEmpty else { return catalog }

        // Albums sharing a release group become one. Albums with no identity are left exactly as they were.
        var mergedOrder: [String] = []
        var members: [String: [MusicAlbum]] = [:]
        for album in catalog.albums {
            let key = identities[album.id].map { "rg:" + $0.releaseGroupID } ?? "local:" + album.id
            if members[key] == nil { mergedOrder.append(key) }
            members[key, default: []].append(album)
        }

        var albums: [MusicAlbum] = []
        var replacement: [String: (id: String, title: String)] = [:]
        for key in mergedOrder {
            guard let group = members[key], let first = group.first else { continue }
            guard let identity = identities[first.id] else {
                albums.append(first)
                continue
            }
            let newID = "local-album-" + String(LocalFolderMusicProvider.stableHash("rg:" + identity.releaseGroupID), radix: 16)
            let hash = LocalFolderMusicProvider.stableHash(newID)
            for old in group { replacement[old.id] = (newID, identity.title) }
            albums.append(MusicAlbum(
                id: newID, title: identity.title,
                artistID: "local-artist-" + String(LocalFolderMusicProvider.stableHash(identity.artist.lowercased()), radix: 16),
                artistName: identity.artist, trackIDs: group.flatMap(\.trackIDs), releaseYear: first.releaseYear,
                accentHex: first.accentHex, artworkSeed: Int(hash % 997) + 100, isTagged: true, musicBrainzID: identity.releaseGroupID
            ))
        }

        let tracks = catalog.tracks.map { track -> MusicTrack in
            guard let change = replacement[track.albumID] else { return track }
            var updated = track
            updated = MusicTrack(
                id: track.id, title: track.title, artistID: track.artistID, artistName: track.artistName,
                albumID: change.id, albumTitle: change.title, genre: track.genre, duration: track.duration,
                accentHex: track.accentHex, artworkSeed: track.artworkSeed, playbackURL: track.playbackURL
            )
            return updated
        }
        return MusicCatalog(tracks: tracks, albums: albums, artists: catalog.artists, playlists: catalog.playlists, scanNote: catalog.scanNote)
    }
}
