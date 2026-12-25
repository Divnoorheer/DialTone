import Foundation

/// Thread-safe holder for a mutable string, so background providers can read a setting that the UI may change.
private final class StringBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String
    init(_ value: String) { self.value = value }
    var string: String {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

enum AppIdentity {
    static let appVersion = "Dialtone/1.0"
    /// A neutral default so a copy handed to someone else does not carry the previous owner's address.
    static let defaultContact = "https://github.com/your-name/dialtone"

    private static let box = StringBox(defaultContact)
    private static let fanartBox = StringBox("")

    /// The contact shown to LRCLIB / MusicBrainz / Wikimedia. Set at launch from the saved setting and when it changes.
    static var contact: String {
        get { box.string }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            box.string = trimmed.isEmpty ? defaultContact : trimmed
        }
    }

    /// The user's fanart.tv personal API key, or empty when none is set. Read by the artist-image provider per request.
    static var fanartKey: String {
        get { fanartBox.string }
        set { fanartBox.string = newValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Sent with every online request. The services ask clients to identify themselves with an app name, a version,
    /// and a way to reach the maintainer, so the contact part is whatever the user set in Settings.
    static var userAgent: String { "\(appVersion) (\(contact))" }
}

enum OnlineServiceError: LocalizedError, Equatable {
    case rateLimited(retryAfter: TimeInterval?)
    case http(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .rateLimited: return "The online service is busy. Try again in a moment."
        case .http(let status): return "The online service returned an error (\(status))."
        case .invalidResponse: return "The online service sent a response that could not be read."
        }
    }
}

protocol HTTPFetching: Sendable {
    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionFetcher: HTTPFetching {
    private let session: URLSession

    init(timeout: TimeInterval = 15) {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout * 2
        // Each provider sets the User-Agent per request (so a changed contact takes effect at once); no stale session header.
        session = URLSession(configuration: configuration)
    }

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw OnlineServiceError.invalidResponse }
        return (data, http)
    }
}

/// Spaces requests out so a service's rate limit is respected even when many tracks load at once.
actor RequestThrottle {
    private let minimumInterval: Duration
    private var nextSlot = ContinuousClock.now

    init(minimumInterval: Duration) {
        self.minimumInterval = minimumInterval
    }

    func wait() async {
        let now = ContinuousClock.now
        let slot = max(nextSlot, now)
        nextSlot = slot + minimumInterval
        if slot > now { try? await Task.sleep(until: slot, clock: .continuous) }
    }
}

enum OnlineHTTP {
    /// Throws `rateLimited` for 429/503 (with the server's `Retry-After`) and `http` for other failures.
    /// 404 is returned to the caller because it means "not found" for these services.
    static func validate(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200..<300, 404:
            return
        case 429, 503:
            let retry = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            throw OnlineServiceError.rateLimited(retryAfter: retry)
        default:
            throw OnlineServiceError.http(response.statusCode)
        }
    }

    static func url(_ base: String, path: String, query: [(String, String)]) -> URL? {
        var components = URLComponents(string: base + path)
        if !query.isEmpty { components?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        return components?.url
    }
}

/// Lower-cases and strips punctuation, accents and bracketed suffixes so "Song (Remastered 2011)" matches "song".
enum TextMatching {
    static func normalize(_ value: String) -> String {
        var text = value.lowercased()
        text = text.replacingOccurrences(of: #"[\(\[][^\)\]]*[\)\]]"#, with: " ", options: .regularExpression)
        text = text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
        let kept = text.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// True when the two names are the same after normalising. Use for titles and albums, where "Other Song" is not "Song".
    static func equals(_ a: String, _ b: String) -> Bool {
        let x = normalize(a), y = normalize(b)
        return !x.isEmpty && x == y
    }

    /// True when the two names are equal after normalising, or one contains the other as whole words.
    /// Use for artists, where "The Band" and "Band" are the same act.
    static func matches(_ a: String, _ b: String) -> Bool {
        let x = normalize(a), y = normalize(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        return " \(x) ".contains(" \(y) ") || " \(y) ".contains(" \(x) ")
    }
}
