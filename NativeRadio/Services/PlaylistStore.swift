import Foundation

/// The user's own playlists, saved in `UserDefaults`. Pass `defaults: nil` for an in-memory store (tests, previews).
@MainActor
final class PlaylistStore: ObservableObject {
    private static let key = "userPlaylists.v1"

    private let defaults: UserDefaults?

    @Published private(set) var playlists: [UserPlaylist] {
        didSet { persist() }
    }

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode([UserPlaylist].self, from: data) {
            playlists = stored
        } else {
            playlists = []
        }
    }

    struct M3UPlaylistImport {
        let name: String
        let trackIDs: [String]
        let skippedEntryCount: Int
    }

    enum M3UPlaylistFileError: LocalizedError, Equatable {
        case invalidUTF8
        case noTrackEntries
        case noLibraryMatches

        var errorDescription: String? {
            switch self {
            case .invalidUTF8: return "This playlist is not valid UTF-8 text."
            case .noTrackEntries: return "This playlist does not contain any track paths."
            case .noLibraryMatches: return "None of the playlist tracks are in the selected music folder."
            }
        }
    }

    enum M3UPlaylistFile {
        static func read(from url: URL, tracks: [MusicTrack]) throws -> M3UPlaylistImport {
            let data = try Data(contentsOf: url)
            guard let contents = String(data: data, encoding: .utf8) else {
                throw M3UPlaylistFileError.invalidUTF8
            }
            return try parse(contents, playlistURL: url, tracks: tracks)
        }

        static func parse(_ contents: String, playlistURL: URL, tracks: [MusicTrack]) throws -> M3UPlaylistImport {
            var text = contents
            if text.hasPrefix("\u{feff}") {
                text.removeFirst()
            }

            let tracksByPath = Dictionary(
                tracks.compactMap { track in
                    track.playbackURL.map { ($0.standardizedFileURL.path, track.id) }
                },
                uniquingKeysWith: { first, _ in first }
            )
            var trackIDs: [String] = []
            var seenIDs = Set<String>()
            var entryCount = 0
            var skippedEntryCount = 0

            for line in text.components(separatedBy: .newlines) {
                let entry = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !entry.isEmpty, !entry.hasPrefix("#") else { continue }
                entryCount += 1
                guard let fileURL = fileURL(for: entry, playlistURL: playlistURL),
                      let trackID = tracksByPath[fileURL.standardizedFileURL.path] else {
                    skippedEntryCount += 1
                    continue
                }
                if seenIDs.insert(trackID).inserted {
                    trackIDs.append(trackID)
                }
            }

            guard entryCount > 0 else { throw M3UPlaylistFileError.noTrackEntries }
            guard !trackIDs.isEmpty else { throw M3UPlaylistFileError.noLibraryMatches }

            return M3UPlaylistImport(
                name: playlistURL.deletingPathExtension().lastPathComponent,
                trackIDs: trackIDs,
                skippedEntryCount: skippedEntryCount
            )
        }

        static func write(tracks: [MusicTrack], to url: URL) throws {
            var lines = ["#EXTM3U"]
            for track in tracks {
                guard let fileURL = track.playbackURL, fileURL.isFileURL else { continue }
                let title = "\(track.artistName) - \(track.title)"
                    .replacingOccurrences(of: "\r", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
                lines.append("#EXTINF:\(Int(track.duration.rounded())),\(title)")
                lines.append(fileURL.standardizedFileURL.path)
            }
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        }

        private static func fileURL(for entry: String, playlistURL: URL) -> URL? {
            if let url = URL(string: entry), url.isFileURL, url.scheme != nil {
                return url.standardizedFileURL
            }
            guard !entry.contains("://") else { return nil }
            return URL(
                fileURLWithPath: entry,
                relativeTo: playlistURL.deletingLastPathComponent()
            ).standardizedFileURL
        }
    }

    func playlist(withID id: String) -> UserPlaylist? {
        playlists.first { $0.id == id }
    }

    @discardableResult
    func create(name: String, trackIDs: [String] = []) throws -> UserPlaylist {
        let cleaned = try validatedName(name, excluding: nil)
        let playlist = UserPlaylist(id: "user-" + UUID().uuidString.lowercased(), name: cleaned, trackIDs: Self.unique(trackIDs), createdAt: Date())
        playlists.append(playlist)
        return playlist
    }

    func rename(id: String, to name: String) throws {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { throw PlaylistError.notFound }
        playlists[index].name = try validatedName(name, excluding: id)
    }

    func delete(id: String) {
        playlists.removeAll { $0.id == id }
    }

    /// Adds tracks that are not already in the playlist and returns how many were added.
    @discardableResult
    func add(trackIDs: [String], to id: String) throws -> Int {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { throw PlaylistError.notFound }
        let existing = Set(playlists[index].trackIDs)
        let additions = Self.unique(trackIDs).filter { !existing.contains($0) }
        guard !additions.isEmpty else { return 0 }
        playlists[index].trackIDs.append(contentsOf: additions)
        return additions.count
    }

    /// Sets (or with nil, clears) the playlist's custom cover image path.
    func setCoverImagePath(_ path: String?, for id: String) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].coverImagePath = path
    }

    func remove(trackID: String, from id: String) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].trackIDs.removeAll { $0 == trackID }
    }

    /// Moves a track within a playlist (used for reordering).
    func move(trackID: String, in id: String, by offset: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == id }),
              let from = playlists[index].trackIDs.firstIndex(of: trackID) else { return }
        let to = min(max(from + offset, 0), playlists[index].trackIDs.count - 1)
        guard to != from else { return }
        let item = playlists[index].trackIDs.remove(at: from)
        playlists[index].trackIDs.insert(item, at: to)
    }

    private func validatedName(_ name: String, excluding id: String?) throws -> String {
        let cleaned = name.split(whereSeparator: { $0.isNewline }).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { throw PlaylistError.emptyName }
        guard cleaned.count <= PlaylistError.maxNameLength else { throw PlaylistError.nameTooLong }
        let isTaken = playlists.contains { $0.id != id && $0.name.compare(cleaned, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        guard !isTaken else { throw PlaylistError.duplicateName }
        return cleaned
    }

    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    private func persist() {
        guard let defaults, let data = try? JSONEncoder().encode(playlists) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
