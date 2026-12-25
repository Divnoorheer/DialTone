import Foundation

/// The album-related facts about one scanned track.
struct AlbumCandidate: Sendable, Equatable {
    var album: String
    /// The file's album-artist tag, if it has one. Unlike the track artist this is the same on every song of an album.
    var albumArtist: String?
    /// The file says it belongs to a compilation (ID3 TCMP, iTunes cpil, Vorbis COMPILATION).
    var isCompilation: Bool
    var trackArtist: String
    var folder: URL
}

/// Decides which scanned tracks belong to the same album.
///
/// Tracks used to be grouped by track artist plus album title, so a song with a featured artist, or any compilation,
/// was split into a different album from the rest. The album title is what identifies an album; the artist is only
/// used to tell two different albums with the same name apart.
enum AlbumGrouping {
    /// Returns groups of indices into `items`, in order of first appearance.
    static func group(_ items: [AlbumCandidate]) -> [[Int]] {
        // Albums are only ever compared with others of the same name.
        var byTitle: [String: [Int]] = [:]
        var titleOrder: [String] = []
        for (index, item) in items.enumerated() {
            let key = TextMatching.normalize(item.album)
            if byTitle[key] == nil { titleOrder.append(key) }
            byTitle[key, default: []].append(index)
        }

        var result: [[Int]] = []
        for title in titleOrder {
            result.append(contentsOf: split(indices: byTitle[title] ?? [], items: items))
        }
        return result.sorted { ($0.first ?? 0) < ($1.first ?? 0) }
    }

    /// Splits tracks that share an album title into albums, using the evidence that two tracks belong together.
    private static func split(indices: [Int], items: [AlbumCandidate]) -> [[Int]] {
        var parent = Dictionary(uniqueKeysWithValues: indices.map { ($0, $0) })
        // Album-artist tags seen in each set. Two sets with different tags are different albums and never merge.
        var tags: [Int: Set<String>] = [:]
        for index in indices {
            if let tag = effectiveAlbumArtist(items[index]) { tags[index] = [tag] }
        }

        func root(_ index: Int) -> Int {
            var current = index
            while parent[current] != current { current = parent[current]! }
            var walker = index
            while parent[walker] != current {
                let next = parent[walker]!
                parent[walker] = current
                walker = next
            }
            return current
        }

        func union(_ a: Int, _ b: Int) {
            let rootA = root(a), rootB = root(b)
            guard rootA != rootB else { return }
            let merged = (tags[rootA] ?? []).union(tags[rootB] ?? [])
            guard merged.count <= 1 else { return } // two different album artists: two different albums
            parent[rootB] = rootA
            tags[rootA] = merged
        }

        for (offset, a) in indices.enumerated() {
            for b in indices[(offset + 1)...] where belongTogether(items[a], items[b]) {
                union(a, b)
            }
        }

        var groups: [Int: [Int]] = [:]
        var order: [Int] = []
        for index in indices {
            let key = root(index)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(index)
        }
        return order.compactMap { groups[$0] }
    }

    private static func belongTogether(_ a: AlbumCandidate, _ b: AlbumCandidate) -> Bool {
        let tagA = effectiveAlbumArtist(a), tagB = effectiveAlbumArtist(b)
        if let tagA, let tagB { return tagA == tagB }

        // At least one has no album-artist tag, so use the folders and the track artists.
        if sameFolder(a.folder, b.folder) { return true }
        if areDiscFolders(a.folder, b.folder) { return true }
        return !primaryArtists(of: a.trackArtist).isDisjoint(with: primaryArtists(of: b.trackArtist))
    }

    /// The album artist, normalised, with compilations all counting as "various artists".
    private static func effectiveAlbumArtist(_ item: AlbumCandidate) -> String? {
        if item.isCompilation { return "various artists" }
        guard let tag = item.albumArtist else { return nil }
        let normalized = TextMatching.normalize(tag)
        if variousArtistsNames.contains(normalized) { return "various artists" }
        return normalized.isEmpty ? nil : normalized
    }

    /// Spellings taggers use for "no single artist".
    static let variousArtistsNames: Set<String> = ["various artists", "various", "va", "v a", "varios artistas", "divers"]

    private static func sameFolder(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.path == b.standardizedFileURL.path
    }

    /// "Album/CD1" and "Album/CD2" hold one album.
    private static func areDiscFolders(_ a: URL, _ b: URL) -> Bool {
        guard a.deletingLastPathComponent().standardizedFileURL.path == b.deletingLastPathComponent().standardizedFileURL.path else { return false }
        return isDiscFolderName(a.lastPathComponent) && isDiscFolderName(b.lastPathComponent)
    }

    static func isDiscFolderName(_ name: String) -> Bool {
        name.range(of: #"^(cd|disc|disk|vol(ume)?)[ ._-]*\d+\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: Artists

    /// "Daft Punk feat. Pharrell Williams & Nile Rodgers" -> {"daft punk", "pharrell williams", "nile rodgers"}.
    static func primaryArtists(of credit: String) -> Set<String> {
        var text = credit
        for separator in [" feat. ", " feat ", " featuring ", " ft. ", " ft ", " with ", " & ", " and ", " x ", " vs. ", " vs ", ", ", "; ", " / "] {
            text = text.replacingOccurrences(of: separator, with: "\u{1F}", options: .caseInsensitive)
        }
        let names = text.split(separator: "\u{1F}").map { TextMatching.normalize(String($0)) }
        return Set(names.filter { !$0.isEmpty && $0 != "unknown artist" })
    }

    /// The act a credit is billed under: "Daft Punk feat. Pharrell Williams & Nile Rodgers" is by "Daft Punk".
    /// Only "featuring"-style words split here, so "Simon & Garfunkel" stays one act.
    static func leadArtist(of credit: String) -> String {
        // "Yung Lean (feat. Future)": drop bracketed asides before looking for "feat.".
        var text = credit.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        for separator in [" feat. ", " feat ", " featuring ", " ft. ", " ft ", " with "] {
            if let range = text.range(of: separator, options: .caseInsensitive) { text = String(text[..<range.lowerBound]) }
        }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? credit : trimmed
    }

    /// What to show as the album's artist: the album-artist tag if the files have one, otherwise the artist that
    /// appears on most of the songs (the main act, even when some songs add featured guests), otherwise "Various Artists".
    static func displayArtist(for items: [AlbumCandidate]) -> String {
        guard !items.isEmpty else { return "Unknown Artist" }
        if items.contains(where: { $0.isCompilation }) { return "Various Artists" }

        let tags = items.compactMap { $0.albumArtist?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let tag = mostCommon(tags) {
            return variousArtistsNames.contains(TextMatching.normalize(tag)) ? "Various Artists" : tag
        }

        // Count on how many songs each artist appears.
        var songsWithArtist: [String: Int] = [:]
        var spelling: [String: [String]] = [:]
        for item in items {
            for name in Set(splitCredit(item.trackArtist).map(TextMatching.normalize)).filter({ !$0.isEmpty && $0 != "unknown artist" }) {
                songsWithArtist[name, default: 0] += 1
            }
            for written in splitCredit(item.trackArtist) { spelling[TextMatching.normalize(written), default: []].append(written) }
        }
        if let main = songsWithArtist.max(by: { $0.value < $1.value }) {
            // Most songs are by this artist (a guest on one track does not change whose album it is).
            if Double(main.value) / Double(items.count) > 0.5, let written = spelling[main.key].flatMap(mostCommon) {
                return written
            }
        }
        let known = items.map(\.trackArtist).filter { TextMatching.normalize($0) != "unknown artist" }
        return known.isEmpty ? "Unknown Artist" : "Various Artists"
    }

    private static func splitCredit(_ credit: String) -> [String] {
        var text = credit
        for separator in [" feat. ", " feat ", " featuring ", " ft. ", " ft ", " with ", " & ", " and ", " x ", " vs. ", " vs ", ", ", "; ", " / "] {
            text = text.replacingOccurrences(of: separator, with: "\u{1F}", options: .caseInsensitive)
        }
        return text.split(separator: "\u{1F}").map { String($0).trimmingCharacters(in: .whitespaces) }
    }

    private static func mostCommon(_ values: [String]) -> String? {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for value in values {
            if counts[value] == nil { order.append(value) }
            counts[value, default: 0] += 1
        }
        return order.max { (counts[$0] ?? 0) < (counts[$1] ?? 0) }
    }
}
