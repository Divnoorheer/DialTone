import Foundation

/// Lyrics for one track. `isSynced` is false for plain text lyrics, where line times carry no meaning.
struct LyricsContent: Codable, Equatable {
    var lines: [LyricLine]
    var isSynced: Bool
    /// Where the lyrics came from, shown under the lyrics ("LRCLIB", "Local .lrc file", "Demo").
    var source: String
}

enum LyricsState: Equatable {
    case idle
    case loading
    case loaded(LyricsContent)
    case unavailable(String)
}

/// Reads LRC files (`[mm:ss.xx] text`), including several timestamps per line, `[offset:]` tags,
/// and enhanced word timestamps (`<mm:ss.xx>`), which are dropped.
enum LRCParser {
    static func parse(_ text: String) -> [LyricLine] {
        var offset: TimeInterval = 0
        var lines: [(time: TimeInterval, order: Int, text: String)] = []
        var order = 0

        for rawLine in text.components(separatedBy: .newlines) {
            var rest = Substring(rawLine.trimmingCharacters(in: .whitespaces))
            var times: [TimeInterval] = []

            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = String(rest[rest.index(after: rest.startIndex)..<close])
                rest = rest[rest.index(after: close)...]
                if let time = timestamp(tag) {
                    times.append(time)
                } else if tag.lowercased().hasPrefix("offset:"),
                          let milliseconds = Double(tag.dropFirst("offset:".count).trimmingCharacters(in: .whitespaces)) {
                    offset = milliseconds / 1000
                }
            }

            let content = stripWordTimestamps(String(rest)).trimmingCharacters(in: .whitespaces)
            guard !times.isEmpty, !content.isEmpty else { continue }
            for time in times {
                lines.append((max(0, time - offset), order, content))
                order += 1
            }
        }

        return lines
            .sorted { ($0.time, $0.order) < ($1.time, $1.order) }
            .map { LyricLine(time: $0.time, text: $0.text) }
    }

    /// Plain lyrics: one entry per non-empty line. Times are all zero because the text is not synced.
    static func plainLines(_ text: String) -> [LyricLine] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { LyricLine(time: 0, text: $0) }
    }

    /// "01:23.45", "1:23", "00:01:23.450" -> seconds. Returns nil for tags such as "ar:Artist".
    static func timestamp(_ tag: String) -> TimeInterval? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var total: TimeInterval = 0
        for (index, part) in parts.enumerated() {
            let isLast = index == parts.count - 1
            guard let value = isLast ? Double(part) : Double(Int(part) ?? -1), value >= 0,
                  part.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
            total = total * 60 + value
        }
        return total
    }

    private static func stripWordTimestamps(_ text: String) -> String {
        guard text.contains("<") else { return text }
        return text.replacingOccurrences(of: #"<\d+:\d+(?:[.:]\d+)?>"#, with: "", options: .regularExpression)
    }
}

/// A playlist the user created. Tracks are stored by ID and resolved against whichever catalog is loaded.
struct UserPlaylist: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var trackIDs: [String]
    let createdAt: Date
    /// Path to a cover image the user picked, if any.
    var coverImagePath: String? = nil
}

enum PlaylistError: LocalizedError, Equatable {
    case emptyName
    case nameTooLong
    case duplicateName
    case notFound

    static let maxNameLength = 60

    var errorDescription: String? {
        switch self {
        case .emptyName: return "Give the playlist a name."
        case .nameTooLong: return "Playlist names can be up to \(Self.maxNameLength) characters."
        case .duplicateName: return "You already have a playlist with that name."
        case .notFound: return "That playlist no longer exists."
        }
    }
}
