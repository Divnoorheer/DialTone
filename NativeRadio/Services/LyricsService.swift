import Foundation

struct LyricsLookup: Hashable, Sendable {
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval

    init(title: String, artist: String, album: String, duration: TimeInterval) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
    }

    init(track: MusicTrack) {
        self.init(title: track.title, artist: track.artistName, album: track.albumTitle, duration: track.duration)
    }

    /// Stable across launches, used for the disk cache.
    var cacheKey: String {
        let text = [artist, title, album].map { TextMatching.normalize($0) }.joined(separator: "|") + "|\(Int(duration.rounded()))"
        return String(LocalFolderMusicProvider.stableHash(text), radix: 16)
    }
}

enum LyricsLookupResult: Equatable, Sendable {
    case found(LyricsContent)
    case instrumental
    case notFound
}

protocol OnlineLyricsFetching: Sendable {
    func lookup(_ lookup: LyricsLookup) async throws -> LyricsLookupResult
}

/// Lyrics from LRCLIB (https://lrclib.net), a free community database that provides time-synced lyrics.
/// It needs no API key; it asks clients to identify themselves and to stay under about 90 requests a minute.
struct LRCLIBLyricsProvider: OnlineLyricsFetching {
    static let baseURL = "https://lrclib.net"

    private let fetcher: HTTPFetching
    private let throttle: RequestThrottle

    init(fetcher: HTTPFetching = URLSessionFetcher(), minimumInterval: Duration = .milliseconds(400)) {
        self.fetcher = fetcher
        self.throttle = RequestThrottle(minimumInterval: minimumInterval)
    }

    private struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    func lookup(_ lookup: LyricsLookup) async throws -> LyricsLookupResult {
        // 1. Exact signature. LRCLIB only matches when the duration is within about 2 seconds.
        var query = [("track_name", lookup.title), ("artist_name", lookup.artist)]
        if !lookup.album.isEmpty { query.append(("album_name", lookup.album)) }
        if lookup.duration >= 1 { query.append(("duration", String(Int(lookup.duration.rounded())))) }
        if let record: Record = try await fetch(path: "/api/get", query: query) {
            let result = Self.result(from: record)
            if result != .notFound { return result }
        }

        // 2. Keyword search, keeping only records that agree on title, artist and length.
        let search: [Record] = try await fetch(
            path: "/api/search", query: [("track_name", lookup.title), ("artist_name", lookup.artist)]
        ) ?? []
        let candidates = search.filter { record in
            guard let title = record.trackName, TextMatching.equals(title, lookup.title) else { return false }
            if let artist = record.artistName, !TextMatching.matches(artist, lookup.artist) { return false }
            guard let duration = record.duration, lookup.duration >= 1 else { return true }
            return abs(duration - lookup.duration) <= 3
        }
        let ranked = candidates.sorted { a, b in
            let aSynced = !(a.syncedLyrics ?? "").isEmpty, bSynced = !(b.syncedLyrics ?? "").isEmpty
            if aSynced != bSynced { return aSynced }
            return abs((a.duration ?? 0) - lookup.duration) < abs((b.duration ?? 0) - lookup.duration)
        }
        for record in ranked {
            let result = Self.result(from: record)
            if result != .notFound { return result }
        }
        return .notFound
    }

    private func fetch<T: Decodable>(path: String, query: [(String, String)]) async throws -> T? {
        guard let url = OnlineHTTP.url(Self.baseURL, path: path, query: query) else { throw OnlineServiceError.invalidResponse }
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

    private static func result(from record: Record) -> LyricsLookupResult {
        if record.instrumental == true { return .instrumental }
        if let synced = record.syncedLyrics {
            let lines = LRCParser.parse(synced)
            if !lines.isEmpty { return .found(LyricsContent(lines: lines, isSynced: true, source: "LRCLIB")) }
        }
        if let plain = record.plainLyrics {
            let lines = LRCParser.plainLines(plain)
            if !lines.isEmpty { return .found(LyricsContent(lines: lines, isSynced: false, source: "LRCLIB")) }
        }
        return .notFound
    }
}

/// Lyrics found online are kept on disk so each track is only looked up once.
final class LyricsCache: @unchecked Sendable {
    private let directory: URL?

    init(directory: URL?) {
        self.directory = directory
    }

    static func standard() -> LyricsCache {
        LyricsCache(directory: CacheLocations.directory("Lyrics"))
    }

    func load(_ lookup: LyricsLookup) -> LyricsContent? {
        guard let url = fileURL(for: lookup), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LyricsContent.self, from: data)
    }

    func store(_ content: LyricsContent, for lookup: LyricsLookup) {
        guard let url = fileURL(for: lookup), let data = try? JSONEncoder().encode(content) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func clear() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    private func fileURL(for lookup: LyricsLookup) -> URL? {
        guard let directory else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(lookup.cacheKey + ".json")
    }
}

enum CacheLocations {
    static func directory(_ name: String) -> URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let identifier = Bundle.main.bundleIdentifier ?? "NativeRadio"
        return base.appendingPathComponent(identifier, isDirectory: true).appendingPathComponent(name, isDirectory: true)
    }
}

/// Lyrics stored next to a local file (`Song.flac` -> `Song.lrc`). Works offline and takes priority over online lookups.
enum SidecarLyrics {
    static func load(for audioURL: URL) -> LyricsContent? {
        let lrc = audioURL.deletingPathExtension().appendingPathExtension("lrc")
        guard let text = readText(lrc) else { return nil }
        let synced = LRCParser.parse(text)
        if !synced.isEmpty { return LyricsContent(lines: synced, isSynced: true, source: "Local .lrc file") }
        let plain = LRCParser.plainLines(text)
        return plain.isEmpty ? nil : LyricsContent(lines: plain, isSynced: false, source: "Local .lrc file")
    }

    private static func readText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), data.count < 1_000_000 else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }
}
