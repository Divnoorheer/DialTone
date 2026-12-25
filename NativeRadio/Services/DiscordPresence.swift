import Foundation

// MARK: - Settings

/// Rich Presence is off until the user turns it on, because it tells other people what they are listening to.
@MainActor
final class DiscordSettings: ObservableObject {
    private enum Keys {
        static let enabled = "discord.enabled"
        static let applicationID = "discord.applicationID"
        static let showDetails = "discord.showTrackDetails"
    }

    private let defaults: UserDefaults?
    var onChange: (() -> Void)?

    @Published private(set) var isEnabled: Bool {
        didSet { if oldValue != isEnabled { defaults?.set(isEnabled, forKey: Keys.enabled); onChange?() } }
    }

    @Published private(set) var applicationID: String {
        didSet { if oldValue != applicationID { defaults?.set(applicationID, forKey: Keys.applicationID); onChange?() } }
    }

    /// When false, Discord only shows "Listening to music" without the song or artist.
    @Published private(set) var showsTrackDetails: Bool {
        didSet { if oldValue != showsTrackDetails { defaults?.set(showsTrackDetails, forKey: Keys.showDetails); onChange?() } }
    }

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        isEnabled = defaults?.bool(forKey: Keys.enabled) ?? false
        applicationID = defaults?.string(forKey: Keys.applicationID) ?? ""
        showsTrackDetails = defaults?.object(forKey: Keys.showDetails) as? Bool ?? true
    }

    func setEnabled(_ enabled: Bool) { isEnabled = enabled }
    func setApplicationID(_ id: String) { applicationID = id.trimmingCharacters(in: .whitespacesAndNewlines) }
    func setShowsTrackDetails(_ shows: Bool) { showsTrackDetails = shows }

    /// Discord application IDs are numeric snowflakes of 17 to 20 digits.
    var validApplicationID: String? {
        let id = applicationID
        return (17...20).contains(id.count) && id.allSatisfy(\.isASCII) && id.allSatisfy(\.isNumber) ? id : nil
    }
}

enum DiscordStatus: Equatable {
    case off
    /// Turned on, but nothing is playing so there is nothing to show.
    case idle
    case waitingForDiscord
    case connected
    case failed(String)
}

enum DiscordError: LocalizedError, Equatable {
    case notRunning
    case disconnected
    case noResponse
    case rejected(String)
    case malformed

    var errorDescription: String? {
        switch self {
        case .notRunning: return "Discord does not seem to be running."
        case .disconnected: return "The connection to Discord was lost."
        case .noResponse: return "Discord did not respond."
        case .rejected(let message): return message
        case .malformed: return "Discord sent a message that could not be read."
        }
    }
}

// MARK: - Activity

/// The Rich Presence card. Built from a playback snapshot; see `make`.
struct DiscordActivity: Equatable {
    var details: String
    var state: String?
    var startMilliseconds: Int64?
    var endMilliseconds: Int64?
    var largeImage: String?
    var largeText: String?

    /// Discord requires text fields to be between 2 and 128 characters.
    static func clean(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count > 128 { value = String(value.prefix(127)) + "…" }
        while value.count < 2 { value += "\u{00A0}" }
        return value
    }

    static func albumImageAssetKey(for album: String) -> String? {
        let folded = album
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        let slug = folded
            .replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return slug.isEmpty ? nil : "album_\(slug)"
    }

    static func make(from snapshot: PlaybackSnapshot, showsDetails: Bool, now: Date) -> DiscordActivity {
        var activity: DiscordActivity
        if showsDetails {
            let artist = snapshot.artist.isEmpty ? snapshot.album : snapshot.artist
            activity = DiscordActivity(
                details: clean(snapshot.title),
                state: snapshot.isPlaying ? clean(artist) : clean("Paused · " + artist),
                largeImage: albumImageAssetKey(for: snapshot.album),
                largeText: snapshot.album.isEmpty ? nil : clean(snapshot.album)
            )
        } else {
            activity = DiscordActivity(details: clean("Listening to music"), state: snapshot.isPlaying ? nil : clean("Paused"))
        }

        // While playing, give Discord the start and end so it draws a progress bar. A paused song has no running clock.
        if snapshot.isPlaying, snapshot.duration > 0 {
            let start = Int64((now.timeIntervalSince1970 - snapshot.elapsed) * 1000)
            activity.startMilliseconds = start
            activity.endMilliseconds = start + Int64(snapshot.duration * 1000)
        }
        return activity
    }

    var json: [String: Any] {
        var result: [String: Any] = ["type": 2, "details": details] // 2 = "Listening to"
        if let state { result["state"] = state }
        var timestamps: [String: Any] = [:]
        if let startMilliseconds { timestamps["start"] = startMilliseconds }
        if let endMilliseconds { timestamps["end"] = endMilliseconds }
        if !timestamps.isEmpty { result["timestamps"] = timestamps }
        var assets: [String: String] = [:]
        if let largeImage { assets["large_image"] = largeImage }
        if let largeText { assets["large_text"] = largeText }
        if !assets.isEmpty { result["assets"] = assets }
        return result
    }
}

// MARK: - Wire format

struct DiscordFrame: Equatable, Sendable {
    enum Opcode: UInt32 { case handshake = 0, frame = 1, close = 2, ping = 3, pong = 4 }

    let opcode: UInt32
    let payload: Data

    /// Discord's IPC framing: 4-byte little-endian opcode, 4-byte little-endian length, then JSON.
    func encoded() -> Data {
        var data = Data()
        withUnsafeBytes(of: opcode.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(payload.count).littleEndian) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }

    static func make(_ opcode: Opcode, json: [String: Any]) throws -> DiscordFrame {
        DiscordFrame(opcode: opcode.rawValue, payload: try JSONSerialization.data(withJSONObject: json))
    }

    var object: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any]
    }

    static let maxPayload = 1_000_000
}

protocol DiscordTransport: AnyObject, Sendable {
    /// Opens a connection to the running Discord client.
    func connect() throws
    func write(_ data: Data) throws
    /// The next frame, or nil if none arrived within `timeout` seconds.
    func readFrame(timeout: TimeInterval) throws -> DiscordFrame?
    func close()
}

/// Frame reading and writing over any connected stream socket. `UnixSocketTransport` adds finding Discord's socket.
class FileDescriptorTransport: DiscordTransport, @unchecked Sendable {
    internal var descriptor: Int32

    /// Pass a descriptor that is already connected (tests use one end of a `socketpair`).
    init(descriptor: Int32 = -1) {
        self.descriptor = descriptor
        Self.suppressSigPipe(descriptor)
    }

    func connect() throws {
        guard descriptor >= 0 else { throw DiscordError.notRunning }
    }

    fileprivate static func suppressSigPipe(_ descriptor: Int32) {
        guard descriptor >= 0 else { return }
        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    }

    func write(_ data: Data) throws {
        guard descriptor >= 0 else { throw DiscordError.disconnected }
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw DiscordError.disconnected
                }
                offset += written
            }
        }
    }

    func readFrame(timeout: TimeInterval) throws -> DiscordFrame? {
        guard descriptor >= 0 else { throw DiscordError.disconnected }
        let deadline = Date().addingTimeInterval(timeout)
        guard let header = try readExactly(8, deadline: deadline, allowEmptyTimeout: true) else { return nil }

        let opcode = header.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        let length = header.suffix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        guard length <= UInt32(DiscordFrame.maxPayload) else { throw DiscordError.malformed }

        // A frame that has started must be read to the end, so give the body its own generous deadline.
        let body = length == 0 ? Data() : try readExactly(Int(length), deadline: Date().addingTimeInterval(3), allowEmptyTimeout: false) ?? Data()
        return DiscordFrame(opcode: opcode, payload: body)
    }

    /// Reads exactly `count` bytes. Returns nil only if nothing at all arrived before the deadline and `allowEmptyTimeout` is set.
    private func readExactly(_ count: Int, deadline: Date, allowEmptyTimeout: Bool) throws -> Data? {
        var result = Data()
        while result.count < count {
            let remaining = max(0, deadline.timeIntervalSinceNow)
            var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, Int32(min(remaining * 1000, 60_000)))
            if ready < 0 {
                if errno == EINTR { continue }
                throw DiscordError.disconnected
            }
            if ready == 0 {
                if result.isEmpty && allowEmptyTimeout { return nil }
                throw DiscordError.noResponse
            }
            var chunk = [UInt8](repeating: 0, count: count - result.count)
            let received = Darwin.read(descriptor, &chunk, chunk.count)
            if received < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                throw DiscordError.disconnected
            }
            if received == 0 { throw DiscordError.disconnected }
            result.append(contentsOf: chunk.prefix(received))
        }
        return result
    }

    func close() {
        if descriptor >= 0 {
            Darwin.close(descriptor)
            descriptor = -1
        }
    }

    deinit { close() }
}

/// Talks to Discord over its local Unix socket (`$TMPDIR/discord-ipc-0` ... `-9`), as documented for RPC over IPC.
final class UnixSocketTransport: FileDescriptorTransport, @unchecked Sendable {
    private let directories: [String]

    init(directories: [String] = UnixSocketTransport.defaultDirectories()) {
        self.directories = directories
        super.init()
    }

    /// Discord's lookup order: XDG_RUNTIME_DIR, TMPDIR, TMP, TEMP, then /tmp.
    static func defaultDirectories(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        var result: [String] = []
        for key in ["XDG_RUNTIME_DIR", "TMPDIR", "TMP", "TEMP"] {
            guard var path = environment[key], !path.isEmpty else { continue }
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            if !result.contains(path) { result.append(path) }
        }
        if !result.contains("/tmp") { result.append("/tmp") }
        return result
    }

    override func connect() throws {
        close()
        for directory in directories {
            for index in 0..<10 {
                if let connected = Self.connectedSocket(path: "\(directory)/discord-ipc-\(index)") {
                    descriptor = connected
                    Self.suppressSigPipe(connected)
                    return
                }
            }
        }
        throw DiscordError.notRunning
    }

    /// A descriptor connected to the Unix socket at `path`, or nil if nothing is listening there.
    static func connectedSocket(path: String) -> Int32? {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }

        var address = sockaddr_un()
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            Darwin.close(descriptor)
            return nil
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { _ = strlcpy($0, path, capacity) }
        }
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            Darwin.close(descriptor)
            return nil
        }
        return descriptor
    }
}

// MARK: - Client

/// One connection to Discord. All socket work happens on a private queue so the app never blocks on it.
final class DiscordPresenceClient: @unchecked Sendable {
    private let queue = DispatchQueue(label: "NativeRadio.discord-presence")
    private let makeTransport: @Sendable () -> DiscordTransport
    private let processID: Int32
    private var transport: DiscordTransport?
    private var connectedApplicationID: String?
    var responseTimeout: TimeInterval = 3

    init(processID: Int32 = ProcessInfo.processInfo.processIdentifier, makeTransport: @escaping @Sendable () -> DiscordTransport = { UnixSocketTransport() }) {
        self.processID = processID
        self.makeTransport = makeTransport
    }

    /// Shows `activity`, or clears the presence when it is nil. Connects (or reconnects) first if needed.
    func apply(applicationID: String, activity: DiscordActivity?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.applySynchronously(applicationID: applicationID, activity: activity)
                    continuation.resume()
                } catch {
                    self.dropConnection() // the next attempt starts from a clean connection
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func disconnect() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.dropConnection()
                continuation.resume()
            }
        }
    }

    private func dropConnection() {
        transport?.close()
        transport = nil
        connectedApplicationID = nil
    }

    private func applySynchronously(applicationID: String, activity: DiscordActivity?) throws {
        if transport == nil || connectedApplicationID != applicationID {
            dropConnection()
            try handshake(applicationID: applicationID)
        }
        guard let transport else { throw DiscordError.disconnected }

        try answerPendingPings(on: transport)

        var arguments: [String: Any] = ["pid": Int(processID)]
        if let activity { arguments["activity"] = activity.json }
        let nonce = UUID().uuidString
        let request = try DiscordFrame.make(.frame, json: ["cmd": "SET_ACTIVITY", "args": arguments, "nonce": nonce])
        try transport.write(request.encoded())

        // Wait for the reply to this request, answering pings and skipping unrelated events in the meantime.
        let deadline = Date().addingTimeInterval(responseTimeout)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0, let frame = try transport.readFrame(timeout: remaining) else { throw DiscordError.noResponse }
            switch DiscordFrame.Opcode(rawValue: frame.opcode) {
            case .ping:
                try transport.write(DiscordFrame(opcode: DiscordFrame.Opcode.pong.rawValue, payload: frame.payload).encoded())
            case .close:
                throw DiscordError.rejected(Self.message(in: frame) ?? "Discord closed the connection.")
            case .frame:
                guard let object = frame.object, object["nonce"] as? String == nonce else { continue }
                if object["evt"] as? String == "ERROR" {
                    throw DiscordError.rejected(((object["data"] as? [String: Any])?["message"] as? String) ?? "Discord rejected the update.")
                }
                return
            default:
                continue
            }
        }
    }

    private func handshake(applicationID: String) throws {
        let transport = makeTransport()
        try transport.connect()
        do {
            try transport.write(DiscordFrame.make(.handshake, json: ["v": 1, "client_id": applicationID]).encoded())
            let deadline = Date().addingTimeInterval(responseTimeout)
            while true {
                let remaining = deadline.timeIntervalSinceNow
                guard remaining > 0, let frame = try transport.readFrame(timeout: remaining) else { throw DiscordError.noResponse }
                switch DiscordFrame.Opcode(rawValue: frame.opcode) {
                case .close:
                    throw DiscordError.rejected(Self.message(in: frame) ?? "Discord refused the connection.")
                case .ping:
                    try transport.write(DiscordFrame(opcode: DiscordFrame.Opcode.pong.rawValue, payload: frame.payload).encoded())
                case .frame:
                    if frame.object?["evt"] as? String == "READY" {
                        self.transport = transport
                        connectedApplicationID = applicationID
                        return
                    }
                default:
                    continue
                }
            }
        } catch {
            transport.close()
            throw error
        }
    }

    /// Replies to any pings Discord sent while we were idle, and notices if it hung up.
    private func answerPendingPings(on transport: DiscordTransport) throws {
        while let frame = try transport.readFrame(timeout: 0) {
            switch DiscordFrame.Opcode(rawValue: frame.opcode) {
            case .ping:
                try transport.write(DiscordFrame(opcode: DiscordFrame.Opcode.pong.rawValue, payload: frame.payload).encoded())
            case .close:
                throw DiscordError.disconnected
            default:
                continue
            }
        }
    }

    private static func message(in frame: DiscordFrame) -> String? {
        frame.object?["message"] as? String
    }
}

// MARK: - Manager

/// Keeps the Discord presence in step with playback, within Discord's rate limit (about 5 updates per 20 seconds),
/// and keeps trying quietly if Discord is not running yet.
@MainActor
final class DiscordPresenceManager: ObservableObject, PlaybackReporting {
    @Published private(set) var status: DiscordStatus = .off
    @Published private(set) var connectionError: String?

    private let settings: DiscordSettings
    private let client: DiscordPresenceClient
    private let minimumInterval: Duration
    private let retryInterval: Duration
    private let now: @Sendable () -> Date
    private var latest: PlaybackSnapshot?
    private var lastSend: ContinuousClock.Instant?
    private var pending: Task<Void, Never>?

    init(
        settings: DiscordSettings,
        client: DiscordPresenceClient = DiscordPresenceClient(),
        minimumInterval: Duration = .seconds(4),
        retryInterval: Duration = .seconds(15),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.settings = settings
        self.client = client
        self.minimumInterval = minimumInterval
        self.retryInterval = retryInterval
        self.now = now
        settings.onChange = { [weak self] in self?.schedule(afterRateLimit: false) }
        if settings.isEnabled { schedule(afterRateLimit: false) }
    }

    func report(_ snapshot: PlaybackSnapshot?) {
        latest = snapshot
        schedule(afterRateLimit: true)
    }

    /// Resolves once the most recent update has been sent (or has failed).
    func waitUntilIdle() async {
        await pending?.value
    }

    /// Clears the presence and closes the connection (when the app quits).
    func stop() {
        pending?.cancel()
        pending = nil
        Task { await client.disconnect() }
    }

    private func schedule(afterRateLimit: Bool, delay: Duration? = nil) {
        pending?.cancel()
        pending = Task { [weak self] in
            guard let self else { return }
            var wait = delay ?? .zero
            if afterRateLimit, let last = lastSend {
                let elapsed = ContinuousClock.now - last
                if elapsed < minimumInterval { wait = max(wait, minimumInterval - elapsed) }
            }
            if wait > .zero { try? await Task.sleep(for: wait) }
            guard !Task.isCancelled else { return }
            await flush()
        }
    }

    private func flush() async {
        guard settings.isEnabled else {
            await client.disconnect()
            connectionError = nil
            status = .off
            return
        }
        guard let applicationID = settings.validApplicationID else {
            await client.disconnect()
            connectionError = nil
            status = .failed("Enter your Discord application ID (17 to 20 digits).")
            return
        }
        // Nothing to show and not connected: no need to open a connection just to say nothing.
        if latest == nil {
            do { try await client.apply(applicationID: applicationID, activity: nil) } catch { /* not connected: nothing to clear */ }
            status = .idle
            return
        }

        let activity = latest.map { DiscordActivity.make(from: $0, showsDetails: settings.showsTrackDetails, now: now()) }
        lastSend = ContinuousClock.now
        do {
            try await client.apply(applicationID: applicationID, activity: activity)
            guard !Task.isCancelled else { return }
            connectionError = nil
            status = .connected
        } catch let error as DiscordError {
            guard !Task.isCancelled else { return }
            switch error {
            case .rejected(let message):
                connectionError = nil
                status = .failed(message) // a wrong application ID will not fix itself, so do not keep retrying
            default:
                connectionError = error.localizedDescription
                status = .waitingForDiscord
                schedule(afterRateLimit: false, delay: retryInterval)
            }
        } catch {
            guard !Task.isCancelled else { return }
            connectionError = error.localizedDescription
            status = .waitingForDiscord
            schedule(afterRateLimit: false, delay: retryInterval)
        }
    }
}
