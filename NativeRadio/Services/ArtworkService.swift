import AppKit
import AVFoundation
import Foundation

/// What to look up artwork for. `key` identifies the album, so every track on an album shares one image.
struct ArtworkRequest: Hashable, Sendable {
    let key: String
    let artist: String
    let album: String?
    let title: String?
    let fileURL: URL?
    /// Set once the album was matched online. The cover can then be fetched directly, with no search.
    var releaseGroupID: String? = nil

    var hasKnownArtist: Bool {
        let name = TextMatching.normalize(artist)
        return !name.isEmpty && name != "unknown artist"
    }

    /// An artist photo request, not an album cover. `album` is nil for these.
    var isArtistPhoto: Bool { album == nil && title == nil }
}

enum ArtworkSource: Hashable {
    case track(MusicTrack)
    case result(MusicSearchResult)
}

protocol OnlineArtworkFetching: Sendable {
    /// Image data for the album, or nil when nothing matched. With a release-group ID the search is skipped.
    func artwork(artist: String, album: String, releaseGroupID: String?) async throws -> Data?
}

/// Cover art from MusicBrainz (to identify the release) and the Cover Art Archive (to download the image).
/// Both are free and need no key. MusicBrainz allows about one request per second per IP, which the throttle enforces.
struct MusicBrainzArtworkProvider: OnlineArtworkFetching {
    private let fetcher: HTTPFetching
    private let throttle: RequestThrottle
    private let musicBrainzBase: String
    private let coverArtBase: String
    static let maxImageBytes = 8_000_000

    init(
        fetcher: HTTPFetching = URLSessionFetcher(),
        minimumInterval: Duration = .milliseconds(1_100),
        musicBrainzBase: String = "https://musicbrainz.org",
        coverArtBase: String = "https://coverartarchive.org"
    ) {
        self.fetcher = fetcher
        self.throttle = RequestThrottle(minimumInterval: minimumInterval)
        self.musicBrainzBase = musicBrainzBase
        self.coverArtBase = coverArtBase
    }

    private struct SearchResponse: Decodable {
        struct Group: Decodable {
            struct Credit: Decodable {
                struct Artist: Decodable { let name: String? }
                let name: String?
                let artist: Artist?
            }
            let id: String
            let title: String?
            let score: Int?
            let artistCredit: [Credit]?

            private enum CodingKeys: String, CodingKey {
                case id, title, score
                case artistCredit = "artist-credit"
            }

            var artistNames: [String] {
                (artistCredit ?? []).flatMap { [$0.name, $0.artist?.name].compactMap { $0 } }
            }
        }
        let releaseGroups: [Group]

        private enum CodingKeys: String, CodingKey { case releaseGroups = "release-groups" }
    }

    func artwork(artist: String, album: String, releaseGroupID: String?) async throws -> Data? {
        if let releaseGroupID { return try await downloadFront(releaseGroup: releaseGroupID) }
        guard let groupID = try await findReleaseGroup(artist: artist, album: album) else { return nil }
        return try await downloadFront(releaseGroup: groupID)
    }

    private func findReleaseGroup(artist: String, album: String) async throws -> String? {
        let query = "releasegroup:\"\(Self.escape(album))\" AND artist:\"\(Self.escape(artist))\""
        guard let url = OnlineHTTP.url(musicBrainzBase, path: "/ws/2/release-group/", query: [
            ("query", query), ("fmt", "json"), ("limit", "6")
        ]) else { throw OnlineServiceError.invalidResponse }

        var request = URLRequest(url: url)
        request.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        await throttle.wait()
        let (data, response) = try await fetcher.fetch(request)
        try OnlineHTTP.validate(response)
        if response.statusCode == 404 { return nil }
        guard let decoded = try? JSONDecoder().decode(SearchResponse.self, from: data) else { throw OnlineServiceError.invalidResponse }

        // Take the best-scored result that really is this album by this artist; a loose match would show the wrong cover.
        return decoded.releaseGroups
            .filter { ($0.score ?? 0) >= 80 }
            .first { group in
                guard let title = group.title, TextMatching.equals(title, album) else { return false }
                return group.artistNames.contains { TextMatching.matches($0, artist) }
            }?.id
    }

    private func downloadFront(releaseGroup id: String) async throws -> Data? {
        guard let url = URL(string: "\(coverArtBase)/release-group/\(id)/front-500") else { throw OnlineServiceError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetcher.fetch(request) // redirects to the image are followed by URLSession
        try OnlineHTTP.validate(response)
        if response.statusCode == 404 { return nil }
        guard data.count <= Self.maxImageBytes else { return nil }
        return data
    }

    /// Escapes the characters that are special inside a quoted Lucene phrase.
    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

/// Artwork that is already on this Mac: embedded in the audio file, or an image file in the same folder.
enum LocalArtwork {
    static let folderImageNames: Set<String> = ["cover", "folder", "front", "album", "albumart", "artwork"]
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "heic"]
    static let maxImageBytes = 12_000_000

    static func find(for fileURL: URL) async -> Data? {
        if let embedded = await embedded(in: fileURL) { return embedded }
        return folderImage(in: fileURL.deletingLastPathComponent())
    }

    static func embedded(in url: URL) async -> Data? {
        if url.pathExtension.lowercased() == "flac", let picture = flacPicture(at: url) { return picture }

        // MP3 (ID3 APIC) and M4A (covr) expose their cover art through AVFoundation; FLAC does not.
        let items = (try? await AVURLAsset(url: url).load(.metadata)) ?? []
        for item in items {
            let id = item.identifier?.rawValue.lowercased() ?? ""
            guard item.commonKey == .commonKeyArtwork || id.hasSuffix("apic") || id.hasSuffix("covr") || id.hasSuffix("pic"),
                  let data = try? await item.load(.dataValue), data.count <= maxImageBytes, isImage(data) else { continue }
            return data
        }
        return nil
    }

    static func folderImage(in folder: URL) -> Data? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        let match = names.sorted().first { name in
            let url = URL(fileURLWithPath: name)
            return folderImageNames.contains(url.deletingPathExtension().lastPathComponent.lowercased())
                && imageExtensions.contains(url.pathExtension.lowercased())
        }
        guard let match else { return nil }
        let url = folder.appendingPathComponent(match)
        guard let data = try? Data(contentsOf: url), data.count <= maxImageBytes, isImage(data) else { return nil }
        return data
    }

    /// Reads the PICTURE metadata block of a FLAC file, preferring the front cover (type 3).
    static func flacPicture(at url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let marker = try? handle.read(upToCount: 4), marker == Data("fLaC".utf8) else { return nil }

        var best: (type: UInt32, data: Data)?
        while let header = try? handle.read(upToCount: 4), header.count == 4 {
            let isLast = header[0] & 0x80 != 0
            let blockType = header[0] & 0x7F
            let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])

            if blockType == 6, length > 32, length <= maxImageBytes + 4_096,
               let block = try? handle.read(upToCount: length), block.count == length,
               let picture = parsePicture(block), isImage(picture.data) {
                if best == nil || (picture.type == 3 && best?.type != 3) { best = picture }
            } else if let offset = try? handle.offset() {
                guard (try? handle.seek(toOffset: offset + UInt64(length))) != nil else { break }
            }
            if isLast { break }
        }
        return best?.data
    }

    static func parsePicture(_ block: Data) -> (type: UInt32, data: Data)? {
        var position = block.startIndex
        func readUInt32() -> UInt32? {
            guard position + 4 <= block.endIndex else { return nil }
            defer { position += 4 }
            return block[position..<position + 4].reduce(0) { $0 << 8 | UInt32($1) }
        }
        func skip(_ count: UInt32) -> Bool {
            guard position + Int(count) <= block.endIndex else { return false }
            position += Int(count)
            return true
        }
        guard let type = readUInt32(), let mimeLength = readUInt32(), skip(mimeLength),
              let descriptionLength = readUInt32(), skip(descriptionLength),
              readUInt32() != nil, readUInt32() != nil, readUInt32() != nil, readUInt32() != nil, // width, height, depth, colors
              let dataLength = readUInt32(), position + Int(dataLength) <= block.endIndex else { return nil }
        return (type, block.subdata(in: position..<position + Int(dataLength)))
    }

    static func isImage(_ data: Data) -> Bool {
        guard let image = NSImage(data: data) else { return false }
        return image.size.width > 0 && image.size.height > 0
    }
}

/// Artwork downloaded from the internet is kept on disk so each album is only fetched once.
actor ArtworkDiskCache {
    private let directory: URL?

    init(directory: URL?) {
        self.directory = directory
    }

    static func standard() -> ArtworkDiskCache {
        ArtworkDiskCache(directory: CacheLocations.directory("Artwork"))
    }

    func load(key: String) -> Data? {
        fileURL(key).flatMap { try? Data(contentsOf: $0) }
    }

    func store(_ data: Data, key: String) {
        guard let url = fileURL(key) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func clear() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    private func fileURL(_ key: String) -> URL? {
        guard let directory else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(String(LocalFolderMusicProvider.stableHash(key), radix: 16) + ".img")
    }
}

/// Finds and caches artwork for tracks, albums and playlists. Views fall back to the generated artwork until an image arrives.
@MainActor
final class ArtworkStore: ObservableObject {
    /// Bumps when settings change so views ask again.
    @Published private(set) var revision = 0

    var isOnlineEnabled = true
    var catalogProvider: () -> MusicCatalog = { MusicCatalog(tracks: [], albums: [], artists: [], playlists: []) }
    var extraPlaylistsProvider: () -> [MusicPlaylist] = { [] }

    private let online: OnlineArtworkFetching?
    private let artistImages: OnlineArtistImageFetching?
    private let diskCache: ArtworkDiskCache
    private let memory = NSCache<NSString, NSImage>()
    // Background work returns Data? (Sendable); the NSImage is built on the main actor after awaiting,
    // so NSImage never crosses the task boundary (NSImage is not Sendable under Swift 6).
    private var inFlight: [String: Task<Data?, Never>] = [:]
    private var misses: Set<String> = []

    init(
        online: OnlineArtworkFetching? = nil,
        artistImages: OnlineArtistImageFetching? = nil,
        diskCache: ArtworkDiskCache = ArtworkDiskCache(directory: nil)
    ) {
        self.online = online
        self.artistImages = artistImages
        self.diskCache = diskCache
        memory.countLimit = 200
        memory.totalCostLimit = 64 * 1024 * 1024
    }

    /// Forget "not found" results and tell views to look again (after a setting or catalog change).
    func refresh() {
        misses.removeAll()
        revision += 1
    }

    func clearCache() {
        memory.removeAllObjects()
        misses.removeAll()
        Task { await diskCache.clear() }
        revision += 1
    }

    // MARK: Requests

    func request(for source: ArtworkSource) -> ArtworkRequest? {
        switch source {
        case .track(let track):
            return request(for: track)
        case .result(let result):
            let catalog = catalogProvider()
            switch result {
            case .track(let track):
                return request(for: track)
            case .album(let album):
                return firstTrack(ids: album.trackIDs, in: catalog).flatMap(request(for:))
            case .artist(let artist):
                return request(forArtist: artist)
            case .playlist(let playlist):
                let known = (catalog.playlists + extraPlaylistsProvider()).first { $0.id == playlist.id } ?? playlist
                return firstTrack(ids: known.trackIDs, in: catalog).flatMap(request(for:))
            }
        }
    }

    private func firstTrack(ids: [String], in catalog: MusicCatalog) -> MusicTrack? {
        let byID = Dictionary(catalog.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.lazy.compactMap { byID[$0] }.first
    }

    /// Only tracks backed by a real file get artwork lookups.
    ///
    /// The cover belongs to the album, not to the song, so it is looked up with the album's artist (which is the same
    /// for every song, unlike the track artist, which changes with featured guests) and shared by the whole album.
    private func request(for track: MusicTrack) -> ArtworkRequest? {
        guard let fileURL = track.playbackURL else { return nil }
        let album = catalogProvider().albums.first { $0.id == track.albumID }
        let artist = album?.artistName ?? track.artistName
        let key = album.map { "album:" + $0.id } ?? TextMatching.normalize(track.artistName) + "|" + TextMatching.normalize(track.albumTitle)
        return ArtworkRequest(
            key: key, artist: artist, album: album?.title ?? track.albumTitle, title: track.title, fileURL: fileURL,
            releaseGroupID: album?.musicBrainzID
        )
    }

    /// Artist pages show a photo of the artist, looked up by name, not one of their album covers.
    /// Local track images and the folder are not used: they are album art, not a portrait.
    private func request(forArtist artist: MusicArtist) -> ArtworkRequest? {
        let name = TextMatching.normalize(artist.name)
        guard !name.isEmpty, name != "unknown artist", name != "various artists" else { return nil }
        return ArtworkRequest(key: "artist:" + name, artist: artist.name, album: nil, title: nil, fileURL: nil)
    }

    // MARK: Loading

    func image(for request: ArtworkRequest) async -> NSImage? {
        if let cached = memory.object(forKey: request.key as NSString) { return cached }
        if misses.contains(request.key) { return nil }
        if let running = inFlight[request.key] {
            let data = await running.value
            return data.flatMap { NSImage(data: $0) }
        }

        let task = Task { [online, artistImages, diskCache, isOnlineEnabled] () -> Data? in
            // Local artwork first, but only for covers: an artist portrait never comes from a track's embedded image.
            if !request.isArtistPhoto, let fileURL = request.fileURL,
               let data = await LocalArtwork.find(for: fileURL), LocalArtwork.isImage(data) {
                return data
            }
            if let data = await diskCache.load(key: request.key), LocalArtwork.isImage(data) { return data }
            guard isOnlineEnabled, request.hasKnownArtist else { return nil }

            let data: Data?
            if request.isArtistPhoto {
                data = try? await artistImages?.image(forArtist: request.artist)
            } else if let album = request.album, !album.isEmpty || request.releaseGroupID != nil {
                data = try? await online?.artwork(artist: request.artist, album: album, releaseGroupID: request.releaseGroupID)
            } else {
                data = nil
            }
            guard let data, LocalArtwork.isImage(data) else { return nil }
            await diskCache.store(data, key: request.key)
            return data
        }
        inFlight[request.key] = task
        let data = await task.value
        inFlight[request.key] = nil

        if let data, let image = NSImage(data: data) {
            memory.setObject(image, forKey: request.key as NSString, cost: Self.memoryCost(of: image))
            return image
        } else {
            misses.insert(request.key)
            return nil
        }
    }

    private static func memoryCost(of image: NSImage) -> Int {
        image.representations.reduce(0) { total, representation in
            guard representation.pixelsWide > 0, representation.pixelsHigh > 0 else { return total }
            let (pixels, pixelOverflow) = representation.pixelsWide.multipliedReportingOverflow(by: representation.pixelsHigh)
            let (bytes, byteOverflow) = pixels.multipliedReportingOverflow(by: 4)
            guard !pixelOverflow, !byteOverflow, total <= Int.max - bytes else { return Int.max }
            return total + bytes
        }
    }
}
