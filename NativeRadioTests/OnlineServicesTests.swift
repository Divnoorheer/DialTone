import AppKit
import XCTest
@testable import NativeRadio

/// A canned HTTP layer so the online services can be tested without the network.
final class StubFetcher: HTTPFetching, @unchecked Sendable {
    struct Reply {
        var status = 200
        var body = Data()
        var headers: [String: String] = [:]
        static func json(_ text: String, status: Int = 200) -> Reply { Reply(status: status, body: Data(text.utf8)) }
    }

    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let handler: @Sendable (URLRequest) -> Reply

    init(_ handler: @escaping @Sendable (URLRequest) -> Reply) {
        self.handler = handler
    }

    var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    private func record(_ request: URLRequest) {
        lock.lock(); defer { lock.unlock() }
        recorded.append(request)
    }

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        record(request)
        let reply = handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        return (reply.body, response)
    }
}

final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() { lock.lock(); value += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}

struct StubLyricsFetcher: OnlineLyricsFetching {
    let counter: CallCounter
    let handler: @Sendable (LyricsLookup) async throws -> LyricsLookupResult

    func lookup(_ lookup: LyricsLookup) async throws -> LyricsLookupResult {
        counter.increment()
        return try await handler(lookup)
    }
}

struct StubArtworkFetcher: OnlineArtworkFetching {
    let counter: CallCounter
    let data: Data?
    func artwork(artist: String, album: String, releaseGroupID: String?) async throws -> Data? {
        counter.increment()
        return data
    }
}

func makePNG() -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    return rep.representation(using: .png, properties: [:])!
}

@MainActor
final class OnlineServicesTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("NativeRadioOnline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func isolatedDefaults() -> UserDefaults {
        let name = "NativeRadioOnlineTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    private func localTrack(_ id: String, title: String = "Song", artist: String = "Band", album: String = "Album", at url: URL) -> MusicTrack {
        MusicTrack(
            id: id, title: title, artistID: "a-" + artist, artistName: artist, albumID: "al-" + album, albumTitle: album,
            genre: "Test", duration: 200, accentHex: "#8D7BFF", artworkSeed: 7, playbackURL: url
        )
    }

    private func catalog(_ tracks: [MusicTrack]) -> MusicCatalog {
        MusicCatalog(tracks: tracks, albums: [], artists: [], playlists: [])
    }

    // MARK: LRC parser

    func testLRCParsesTimestampsOffsetsAndMultipleStamps() {
        let text = """
        [ar: Someone]
        [ti: Title]
        [offset: +500]
        [00:12.00] First line
        [00:20.50]Second line
        [01:05]Third
        [00:30.123][02:00.0] Repeated
        [00:40.00]
        no timestamp on this line
        """
        let lines = LRCParser.parse(text)
        XCTAssertEqual(lines.map(\.text), ["First line", "Second line", "Repeated", "Third", "Repeated"])
        let times = lines.map(\.time)
        for (actual, expected) in zip(times, [11.5, 20.0, 29.623, 64.5, 119.5]) {
            XCTAssertEqual(actual, expected, accuracy: 0.001)
        }
    }

    func testLRCDropsEnhancedWordTimestampsAndEmptyLines() {
        let lines = LRCParser.parse("[00:01.00] <00:01.00>Hello <00:01.50>world\n[00:02.00]   \n[00:03.00]Bye")
        XCTAssertEqual(lines.map(\.text), ["Hello world", "Bye"])
    }

    func testLRCTimestampParsing() {
        XCTAssertEqual(LRCParser.timestamp("01:23.45") ?? -1, 83.45, accuracy: 0.0001)
        XCTAssertEqual(LRCParser.timestamp("1:23") ?? -1, 83, accuracy: 0.0001)
        XCTAssertEqual(LRCParser.timestamp("00:01:23.5") ?? -1, 83.5, accuracy: 0.0001)
        XCTAssertNil(LRCParser.timestamp("ar:Artist"))
        XCTAssertNil(LRCParser.timestamp("00:xx"))
        XCTAssertNil(LRCParser.timestamp("-1:00"))
        XCTAssertNil(LRCParser.timestamp("12"))
    }

    func testPlainLyricsKeepOnlyNonEmptyLines() {
        XCTAssertEqual(LRCParser.plainLines("a\n\n  b  \n").map(\.text), ["a", "b"])
        XCTAssertTrue(LRCParser.plainLines(" \n ").isEmpty)
    }

    // MARK: LRCLIB

    private let syncedRecord = """
    {"id":1,"trackName":"Song","artistName":"Band","albumName":"Album","duration":200,"instrumental":false,
     "plainLyrics":"one\\ntwo","syncedLyrics":"[00:01.00] one\\n[00:02.00] two"}
    """

    private func lyricsProvider(_ handler: @escaping @Sendable (URLRequest) -> StubFetcher.Reply) -> (LRCLIBLyricsProvider, StubFetcher) {
        let fetcher = StubFetcher(handler)
        return (LRCLIBLyricsProvider(fetcher: fetcher, minimumInterval: .zero), fetcher)
    }

    private let lookup = LyricsLookup(title: "Song", artist: "Band", album: "Album", duration: 200)

    func testLRCLIBExactMatchReturnsSyncedLyricsAndSendsSignature() async throws {
        let record = syncedRecord
        let (provider, fetcher) = lyricsProvider { _ in .json(record) }

        let result = try await provider.lookup(lookup)

        guard case .found(let content) = result else { return XCTFail("expected lyrics, got \(result)") }
        XCTAssertTrue(content.isSynced)
        XCTAssertEqual(content.lines.map(\.text), ["one", "two"])
        XCTAssertEqual(content.source, "LRCLIB")

        let request = try XCTUnwrap(fetcher.requests.first)
        XCTAssertEqual(request.url?.path, "/api/get")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), AppIdentity.userAgent)
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "track_name" }?.value, "Song")
        XCTAssertEqual(items.first { $0.name == "artist_name" }?.value, "Band")
        XCTAssertEqual(items.first { $0.name == "album_name" }?.value, "Album")
        XCTAssertEqual(items.first { $0.name == "duration" }?.value, "200")
    }

    func testLRCLIBFallsBackToSearchAndPicksTheRightRecord() async throws {
        let wrongSong = #"{"trackName":"Other Song","artistName":"Band","duration":200,"syncedLyrics":"[00:01.00] wrong"}"#
        let wrongLength = #"{"trackName":"Song","artistName":"Band","duration":260,"syncedLyrics":"[00:01.00] too long"}"#
        let plainOnly = #"{"trackName":"Song","artistName":"Band","duration":199,"plainLyrics":"plain only"}"#
        let good = #"{"trackName":"Song (Remastered)","artistName":"The Band","duration":201,"syncedLyrics":"[00:01.00] right"}"#
        let (provider, fetcher) = lyricsProvider { request in
            request.url?.path == "/api/get"
                ? .json(#"{"statusCode":404}"#, status: 404)
                : .json("[\(wrongSong),\(wrongLength),\(plainOnly),\(good)]")
        }

        let result = try await provider.lookup(lookup)

        guard case .found(let content) = result else { return XCTFail("expected lyrics, got \(result)") }
        XCTAssertEqual(content.lines.map(\.text), ["right"], "synced beats plain; wrong title and wrong length are rejected")
        XCTAssertEqual(fetcher.requests.map { $0.url?.path }, ["/api/get", "/api/search"])
    }

    func testLRCLIBPlainOnlyLyricsAreMarkedUnsynced() async throws {
        let (provider, _) = lyricsProvider { _ in
            .json(#"{"trackName":"Song","artistName":"Band","duration":200,"plainLyrics":"la\n\nla la"}"#)
        }
        guard case .found(let content) = try await provider.lookup(lookup) else { return XCTFail("expected lyrics") }
        XCTAssertFalse(content.isSynced)
        XCTAssertEqual(content.lines.map(\.text), ["la", "la la"])
    }

    func testLRCLIBInstrumentalAndNotFound() async throws {
        let (instrumental, _) = lyricsProvider { _ in
            .json(#"{"trackName":"Song","artistName":"Band","duration":200,"instrumental":true,"plainLyrics":null,"syncedLyrics":null}"#)
        }
        let instrumentalResult = try await instrumental.lookup(lookup)
        XCTAssertEqual(instrumentalResult, .instrumental)

        let (missing, fetcher) = lyricsProvider { request in
            request.url?.path == "/api/get" ? .json("{}", status: 404) : .json("[]")
        }
        let missingResult = try await missing.lookup(lookup)
        XCTAssertEqual(missingResult, .notFound)
        XCTAssertEqual(fetcher.requests.count, 2)
    }

    func testLRCLIBRateLimitAndServerErrorsAreReported() async {
        let (limited, _) = lyricsProvider { _ in StubFetcher.Reply(status: 429, body: Data("{}".utf8), headers: ["Retry-After": "7"]) }
        do {
            _ = try await limited.lookup(lookup)
            XCTFail("expected rate limit error")
        } catch {
            XCTAssertEqual(error as? OnlineServiceError, .rateLimited(retryAfter: 7))
        }

        let (broken, _) = lyricsProvider { _ in .json("oops", status: 500) }
        do {
            _ = try await broken.lookup(lookup)
            XCTFail("expected http error")
        } catch {
            XCTAssertEqual(error as? OnlineServiceError, .http(500))
        }

        let (garbage, _) = lyricsProvider { _ in .json("<html>not json</html>") }
        do {
            _ = try await garbage.lookup(lookup)
            XCTFail("expected invalid response")
        } catch {
            XCTAssertEqual(error as? OnlineServiceError, .invalidResponse)
        }
    }

    func testTextMatchingIgnoresCaseAccentsPunctuationAndBrackets() {
        XCTAssertTrue(TextMatching.matches("Beyoncé", "beyonce"))
        XCTAssertTrue(TextMatching.matches("Song (Remastered 2011)", "Song"))
        XCTAssertTrue(TextMatching.matches("The Band", "Band"))
        XCTAssertTrue(TextMatching.matches("AC/DC", "ac dc"))
        XCTAssertFalse(TextMatching.matches("Band", "Bandit"), "whole words only")
        XCTAssertFalse(TextMatching.matches("", ""))

        // Titles and albums must be equal, not merely contained.
        XCTAssertTrue(TextMatching.equals("Song (Remastered 2011)", "SONG"))
        XCTAssertFalse(TextMatching.equals("Other Song", "Song"))
        XCTAssertFalse(TextMatching.equals("Song", "Song Two"))
        XCTAssertFalse(TextMatching.equals("", ""))
    }

    // MARK: Lyrics cache and sidecar files

    func testLyricsCacheRoundTripAndClear() throws {
        let directory = try temporaryFolder().appendingPathComponent("lyrics")
        let cache = LyricsCache(directory: directory)
        XCTAssertNil(cache.load(lookup))

        let content = LyricsContent(lines: [LyricLine(time: 1, text: "hi")], isSynced: true, source: "LRCLIB")
        cache.store(content, for: lookup)
        XCTAssertEqual(cache.load(lookup), content)
        XCTAssertEqual(LyricsCache(directory: directory).load(lookup), content, "survives a new instance, like a relaunch")
        XCTAssertNil(cache.load(LyricsLookup(title: "Other", artist: "Band", album: "Album", duration: 200)))

        cache.clear()
        XCTAssertNil(cache.load(lookup))
        XCTAssertNil(LyricsCache(directory: nil).load(lookup))
    }

    func testSidecarLrcIsReadNextToTheAudioFile() throws {
        let folder = try temporaryFolder()
        let song = folder.appendingPathComponent("Track 01.flac")
        XCTAssertNil(SidecarLyrics.load(for: song))

        try "[00:01.00] hello\n[00:05.00] world".write(to: folder.appendingPathComponent("Track 01.lrc"), atomically: true, encoding: .utf8)
        let content = try XCTUnwrap(SidecarLyrics.load(for: song))
        XCTAssertTrue(content.isSynced)
        XCTAssertEqual(content.lines.map(\.text), ["hello", "world"])

        try "just words\nno times".write(to: folder.appendingPathComponent("Plain.lrc"), atomically: true, encoding: .utf8)
        let plain = try XCTUnwrap(SidecarLyrics.load(for: folder.appendingPathComponent("Plain.mp3")))
        XCTAssertFalse(plain.isSynced)
    }

    // MARK: Controller lyrics flow

    private func lyricsController(
        sidecarFolder: URL? = nil,
        cache: LyricsCache = LyricsCache(directory: nil),
        online: OnlineLyricsFetching?,
        settings: OnlineServicesSettings = OnlineServicesSettings(defaults: nil),
        tracks: [MusicTrack]? = nil
    ) throws -> (MusicOverlayController, MusicTrack) {
        let folder = try sidecarFolder ?? temporaryFolder()
        let track = localTrack("t1", at: folder.appendingPathComponent("song.flac"))
        let all = tracks ?? [track]
        let controller = MusicOverlayController(
            catalog: catalog(all), lyricsProvider: EmptyLyricsProvider(),
            onlineSettings: settings, onlineLyrics: online, lyricsCache: cache, audio: FakeAudioPlayback()
        )
        return (controller, all[0])
    }

    private func found(_ text: String) -> LyricsLookupResult {
        .found(LyricsContent(lines: [LyricLine(time: 1, text: text)], isSynced: true, source: "LRCLIB"))
    }

    func testOnlineLyricsAreOnlyRequestedWhileThePanelIsOpen() async throws {
        let counter = CallCounter()
        let fetcher = StubLyricsFetcher(counter: counter) { _ in .found(LyricsContent(lines: [LyricLine(time: 1, text: "online")], isSynced: true, source: "LRCLIB")) }
        let (controller, _) = try lyricsController(online: fetcher)

        controller.refreshLyrics()
        XCTAssertEqual(controller.lyricsState, .idle)
        XCTAssertEqual(counter.count, 0, "nothing is sent while the lyrics panel is closed")

        controller.toggleLyrics()
        XCTAssertEqual(controller.lyricsState, .loading)
        await controller.waitForLyrics()
        XCTAssertEqual(counter.count, 1)
        XCTAssertEqual(controller.currentLyrics.map(\.text), ["online"])
        XCTAssertEqual(controller.lyricsSource, "LRCLIB")
    }

    func testFoundLyricsAreCachedAndNotRequestedTwice() async throws {
        let counter = CallCounter()
        let cache = LyricsCache(directory: try temporaryFolder().appendingPathComponent("cache"))
        let fetcher = StubLyricsFetcher(counter: counter) { _ in .found(LyricsContent(lines: [LyricLine(time: 1, text: "cached")], isSynced: true, source: "LRCLIB")) }
        let (controller, _) = try lyricsController(cache: cache, online: fetcher)

        controller.toggleLyrics()
        await controller.waitForLyrics()
        controller.refreshLyrics()

        XCTAssertEqual(counter.count, 1)
        XCTAssertEqual(controller.currentLyrics.map(\.text), ["cached"])
    }

    func testSidecarLyricsTakePriorityAndNeverTouchTheNetwork() async throws {
        let folder = try temporaryFolder()
        try "[00:01.00] from file".write(to: folder.appendingPathComponent("song.lrc"), atomically: true, encoding: .utf8)
        let counter = CallCounter()
        let fetcher = StubLyricsFetcher(counter: counter) { _ in .notFound }
        let (controller, _) = try lyricsController(sidecarFolder: folder, online: fetcher)

        controller.toggleLyrics()
        await controller.waitForLyrics()

        XCTAssertEqual(controller.currentLyrics.map(\.text), ["from file"])
        XCTAssertEqual(controller.lyricsSource, "Local .lrc file")
        XCTAssertEqual(counter.count, 0)
    }

    func testLyricsLookupRespectsSettingsAndMissingTags() async throws {
        let counter = CallCounter()
        let fetcher = StubLyricsFetcher(counter: counter) { _ in .notFound }

        let off = OnlineServicesSettings(defaults: nil, lyricsEnabled: false)
        let (disabled, _) = try lyricsController(online: fetcher, settings: off)
        disabled.toggleLyrics()
        await disabled.waitForLyrics()
        XCTAssertEqual(disabled.lyricsState, .unavailable("Online lyrics are turned off in Settings."))

        let folder = try temporaryFolder()
        let unknown = localTrack("u", artist: "Unknown Artist", at: folder.appendingPathComponent("a.flac"))
        let (untagged, _) = try lyricsController(online: fetcher, tracks: [unknown])
        untagged.toggleLyrics()
        await untagged.waitForLyrics()
        XCTAssertEqual(untagged.lyricsState, .unavailable("Add artist and title tags to this file to look up lyrics."))

        XCTAssertEqual(counter.count, 0, "nothing is sent when lookups are off or the tags are missing")
    }

    func testLyricsOutcomesNotFoundInstrumentalAndFailure() async throws {
        let counter = CallCounter()
        let outcome = OutcomeBox(.notFound)
        let fetcher = StubLyricsFetcher(counter: counter) { _ in
            if let error = outcome.error { throw error }
            return outcome.result
        }
        let (controller, _) = try lyricsController(online: fetcher)
        controller.toggleLyrics()
        await controller.waitForLyrics()
        XCTAssertEqual(controller.lyricsState, .unavailable("No lyrics found."))

        controller.refreshLyrics()
        XCTAssertEqual(counter.count, 1, "a miss is remembered for this session")

        outcome.set(result: .instrumental)
        controller.onlineSettings.setLyricsEnabled(false)
        controller.onlineSettings.setLyricsEnabled(true) // clears remembered misses
        await controller.waitForLyrics()
        XCTAssertEqual(controller.lyricsState, .unavailable("Instrumental."))

        outcome.set(error: OnlineServiceError.rateLimited(retryAfter: 3))
        controller.onlineSettings.setLyricsEnabled(false)
        controller.onlineSettings.setLyricsEnabled(true)
        await controller.waitForLyrics()
        XCTAssertEqual(controller.lyricsState, .unavailable("The online service is busy. Try again in a moment."))
    }

    func testStaleLyricsResponseIsIgnoredAfterTheTrackChanges() async throws {
        let folder = try temporaryFolder()
        let first = localTrack("t1", title: "First", at: folder.appendingPathComponent("1.flac"))
        let second = localTrack("t2", title: "Second", at: folder.appendingPathComponent("2.flac"))
        let fetcher = StubLyricsFetcher(counter: CallCounter()) { lookup in
            if lookup.title == "First" { try await Task.sleep(for: .milliseconds(200)) }
            return .found(LyricsContent(lines: [LyricLine(time: 1, text: lookup.title)], isSynced: true, source: "LRCLIB"))
        }
        let (controller, _) = try lyricsController(online: fetcher, tracks: [first, second])

        controller.toggleLyrics()          // starts the slow lookup for "First"
        controller.selectTrack(second)     // switch before it returns
        await controller.waitForLyrics()
        try await Task.sleep(for: .milliseconds(300))

        XCTAssertEqual(controller.currentLyrics.map(\.text), ["Second"])
    }

    // MARK: MusicBrainz / Cover Art Archive

    private func artworkProvider(
        group: String = #"{"release-groups":[{"id":"abc-123","score":100,"title":"Tagged Album","artist-credit":[{"name":"Test Artist","artist":{"name":"Test Artist"}}]}]}"#,
        coverStatus: Int = 200,
        cover: Data = makePNG()
    ) -> (MusicBrainzArtworkProvider, StubFetcher) {
        let fetcher = StubFetcher { request in
            if request.url?.host == "musicbrainz.org" { return .json(group) }
            return StubFetcher.Reply(status: coverStatus, body: cover)
        }
        return (MusicBrainzArtworkProvider(fetcher: fetcher, minimumInterval: .zero), fetcher)
    }

    func testMusicBrainzFindsAndDownloadsTheFrontCover() async throws {
        let png = makePNG()
        let (provider, fetcher) = artworkProvider(cover: png)

        let data = try await provider.artwork(artist: "Test Artist", album: "Tagged Album", releaseGroupID: nil)

        XCTAssertEqual(data, png)
        let search = try XCTUnwrap(fetcher.requests.first)
        XCTAssertTrue(search.url?.absoluteString.hasPrefix("https://musicbrainz.org/ws/2/release-group/?") == true)
        XCTAssertEqual(search.value(forHTTPHeaderField: "User-Agent"), AppIdentity.userAgent)
        let query = URLComponents(url: search.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "query" }?.value
        XCTAssertEqual(query, #"releasegroup:"Tagged Album" AND artist:"Test Artist""#)
        XCTAssertEqual(fetcher.requests.last?.url?.absoluteString, "https://coverartarchive.org/release-group/abc-123/front-500")
    }

    func testMusicBrainzRejectsWrongArtistLowScoreAndMissingCovers() async throws {
        let wrongArtist = #"{"release-groups":[{"id":"x","score":100,"title":"Tagged Album","artist-credit":[{"name":"Someone Else"}]}]}"#
        let (a, fetcherA) = artworkProvider(group: wrongArtist)
        let wrongArtistResult = try await a.artwork(artist: "Test Artist", album: "Tagged Album", releaseGroupID: nil)
        XCTAssertNil(wrongArtistResult)
        XCTAssertEqual(fetcherA.requests.count, 1, "no cover is downloaded for a release that does not match")

        let lowScore = #"{"release-groups":[{"id":"x","score":40,"title":"Tagged Album","artist-credit":[{"name":"Test Artist"}]}]}"#
        let (b, _) = artworkProvider(group: lowScore)
        let lowScoreResult = try await b.artwork(artist: "Test Artist", album: "Tagged Album", releaseGroupID: nil)
        XCTAssertNil(lowScoreResult)

        let (c, _) = artworkProvider(group: #"{"release-groups":[]}"#)
        let emptyResult = try await c.artwork(artist: "Test Artist", album: "Tagged Album", releaseGroupID: nil)
        XCTAssertNil(emptyResult)

        let (d, _) = artworkProvider(coverStatus: 404)
        let noCoverResult = try await d.artwork(artist: "Test Artist", album: "Tagged Album", releaseGroupID: nil)
        XCTAssertNil(noCoverResult)

        let (e, _) = artworkProvider(cover: Data(count: MusicBrainzArtworkProvider.maxImageBytes + 1))
        let oversizedResult = try await e.artwork(artist: "Test Artist", album: "Tagged Album", releaseGroupID: nil)
        XCTAssertNil(oversizedResult)
    }

    func testMusicBrainzQueryEscapesQuotes() {
        XCTAssertEqual(MusicBrainzArtworkProvider.escape(#"The "Best" \ Of"#), #"The \"Best\" \\ Of"#)
    }

    // MARK: Local artwork

    private func pictureBlock(type: UInt32, image: Data) -> Data {
        var block = Data()
        func u32(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { block.append(contentsOf: $0) } }
        u32(type); u32(9); block.append(Data("image/png".utf8)); u32(0)
        u32(8); u32(8); u32(32); u32(0); u32(UInt32(image.count)); block.append(image)
        return block
    }

    private func flacFile(blocks: [(type: UInt8, body: Data)], at url: URL) throws {
        var file = Data("fLaC".utf8)
        for (index, block) in blocks.enumerated() {
            let isLast: UInt8 = index == blocks.count - 1 ? 0x80 : 0
            file.append(isLast | block.type)
            let length = block.body.count
            file.append(contentsOf: [UInt8(length >> 16 & 0xFF), UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF)])
            file.append(block.body)
        }
        try file.write(to: url)
    }

    func testFlacEmbeddedPictureIsReadAndFrontCoverIsPreferred() throws {
        let folder = try temporaryFolder()
        let back = makePNG()
        var front = makePNG()
        front.append(contentsOf: [0, 0, 0]) // trailing bytes keep the images distinguishable
        let url = folder.appendingPathComponent("tagged.flac")
        try flacFile(blocks: [
            (0, Data(count: 34)),
            (6, pictureBlock(type: 4, image: back)),
            (6, pictureBlock(type: 3, image: front))
        ], at: url)

        XCTAssertEqual(LocalArtwork.flacPicture(at: url), front)
    }

    func testFlacWithoutPictureOrWithBrokenHeaderGivesNothing() throws {
        let folder = try temporaryFolder()
        let noPicture = folder.appendingPathComponent("plain.flac")
        try flacFile(blocks: [(0, Data(count: 34))], at: noPicture)
        XCTAssertNil(LocalArtwork.flacPicture(at: noPicture))

        let notFlac = folder.appendingPathComponent("fake.flac")
        try Data("this is not a flac".utf8).write(to: notFlac)
        XCTAssertNil(LocalArtwork.flacPicture(at: notFlac))

        let truncated = folder.appendingPathComponent("cut.flac")
        var cut = Data("fLaC".utf8)
        cut.append(contentsOf: [0x86, 0x00, 0x10, 0x00]) // claims a 4 KB picture block, then ends
        try cut.write(to: truncated)
        XCTAssertNil(LocalArtwork.flacPicture(at: truncated))
        XCTAssertNil(LocalArtwork.parsePicture(Data(count: 10)))
    }

    func testFolderImagesAreFoundByCommonNames() throws {
        let folder = try temporaryFolder()
        XCTAssertNil(LocalArtwork.folderImage(in: folder))
        try Data("not an image".utf8).write(to: folder.appendingPathComponent("cover.jpg"))
        XCTAssertNil(LocalArtwork.folderImage(in: folder), "files that are not images are ignored")

        let png = makePNG()
        try png.write(to: folder.appendingPathComponent("Folder.PNG"))
        try png.write(to: folder.appendingPathComponent("random.jpg"))
        XCTAssertEqual(LocalArtwork.folderImage(in: folder), png)
    }

    // MARK: Artwork store

    func testArtworkRequestsExistOnlyForRealFilesAndShareAnAlbumKey() throws {
        let folder = try temporaryFolder()
        let one = localTrack("1", title: "One", artist: "Test Artist", album: "Tagged Album", at: folder.appendingPathComponent("1.mp3"))
        let two = localTrack("2", title: "Two", artist: "Test Artist", album: "Tagged  Album!", at: folder.appendingPathComponent("2.mp3"))
        let store = ArtworkStore()
        let library = MusicCatalog(
            tracks: [one, two],
            albums: [MusicAlbum(id: "al", title: "Tagged Album", artistID: "a", artistName: "Test Artist", trackIDs: ["2", "1"], releaseYear: 0, accentHex: "#fff", artworkSeed: 1)],
            artists: [],
            playlists: [MusicPlaylist(id: "p", name: "P", description: "", trackIDs: ["1"], accentHex: "#fff", artworkSeed: 1)]
        )
        store.catalogProvider = { library }

        let first = try XCTUnwrap(store.request(for: .track(one)))
        let second = try XCTUnwrap(store.request(for: .track(two)))
        XCTAssertEqual(first.key, second.key, "tracks of one album share a cover")
        XCTAssertEqual(first.fileURL, one.playbackURL)

        let album = try XCTUnwrap(library.albums.first)
        XCTAssertEqual(store.request(for: .result(.album(album)))?.fileURL, two.playbackURL, "an album uses its first track's file")
        XCTAssertEqual(store.request(for: .result(.playlist(library.playlists[0])))?.fileURL, one.playbackURL)

        let demo = MockMusicData.tracks[0]
        XCTAssertNil(store.request(for: .track(demo)), "the fictional demo catalog is never looked up")
        XCTAssertNil(store.request(for: .result(.playlist(MockMusicData.playlists[0]))))
    }

    func testArtworkFallsBackFolderThenOnlineAndCaches() async throws {
        let folder = try temporaryFolder()
        let song = folder.appendingPathComponent("song.mp3")
        try Data("not real audio".utf8).write(to: song)
        let request = ArtworkRequest(key: "test artist|tagged album", artist: "Test Artist", album: "Tagged Album", title: "Song", fileURL: song)

        // 1. A cover.jpg beside the song wins and nothing is requested online.
        let counter = CallCounter()
        let store = ArtworkStore(online: StubArtworkFetcher(counter: counter, data: makePNG()), diskCache: ArtworkDiskCache(directory: nil))
        try makePNG().write(to: folder.appendingPathComponent("cover.jpg"))
        let local = await store.image(for: request)
        XCTAssertNotNil(local)
        XCTAssertEqual(counter.count, 0)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("cover.jpg"))

        // 2. With nothing local, the online provider is asked once; the second call comes from memory.
        let onlineCounter = CallCounter()
        let cacheDirectory = folder.appendingPathComponent("artwork-cache")
        let diskCache = ArtworkDiskCache(directory: cacheDirectory)
        let online = ArtworkStore(online: StubArtworkFetcher(counter: onlineCounter, data: makePNG()), diskCache: diskCache)
        let downloaded = await online.image(for: request)
        let again = await online.image(for: request)
        XCTAssertNotNil(downloaded)
        XCTAssertNotNil(again)
        XCTAssertEqual(onlineCounter.count, 1)

        // 3. A new store (a relaunch) finds it on disk without going online.
        let relaunchCounter = CallCounter()
        let relaunched = ArtworkStore(online: StubArtworkFetcher(counter: relaunchCounter, data: nil), diskCache: diskCache)
        let fromDisk = await relaunched.image(for: request)
        XCTAssertNotNil(fromDisk)
        XCTAssertEqual(relaunchCounter.count, 0)
    }

    func testArtworkOnlineLookupRespectsTheSettingAndTheTags() async throws {
        let folder = try temporaryFolder()
        let song = folder.appendingPathComponent("song.mp3")
        let counter = CallCounter()
        let store = ArtworkStore(online: StubArtworkFetcher(counter: counter, data: makePNG()))

        store.isOnlineEnabled = false
        let disabled = await store.image(for: ArtworkRequest(key: "a|b", artist: "Test Artist", album: "Tagged Album", title: nil, fileURL: song))
        XCTAssertNil(disabled)

        store.isOnlineEnabled = true
        let unknownArtist = await store.image(for: ArtworkRequest(key: "u|b", artist: "Unknown Artist", album: "Tagged Album", title: nil, fileURL: song))
        XCTAssertNil(unknownArtist)
        let noAlbum = await store.image(for: ArtworkRequest(key: "c|d", artist: "Test Artist", album: nil, title: nil, fileURL: song))
        XCTAssertNil(noAlbum)
        XCTAssertEqual(counter.count, 0, "nothing is sent when the setting is off or the tags are missing")

        // A miss is remembered until refresh(), which also makes views ask again.
        let revision = store.revision
        store.refresh()
        XCTAssertEqual(store.revision, revision + 1)
        let found = await store.image(for: ArtworkRequest(key: "a|b", artist: "Test Artist", album: "Tagged Album", title: nil, fileURL: song))
        XCTAssertNotNil(found)
        XCTAssertEqual(counter.count, 1)
    }

    func testOnlineServicesSettingsPersistAndNotify() {
        let defaults = isolatedDefaults()
        let settings = OnlineServicesSettings(defaults: defaults)
        XCTAssertTrue(settings.isLyricsEnabled)
        XCTAssertTrue(settings.isArtworkEnabled)

        var changes = 0
        settings.onChange = { changes += 1 }
        settings.setLyricsEnabled(false)
        settings.setLyricsEnabled(false)
        settings.setArtworkEnabled(false)
        XCTAssertEqual(changes, 2, "setting the same value again is not a change")

        let restored = OnlineServicesSettings(defaults: defaults)
        XCTAssertFalse(restored.isLyricsEnabled)
        XCTAssertFalse(restored.isArtworkEnabled)
    }

    // MARK: Contact / user-agent

    func testContactSettingPersistsAndFeedsTheUserAgent() {
        let defaults = isolatedDefaults()
        let settings = OnlineServicesSettings(defaults: defaults)

        settings.setContact("me@example.com")
        XCTAssertEqual(settings.contact, "me@example.com")
        XCTAssertTrue(AppIdentity.userAgent.contains("me@example.com"))
        XCTAssertTrue(AppIdentity.userAgent.hasPrefix("Dialtone/1.0 ("))

        // A new instance (a relaunch) loads it and applies it to the user-agent.
        let reloaded = OnlineServicesSettings(defaults: defaults)
        XCTAssertEqual(reloaded.contact, "me@example.com")
        XCTAssertTrue(AppIdentity.userAgent.contains("me@example.com"))
    }

    func testEmptyContactFallsBackToTheNeutralDefault() {
        let settings = OnlineServicesSettings(defaults: isolatedDefaults())
        settings.setContact("someone@example.com")
        settings.setContact("   ")
        XCTAssertEqual(settings.contact, "")
        XCTAssertTrue(AppIdentity.userAgent.contains(AppIdentity.defaultContact), "a blank contact does not leak the previous one")
        XCTAssertFalse(AppIdentity.userAgent.contains("someone@example.com"))
    }
}


/// Lets a test change what a stubbed lyrics service returns between lookups.
final class OutcomeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var currentResult: LyricsLookupResult
    private var currentError: Error?

    init(_ result: LyricsLookupResult) { currentResult = result }

    var result: LyricsLookupResult { lock.lock(); defer { lock.unlock() }; return currentResult }
    var error: Error? { lock.lock(); defer { lock.unlock() }; return currentError }
    func set(result: LyricsLookupResult) { lock.lock(); currentResult = result; currentError = nil; lock.unlock() }
    func set(error: Error) { lock.lock(); currentError = error; lock.unlock() }
}
