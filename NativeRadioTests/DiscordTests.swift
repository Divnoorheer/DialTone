import XCTest
@testable import NativeRadio

// MARK: - Fake Discord over real sockets

/// A stand-in for the Discord desktop app. Each connection is one end of a real `socketpair`, and the fake speaks the
/// actual frame protocol on the other end. (Named Unix sockets cannot be created in the sandbox the tests run in,
/// so finding Discord's socket by path is the one part this does not cover.)
final class FakeDiscordServer: @unchecked Sendable {
    enum Behavior {
        case normal
        case errorOnActivity(String)
        case closeOnHandshake(String)
        case pingBeforeReply
    }

    private let lock = NSLock()
    private var serverEnds: [Int32] = []
    private var behaviorValue = Behavior.normal
    private var framesValue: [(opcode: UInt32, object: [String: Any])] = []
    private var connectionsValue = 0
    private var pongsValue = 0
    private var isRunningValue = true

    var behavior: Behavior {
        get { lock.lock(); defer { lock.unlock() }; return behaviorValue }
        set { lock.lock(); behaviorValue = newValue; lock.unlock() }
    }
    var isRunning: Bool {
        get { lock.lock(); defer { lock.unlock() }; return isRunningValue }
        set { lock.lock(); isRunningValue = newValue; lock.unlock() }
    }
    var frames: [(opcode: UInt32, object: [String: Any])] { lock.lock(); defer { lock.unlock() }; return framesValue }
    var connections: Int { lock.lock(); defer { lock.unlock() }; return connectionsValue }
    var pongs: Int { lock.lock(); defer { lock.unlock() }; return pongsValue }

    /// Activity payloads received through SET_ACTIVITY (nil entries mean "cleared").
    var activities: [[String: Any]?] {
        frames.compactMap { frame in
            guard frame.opcode == 1, frame.object["cmd"] as? String == "SET_ACTIVITY",
                  let args = frame.object["args"] as? [String: Any] else { return nil }
            return .some(args["activity"] as? [String: Any])
        }
    }

    /// What the app under test uses in place of `UnixSocketTransport`: connecting opens a new socket pair, as a real
    /// connection to Discord would, and fails with "not running" while the fake is switched off.
    func makeTransport() -> DiscordTransport {
        ServerBackedTransport(server: self)
    }

    fileprivate func accept() throws -> Int32 {
        guard isRunning else { throw DiscordError.notRunning }
        var pair: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw DiscordError.notRunning }
        lock.lock(); serverEnds.append(pair[1]); connectionsValue += 1; lock.unlock()
        let server = pair[1]
        Thread.detachNewThread { [self] in serve(server) }
        return pair[0]
    }

    /// Simulates Discord quitting or crashing: every open connection is closed from the server side.
    func dropClients() {
        lock.lock(); let ends = serverEnds; serverEnds = []; lock.unlock()
        for end in ends { Darwin.shutdown(end, SHUT_RDWR); Darwin.close(end) }
    }

    func stop() {
        isRunning = false
        dropClients()
    }

    private func serve(_ client: Int32) {
        while let frame = readFrame(client) {
            guard let object = (try? JSONSerialization.jsonObject(with: frame.payload)) as? [String: Any] else { continue }
            lock.lock(); framesValue.append((frame.opcode, object)); let behavior = behaviorValue; lock.unlock()

            switch frame.opcode {
            case 0: // handshake
                if case .closeOnHandshake(let message) = behavior {
                    send(client, 2, ["code": 4000, "message": message])
                    return
                }
                send(client, 1, ["cmd": "DISPATCH", "evt": "READY", "data": ["v": 1], "nonce": NSNull()])
            case 1: // command
                let nonce = object["nonce"] as? String ?? ""
                if case .pingBeforeReply = behavior { send(client, 3, ["nonce": "ping-1"]) }
                if case .errorOnActivity(let message) = behavior {
                    send(client, 1, ["cmd": "SET_ACTIVITY", "evt": "ERROR", "data": ["code": 4000, "message": message], "nonce": nonce])
                } else {
                    send(client, 1, ["cmd": "SET_ACTIVITY", "evt": NSNull(), "data": [:] as [String: Any], "nonce": nonce])
                }
            case 4:
                lock.lock(); pongsValue += 1; lock.unlock()
            default:
                break
            }
        }
    }

    private func send(_ client: Int32, _ opcode: UInt32, _ json: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json) else { return }
        let bytes = DiscordFrame(opcode: opcode, payload: data).encoded()
        _ = bytes.withUnsafeBytes { Darwin.write(client, $0.baseAddress, bytes.count) }
    }

    private func readFrame(_ client: Int32) -> DiscordFrame? {
        guard let header = readFully(client, 8) else { return nil }
        let opcode = header.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        let length = header.suffix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        guard let body = length == 0 ? Data() : readFully(client, Int(length)) else { return nil }
        return DiscordFrame(opcode: opcode, payload: body)
    }

    private func readFully(_ client: Int32, _ count: Int) -> Data? {
        var result = Data()
        while result.count < count {
            var chunk = [UInt8](repeating: 0, count: count - result.count)
            let received = Darwin.read(client, &chunk, chunk.count)
            if received <= 0 { return nil }
            result.append(contentsOf: chunk.prefix(received))
        }
        return result
    }
}

private final class ServerBackedTransport: FileDescriptorTransport, @unchecked Sendable {
    private let server: FakeDiscordServer

    init(server: FakeDiscordServer) {
        self.server = server
        super.init()
    }

    override func connect() throws {
        close()
        descriptor = try server.accept()
    }
}

// MARK: - In-memory Discord for manager tests

/// A scripted Discord that needs no socket: counts connections and records what was sent.
final class MemoryDiscord: @unchecked Sendable {
    private let lock = NSLock()
    private var isRunningValue = true
    private var rejectMessageValue: String?
    private var connectionsValue = 0
    private var activitiesValue: [[String: Any]?] = []

    var isRunning: Bool { get { lock.lock(); defer { lock.unlock() }; return isRunningValue } set { lock.lock(); isRunningValue = newValue; lock.unlock() } }
    var rejectMessage: String? { get { lock.lock(); defer { lock.unlock() }; return rejectMessageValue } set { lock.lock(); rejectMessageValue = newValue; lock.unlock() } }
    var connections: Int { lock.lock(); defer { lock.unlock() }; return connectionsValue }
    var activities: [[String: Any]?] { lock.lock(); defer { lock.unlock() }; return activitiesValue }

    func noteConnection() { lock.lock(); connectionsValue += 1; lock.unlock() }
    func note(activity: [String: Any]?) { lock.lock(); activitiesValue.append(activity); lock.unlock() }

    func makeTransport() -> DiscordTransport { MemoryTransport(discord: self) }
}

final class MemoryTransport: DiscordTransport, @unchecked Sendable {
    private let discord: MemoryDiscord
    private var queue: [DiscordFrame] = []
    private var isOpen = false

    init(discord: MemoryDiscord) { self.discord = discord }

    func connect() throws {
        guard discord.isRunning else { throw DiscordError.notRunning }
        discord.noteConnection()
        isOpen = true
    }

    func write(_ data: Data) throws {
        guard isOpen else { throw DiscordError.disconnected }
        let opcode = data.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        guard let object = (try? JSONSerialization.jsonObject(with: data.dropFirst(8))) as? [String: Any] else { return }
        if opcode == 0 {
            if let message = discord.rejectMessage, object["client_id"] != nil, message.hasPrefix("handshake:") {
                queue.append(DiscordFrame(opcode: 2, payload: Data(#"{"code":4000,"message":"Invalid Client ID"}"#.utf8)))
            } else {
                queue.append(DiscordFrame(opcode: 1, payload: Data(#"{"cmd":"DISPATCH","evt":"READY"}"#.utf8)))
            }
        } else if opcode == 1 {
            let args = object["args"] as? [String: Any]
            discord.note(activity: args?["activity"] as? [String: Any])
            let nonce = object["nonce"] as? String ?? ""
            if let message = discord.rejectMessage, !message.hasPrefix("handshake:") {
                let reply = ["cmd": "SET_ACTIVITY", "evt": "ERROR", "data": ["message": message], "nonce": nonce] as [String: Any]
                queue.append(DiscordFrame(opcode: 1, payload: (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()))
            } else {
                let reply = ["cmd": "SET_ACTIVITY", "evt": NSNull(), "nonce": nonce] as [String: Any]
                queue.append(DiscordFrame(opcode: 1, payload: (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()))
            }
        }
    }

    func readFrame(timeout: TimeInterval) throws -> DiscordFrame? {
        guard isOpen else { throw DiscordError.disconnected }
        guard discord.isRunning else { throw DiscordError.disconnected }
        return queue.isEmpty ? nil : queue.removeFirst()
    }

    func close() { isOpen = false }
}

/// Records what the controller reports, standing in for Control Center or Discord.
@MainActor
final class RecordingReporter: PlaybackReporting {
    private(set) var snapshots: [PlaybackSnapshot?] = []
    private(set) var artworkUpdates: [String] = []
    func report(_ snapshot: PlaybackSnapshot?) { snapshots.append(snapshot) }
    func updateArtwork(_ image: NSImage?, forTrackID trackID: String) { artworkUpdates.append(trackID) }
}

// MARK: - Tests

@MainActor
final class DiscordTests: XCTestCase {
    private let validID = "123456789012345678"

    private func isolatedDefaults() -> UserDefaults {
        let name = "NativeRadioDiscordTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    private func snapshot(playing: Bool = true, elapsed: TimeInterval = 30, title: String = "Neon Weather") -> PlaybackSnapshot {
        PlaybackSnapshot(trackID: "t", title: title, artist: "Mira Vale", album: "Neon Weather", duration: 200, elapsed: elapsed, isPlaying: playing)
    }

    // MARK: Wire format

    func testFramesUseLittleEndianOpcodeAndLength() throws {
        let frame = try DiscordFrame.make(.handshake, json: ["v": 1])
        let bytes = [UInt8](frame.encoded())
        XCTAssertEqual(Array(bytes[0..<4]), [0, 0, 0, 0], "opcode 0")
        XCTAssertEqual(Int(bytes[4]) | Int(bytes[5]) << 8, frame.payload.count, "little-endian length")
        XCTAssertEqual(Array(bytes[8...]), [UInt8](frame.payload))

        let ping = DiscordFrame(opcode: 3, payload: Data(count: 300)).encoded()
        XCTAssertEqual([UInt8](ping)[0], 3)
        XCTAssertEqual([UInt8](ping)[4], 0x2C, "300 = 0x012C, low byte first")
        XCTAssertEqual([UInt8](ping)[5], 0x01)
    }

    func testSocketDirectoriesFollowDiscordsLookupOrder() {
        let directories = UnixSocketTransport.defaultDirectories(environment: [
            "TMPDIR": "/var/folders/ab/T/", "XDG_RUNTIME_DIR": "/run/user/501", "TEMP": "/var/folders/ab/T", "OTHER": "/x"
        ])
        XCTAssertEqual(directories, ["/run/user/501", "/var/folders/ab/T", "/tmp"], "XDG first, trailing slash removed, duplicates dropped, /tmp last")
        XCTAssertEqual(UnixSocketTransport.defaultDirectories(environment: [:]), ["/tmp"])
    }

    // MARK: Activity

    func testActivityWhilePlayingHasAProgressBarInMilliseconds() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let activity = DiscordActivity.make(from: snapshot(elapsed: 30), showsDetails: true, now: now)

        XCTAssertEqual(activity.details, "Neon Weather")
        XCTAssertEqual(activity.state, "Mira Vale")
        XCTAssertEqual(activity.startMilliseconds, 1_699_999_970_000, "30 s into the song")
        XCTAssertEqual(activity.endMilliseconds, 1_700_000_170_000, "start + 200 s")
        let json = activity.json
        XCTAssertEqual(json["type"] as? Int, 2, "'Listening to'")
        XCTAssertEqual((json["timestamps"] as? [String: Any])?["start"] as? Int64, 1_699_999_970_000)
        XCTAssertEqual((json["assets"] as? [String: String])?["large_text"], "Neon Weather")
        XCTAssertEqual((json["assets"] as? [String: String])?["large_image"], "album_neon_weather")
        XCTAssertEqual(DiscordActivity.albumImageAssetKey(for: "Beyoncé: LOVE /"), "album_beyonce_love")
    }

    func testPausedActivityShowsPausedWithoutARunningClock() {
        let activity = DiscordActivity.make(from: snapshot(playing: false), showsDetails: true, now: Date())
        XCTAssertEqual(activity.state, "Paused · Mira Vale")
        XCTAssertNil(activity.startMilliseconds)
        XCTAssertNil(activity.endMilliseconds)
        XCTAssertNil(activity.json["timestamps"])
    }

    func testActivityCanHideTheSongAndArtist() {
        let playing = DiscordActivity.make(from: snapshot(), showsDetails: false, now: Date())
        XCTAssertEqual(playing.details, "Listening to music")
        XCTAssertNil(playing.state)
        XCTAssertNil(playing.largeText)
        XCTAssertNil(playing.largeImage)
        XCTAssertFalse(String(describing: playing.json).contains("Neon"), "no song details leak")
        XCTAssertFalse(String(describing: playing.json).contains("Mira"))

        let paused = DiscordActivity.make(from: snapshot(playing: false), showsDetails: false, now: Date())
        XCTAssertEqual(paused.state, "Paused")
    }

    func testDiscordTextLengthRules() {
        XCTAssertEqual(DiscordActivity.clean("A").count, 2, "Discord rejects fields shorter than 2 characters")
        XCTAssertEqual(DiscordActivity.clean(String(repeating: "x", count: 300)).count, 128)
        XCTAssertTrue(DiscordActivity.clean(String(repeating: "x", count: 300)).hasSuffix("…"))
        XCTAssertEqual(DiscordActivity.clean("  hello  "), "hello")
    }

    // MARK: Settings

    func testSettingsAreOffByDefaultAndValidateTheApplicationID() {
        let defaults = isolatedDefaults()
        let settings = DiscordSettings(defaults: defaults)
        XCTAssertFalse(settings.isEnabled, "broadcasting what you listen to must be opt-in")
        XCTAssertTrue(settings.showsTrackDetails)
        XCTAssertNil(settings.validApplicationID)

        for bad in ["", "123", "12345678901234567a", "١٢٣٤٥٦٧٨٩٠١٢٣٤٥٦٧٨", String(repeating: "1", count: 21)] {
            settings.setApplicationID(bad)
            XCTAssertNil(settings.validApplicationID, bad)
        }
        settings.setApplicationID("  \(validID) \n")
        XCTAssertEqual(settings.validApplicationID, validID)

        settings.setEnabled(true)
        settings.setShowsTrackDetails(false)
        let restored = DiscordSettings(defaults: defaults)
        XCTAssertTrue(restored.isEnabled)
        XCTAssertFalse(restored.showsTrackDetails)
        XCTAssertEqual(restored.applicationID, validID)
    }

    // MARK: Client against a fake Discord on a real socket

    private func makeClient(_ server: FakeDiscordServer) -> DiscordPresenceClient {
        DiscordPresenceClient(processID: 4242) { server.makeTransport() }
    }

    private func makeServer() throws -> FakeDiscordServer {
        let server = FakeDiscordServer()
        addTeardownBlock { server.stop() }
        return server
    }

    func testClientHandshakesThenSetsAndClearsTheActivity() async throws {
        let server = try makeServer()
        let client = makeClient(server)
        let activity = DiscordActivity.make(from: snapshot(), showsDetails: true, now: Date())

        try await client.apply(applicationID: validID, activity: activity)

        let handshake = try XCTUnwrap(server.frames.first)
        XCTAssertEqual(handshake.opcode, 0)
        XCTAssertEqual(handshake.object["v"] as? Int, 1)
        XCTAssertEqual(handshake.object["client_id"] as? String, validID)

        let command = try XCTUnwrap(server.frames.last)
        XCTAssertEqual(command.object["cmd"] as? String, "SET_ACTIVITY")
        let args = try XCTUnwrap(command.object["args"] as? [String: Any])
        XCTAssertEqual(args["pid"] as? Int, 4242)
        XCTAssertEqual((args["activity"] as? [String: Any])?["details"] as? String, "Neon Weather")

        try await client.apply(applicationID: validID, activity: nil)
        XCTAssertEqual(server.activities.count, 2)
        XCTAssertNil(try XCTUnwrap(server.activities.last), "clearing sends SET_ACTIVITY with no activity")
        XCTAssertEqual(server.connections, 1, "the connection is reused")
        await client.disconnect()
    }

    func testClientReconnectsAfterDiscordRestarts() async throws {
        let server = try makeServer()
        let client = makeClient(server)
        let activity = DiscordActivity.make(from: snapshot(), showsDetails: true, now: Date())
        try await client.apply(applicationID: validID, activity: activity)

        server.dropClients()
        try await Task.sleep(for: .milliseconds(100))
        do {
            try await client.apply(applicationID: validID, activity: activity)
            XCTFail("the dead connection should be reported")
        } catch {
            XCTAssertNotNil(error as? DiscordError)
        }

        try await client.apply(applicationID: validID, activity: activity)
        XCTAssertEqual(server.connections, 2, "a fresh connection is opened after the failure")
        await client.disconnect()
    }

    func testClientAnswersPingsAndStillGetsItsReply() async throws {
        let server = try makeServer()
        server.behavior = .pingBeforeReply
        let client = makeClient(server)

        try await client.apply(applicationID: validID, activity: DiscordActivity.make(from: snapshot(), showsDetails: true, now: Date()))

        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(server.pongs, 1)
        await client.disconnect()
    }

    func testClientReportsDiscordsErrorMessages() async throws {
        let server = try makeServer()
        server.behavior = .errorOnActivity("Invalid activity")
        let client = makeClient(server)
        do {
            try await client.apply(applicationID: validID, activity: DiscordActivity.make(from: snapshot(), showsDetails: true, now: Date()))
            XCTFail("expected a rejection")
        } catch {
            XCTAssertEqual(error as? DiscordError, .rejected("Invalid activity"))
        }
    }

    func testClientReportsAnInvalidApplicationIDFromTheHandshake() async throws {
        let server = try makeServer()
        server.behavior = .closeOnHandshake("Invalid Client ID")
        let client = makeClient(server)
        do {
            try await client.apply(applicationID: validID, activity: nil)
            XCTFail("expected a rejection")
        } catch {
            XCTAssertEqual(error as? DiscordError, .rejected("Invalid Client ID"))
        }
    }

    func testClientReportsDiscordNotRunning() async throws {
        let server = try makeServer()
        server.isRunning = false
        let client = makeClient(server)
        do {
            try await client.apply(applicationID: validID, activity: nil)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? DiscordError, .notRunning)
        }
    }

    func testChangingTheApplicationIDReconnects() async throws {
        let server = try makeServer()
        let client = makeClient(server)
        let activity = DiscordActivity.make(from: snapshot(), showsDetails: true, now: Date())
        try await client.apply(applicationID: validID, activity: activity)
        try await client.apply(applicationID: "987654321098765432", activity: activity)
        XCTAssertEqual(server.connections, 2)
        XCTAssertEqual(server.frames.filter { $0.opcode == 0 }.last?.object["client_id"] as? String, "987654321098765432")
        await client.disconnect()
    }

    // MARK: Manager

    private func makeManager(_ discord: MemoryDiscord, settings: DiscordSettings, interval: Duration = .milliseconds(20), retry: Duration = .milliseconds(40)) -> DiscordPresenceManager {
        DiscordPresenceManager(
            settings: settings,
            client: DiscordPresenceClient(processID: 1) { discord.makeTransport() },
            minimumInterval: interval, retryInterval: retry
        )
    }

    func testManagerSendsNothingWhileDisabled() async {
        let discord = MemoryDiscord()
        let settings = DiscordSettings(defaults: nil)
        settings.setApplicationID(validID)
        let manager = makeManager(discord, settings: settings)

        manager.report(snapshot())
        await manager.waitUntilIdle()

        XCTAssertEqual(manager.status, .off)
        XCTAssertEqual(discord.connections, 0, "never connects unless the user turned it on")
    }

    func testRealSocketTransportFindsNothingWhenDiscordIsNotRunning() async {
        let client = DiscordPresenceClient { UnixSocketTransport(directories: ["/tmp/nrd-does-not-exist"]) }
        do {
            try await client.apply(applicationID: validID, activity: nil)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? DiscordError, .notRunning)
        }
        XCTAssertNil(UnixSocketTransport.connectedSocket(path: "/tmp/nrd-does-not-exist/discord-ipc-0"))
        XCTAssertNil(UnixSocketTransport.connectedSocket(path: "/tmp/" + String(repeating: "x", count: 200)), "paths too long for a socket address are rejected")
    }

    func testManagerNeedsAValidApplicationID() async {
        let discord = MemoryDiscord()
        let settings = DiscordSettings(defaults: nil)
        let manager = makeManager(discord, settings: settings)
        settings.setEnabled(true)
        await manager.waitUntilIdle()
        guard case .failed(let message) = manager.status else { return XCTFail("expected a failure, got \(manager.status)") }
        XCTAssertTrue(message.lowercased().contains("application id"))
        XCTAssertEqual(discord.connections, 0)
    }

    func testManagerShowsPlaybackAndClearsWhenNothingPlays() async {
        let discord = MemoryDiscord()
        let settings = DiscordSettings(defaults: nil)
        settings.setApplicationID(validID)
        settings.setEnabled(true)
        let manager = makeManager(discord, settings: settings)

        manager.report(snapshot())
        await manager.waitUntilIdle()
        XCTAssertEqual(manager.status, .connected)
        XCTAssertEqual(discord.activities.last??["details"] as? String, "Neon Weather")

        manager.report(nil)
        await manager.waitUntilIdle()
        XCTAssertEqual(manager.status, .idle)
        XCTAssertNil(discord.activities.last!, "the presence is cleared")
    }

    func testManagerRetriesWhileDiscordIsNotRunningAndRecovers() async throws {
        let discord = MemoryDiscord()
        discord.isRunning = false
        let settings = DiscordSettings(defaults: nil)
        settings.setApplicationID(validID)
        settings.setEnabled(true)
        let manager = makeManager(discord, settings: settings)

        manager.report(snapshot())
        await manager.waitUntilIdle()
        XCTAssertEqual(manager.status, .waitingForDiscord)
        XCTAssertEqual(manager.connectionError, DiscordError.notRunning.localizedDescription)

        discord.isRunning = true
        try await Task.sleep(for: .milliseconds(300))
        await manager.waitUntilIdle()
        XCTAssertEqual(manager.status, .connected, "it reconnects on its own once Discord is open")
        XCTAssertNil(manager.connectionError)
        XCTAssertEqual(discord.activities.last??["details"] as? String, "Neon Weather")
        manager.stop()
    }

    func testManagerDoesNotRetryARejectedApplicationID() async throws {
        let discord = MemoryDiscord()
        discord.rejectMessage = "Invalid Client ID"
        let settings = DiscordSettings(defaults: nil)
        settings.setApplicationID(validID)
        settings.setEnabled(true)
        let manager = makeManager(discord, settings: settings)

        manager.report(snapshot())
        await manager.waitUntilIdle()
        XCTAssertEqual(manager.status, .failed("Invalid Client ID"))
        let sent = discord.activities.count
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(discord.activities.count, sent, "a wrong ID will not fix itself, so it stops asking")
    }

    func testManagerCoalescesRapidChangesIntoTheLatestOne() async throws {
        let discord = MemoryDiscord()
        let settings = DiscordSettings(defaults: nil)
        settings.setApplicationID(validID)
        settings.setEnabled(true)
        let manager = makeManager(discord, settings: settings, interval: .milliseconds(150))

        manager.report(snapshot(title: "First Song"))
        await manager.waitUntilIdle()
        for title in ["Second Song", "Third Song", "Fourth Song"] {
            manager.report(snapshot(title: title))
        }
        await manager.waitUntilIdle()

        let titles = discord.activities.compactMap { $0?["details"] as? String }
        XCTAssertEqual(titles, ["First Song", "Fourth Song"], "skipping through songs sends only the song you landed on")
    }

    func testManagerAppliesSettingChangesImmediately() async {
        let discord = MemoryDiscord()
        let settings = DiscordSettings(defaults: nil)
        settings.setApplicationID(validID)
        settings.setEnabled(true)
        let manager = makeManager(discord, settings: settings)
        manager.report(snapshot())
        await manager.waitUntilIdle()

        settings.setShowsTrackDetails(false)
        await manager.waitUntilIdle()
        XCTAssertEqual(discord.activities.last??["details"] as? String, "Listening to music")

        settings.setEnabled(false)
        await manager.waitUntilIdle()
        XCTAssertEqual(manager.status, .off)
    }
}
