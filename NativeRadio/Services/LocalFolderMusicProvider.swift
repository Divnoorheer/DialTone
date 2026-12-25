import AVFoundation
import Foundation

enum LocalFolderError: LocalizedError {
    case folderMissing(String)

    var errorDescription: String? {
        switch self {
        case .folderMissing(let path): return "The folder \"\(path)\" could not be found. Choose another folder in Settings."
        }
    }
}

/// Builds a catalog from the audio files in a folder (searched recursively).
/// Title, artist and album come from file metadata and fall back to the file and folder names.
struct LocalFolderMusicProvider: MusicProvider {
    let folderURL: URL
    var kind: MusicProviderKind { .localFolder }

    /// Formats macOS can decode (checked against real files). A file is only added if it also opens successfully.
    static let audioExtensions: Set<String> = [
        "mp3", "mp2", "m4a", "m4b", "aac", "wav", "wave", "aif", "aiff", "aifc", "caf", "flac", "ac3"
    ]
    /// Common formats macOS cannot decode. They are counted and reported instead of silently ignored.
    static let unsupportedExtensions: Set<String> = [
        "ogg", "oga", "opus", "wma", "ape", "wv", "mka", "mpc", "tta", "dsf", "dff"
    ]
    private static let palette = ["#8D7BFF", "#FFB86B", "#F16D8A", "#69D4B2", "#EFA9FF", "#6BC4FF", "#FF8F6B", "#C3E86B"]
    private static let maxConcurrentReads = 8

    struct RawTrack {
        let url: URL
        let title: String
        let artist: String
        let album: String
        let albumArtist: String?
        let isCompilation: Bool
        let hasAlbumTag: Bool
        let genre: String
        let duration: TimeInterval
    }

    struct ScanResult {
        var supported: [URL] = []
        var unsupported: [URL] = []
    }

    func loadCatalog() async throws -> MusicCatalog {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folderURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw LocalFolderError.folderMissing(folderURL.path)
        }

        let scan = Self.scan(folder: folderURL)
        let results = try await Self.readTracks(at: scan.supported)

        let raw = results.compactMap { $0 }
        let unreadable = results.count - raw.count
        var catalog = Self.makeCatalog(from: raw, root: folderURL)
        catalog.scanNote = Self.scanNote(unsupported: scan.unsupported, unreadable: unreadable)
        return catalog
    }

    // MARK: Scanning

    static func scan(folder: URL) -> ScanResult {
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return ScanResult() }

        var result = ScanResult()
        while let item = enumerator.nextObject() as? URL {
            let ext = item.pathExtension.lowercased()
            if audioExtensions.contains(ext) {
                result.supported.append(item)
            } else if unsupportedExtensions.contains(ext) {
                result.unsupported.append(item)
            }
        }
        let order: (URL, URL) -> Bool = { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        result.supported.sort(by: order)
        result.unsupported.sort(by: order)
        return result
    }

    static func audioFiles(in folder: URL) -> [URL] {
        scan(folder: folder).supported
    }

    static func scanNote(unsupported: [URL], unreadable: Int) -> String? {
        var parts: [String] = []
        if !unsupported.isEmpty {
            let counts = Dictionary(grouping: unsupported, by: { $0.pathExtension.lowercased() })
            let summary = counts.sorted { $0.key < $1.key }.map { ".\($0.key) ×\($0.value.count)" }.joined(separator: ", ")
            parts.append("\(unsupported.count) file\(unsupported.count == 1 ? "" : "s") skipped because macOS cannot decode them (\(summary))")
        }
        if unreadable > 0 {
            parts.append("\(unreadable) unreadable file\(unreadable == 1 ? "" : "s") skipped")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "; ") + "."
    }

    /// Reads files a few at a time. The result keeps the input order; unreadable files are nil.
    private static func readTracks(at urls: [URL]) async throws -> [RawTrack?] {
        var results = [RawTrack?](repeating: nil, count: urls.count)
        try await withThrowingTaskGroup(of: (Int, RawTrack?).self) { group in
            var next = 0
            // Keep a few reads in flight; each finished read starts the next file.
            while next < min(maxConcurrentReads, urls.count) {
                let index = next, url = urls[next]
                group.addTask { (index, await readTrack(at: url)) }
                next += 1
            }
            while let (index, track) = try await group.next() {
                results[index] = track
                try Task.checkCancellation()
                if next < urls.count {
                    let nextIndex = next, url = urls[next]
                    group.addTask { (nextIndex, await readTrack(at: url)) }
                    next += 1
                }
            }
        }
        return results
    }

    /// Metadata identifiers by tag format. FLAC/Ogg use Vorbis comments, which AVFoundation does not map to its
    /// common keys, so each format's own identifier is checked (compared lowercased).
    private static let titleIdentifiers = ["id3/tit2", "itsk/%a9nam", "vorb/title", "caaf/info-title"]
    private static let artistIdentifiers = ["id3/tpe1", "itsk/%a9art", "vorb/artist", "caaf/info-artist"]
    /// The album artist is the same on every song of an album, unlike the track artist, which changes with featured guests.
    private static let albumArtistIdentifiers = ["id3/tpe2", "itsk/aart", "vorb/albumartist", "vorb/album artist", "caaf/info-album artist"]
    private static let compilationIdentifiers = ["id3/tcmp", "itsk/cpil", "vorb/compilation"]
    private static let albumIdentifiers = ["id3/talb", "itsk/%a9alb", "vorb/album", "caaf/info-album"]
    private static let genreIdentifiers = ["id3/tcon", "itsk/%a9gen", "vorb/genre", "caaf/info-genre"]

    private static func readTrack(at url: URL) async -> RawTrack? {
        guard let duration = await readDuration(of: url) else { return nil }

        let asset = AVURLAsset(url: url)
        let items = (try? await asset.load(.metadata)) ?? []
        var values: [String: String] = [:]
        for item in items {
            guard let id = item.identifier?.rawValue.lowercased(), values[id] == nil,
                  let text = try? await item.load(.stringValue) else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            if !trimmed.isEmpty { values[id] = trimmed }
        }
        func first(_ identifiers: [String]) -> String? { identifiers.lazy.compactMap { values[$0] }.first }

        let albumArtist = first(albumArtistIdentifiers)
        let albumTag = first(albumIdentifiers)
        return RawTrack(
            url: url,
            title: first(titleIdentifiers) ?? url.deletingPathExtension().lastPathComponent,
            artist: first(artistIdentifiers) ?? albumArtist ?? "Unknown Artist",
            album: albumTag ?? url.deletingLastPathComponent().lastPathComponent,
            albumArtist: albumArtist,
            isCompilation: first(compilationIdentifiers).map(Self.isTrue) ?? false
                || albumArtist.map { AlbumGrouping.variousArtistsNames.contains(TextMatching.normalize($0)) } ?? false,
            hasAlbumTag: albumTag != nil,
            genre: first(genreIdentifiers) ?? "Local Library",
            duration: duration
        )
    }

    /// Compilation flags are written as "1", "true" or "yes" depending on the tagging program.
    static func isTrue(_ value: String) -> Bool {
        ["1", "true", "yes", "y"].contains(value.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// Length in seconds, or nil if the file cannot be decoded. Some containers (AC-3) do not report a duration,
    /// so the decoded length is used as a fallback; this is also the same decoder playback uses.
    private static func readDuration(of url: URL) async -> TimeInterval? {
        if let time = try? await AVURLAsset(url: url).load(.duration), time.seconds.isFinite, time.seconds > 0 {
            return time.seconds
        }
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return nil }
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        return seconds > 0 ? seconds : nil
    }

    // MARK: Catalog building

    static func makeCatalog(from raw: [RawTrack], root: URL) -> MusicCatalog {
        // Albums first: which scanned tracks belong together, regardless of who the track artist is.
        let candidates = raw.map {
            AlbumCandidate(
                album: $0.album, albumArtist: $0.albumArtist, isCompilation: $0.isCompilation,
                trackArtist: $0.artist, folder: $0.url.deletingLastPathComponent()
            )
        }
        let groups = AlbumGrouping.group(candidates)

        var albumIDForTrack = [Int: String]()
        var albums: [MusicAlbum] = []
        var albumTitleForTrack = [Int: String]()
        for members in groups {
            let items = members.map { candidates[$0] }
            let title = mostCommonName(members.map { raw[$0].album })
            let artist = AlbumGrouping.displayArtist(for: items)
            let anchor = members.map { raw[$0].url.deletingLastPathComponent().standardizedFileURL.path }.min() ?? ""
            let albumID = "local-album-" + hex(stableHash(TextMatching.normalize(title) + "|" + anchor))
            let hash = stableHash(albumID)
            for member in members {
                albumIDForTrack[member] = albumID
                albumTitleForTrack[member] = title
            }
            albums.append(MusicAlbum(
                id: albumID, title: title,
                artistID: "local-artist-" + hex(stableHash(artist.lowercased())), artistName: artist,
                trackIDs: members.map { "local-" + hex(stableHash(raw[$0].url.path)) },
                releaseYear: 0, accentHex: accent(for: hash), artworkSeed: seed(for: hash),
                isTagged: members.contains { raw[$0].hasAlbumTag }
            ))
        }

        var tracks: [MusicTrack] = []
        var artistOrder: [String] = []
        var artistInfo: [String: (name: String, seed: Int, accent: String)] = [:]
        for (index, item) in raw.enumerated() {
            // One artist per act, so "X feat. Y" is listed under X and not as a separate artist.
            let lead = AlbumGrouping.leadArtist(of: item.artist)
            let artistID = "local-artist-" + hex(stableHash(TextMatching.normalize(lead)))
            let albumID = albumIDForTrack[index] ?? ""
            tracks.append(MusicTrack(
                id: "local-" + hex(stableHash(item.url.path)), title: item.title, artistID: artistID, artistName: item.artist,
                albumID: albumID, albumTitle: albumTitleForTrack[index] ?? item.album, genre: item.genre, duration: item.duration,
                accentHex: accent(for: stableHash(albumID)), artworkSeed: seed(for: stableHash(item.url.path)), playbackURL: item.url
            ))
            if artistInfo[artistID] == nil {
                artistOrder.append(artistID)
                let hash = stableHash(artistID)
                artistInfo[artistID] = (lead, seed(for: hash), accent(for: hash))
            }
        }

        let artists = artistOrder.compactMap { id -> MusicArtist? in
            guard let info = artistInfo[id] else { return nil }
            return MusicArtist(id: id, name: info.name, genre: "Local Library", accentHex: info.accent, artworkSeed: info.seed)
        }

        return MusicCatalog(tracks: tracks, albums: albums, artists: artists, playlists: makePlaylists(raw: raw, tracks: tracks, root: root))
    }

    /// The spelling used most often among tracks that were grouped as one album (e.g. "Album" over "ALBUM (Deluxe)").
    private static func mostCommonName(_ names: [String]) -> String {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for name in names {
            if counts[name] == nil { order.append(name) }
            counts[name, default: 0] += 1
        }
        return order.max { (counts[$0] ?? 0) < (counts[$1] ?? 0) } ?? names.first ?? ""
    }

    /// "All Files" plus one playlist per sub-folder that holds at least two tracks.
    private static func makePlaylists(raw: [RawTrack], tracks: [MusicTrack], root: URL) -> [MusicPlaylist] {
        guard !tracks.isEmpty else { return [] }
        var playlists = [MusicPlaylist(
            id: "local-all", name: "All Files", description: "Every audio file in \(root.lastPathComponent)",
            trackIDs: tracks.map(\.id), accentHex: accent(for: stableHash("local-all")), artworkSeed: seed(for: stableHash("local-all"))
        )]

        var folderOrder: [URL] = []
        var folderTracks: [URL: [String]] = [:]
        for (item, track) in zip(raw, tracks) {
            let folder = item.url.deletingLastPathComponent()
            guard folder.standardizedFileURL != root.standardizedFileURL else { continue }
            if folderTracks[folder] == nil { folderOrder.append(folder) }
            folderTracks[folder, default: []].append(track.id)
        }

        for folder in folderOrder {
            guard let ids = folderTracks[folder], ids.count >= 2 else { continue }
            let id = "local-folder-" + hex(stableHash(folder.path))
            playlists.append(MusicPlaylist(
                id: id, name: folder.lastPathComponent, description: "Folder · \(folder.lastPathComponent)",
                trackIDs: ids, accentHex: accent(for: stableHash(id)), artworkSeed: seed(for: stableHash(id))
            ))
        }
        return playlists
    }

    // MARK: Deterministic identity (Swift's hashValue changes every launch, so favorites would be lost)

    static func stableHash(_ value: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    private static func hex(_ value: UInt64) -> String { String(value, radix: 16) }
    private static func accent(for hash: UInt64) -> String { palette[Int(hash % UInt64(palette.count))] }
    private static func seed(for hash: UInt64) -> Int { Int(hash % 997) + 100 }
}
