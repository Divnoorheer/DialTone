import XCTest
@testable import NativeRadio

/// Albums on disk: grouping by tags, matching with MusicBrainz, and merging.
@MainActor
final class AlbumMatchingTests: XCTestCase {
    // MARK: Helpers

    private func folder(_ path: String) -> URL { URL(fileURLWithPath: "/music/" + path, isDirectory: true) }

    private func candidate(
        album: String = "Album", albumArtist: String? = nil, compilation: Bool = false,
        artist: String, folder path: String = "Album"
    ) -> AlbumCandidate {
        AlbumCandidate(album: album, albumArtist: albumArtist, isCompilation: compilation, trackArtist: artist, folder: folder(path))
    }

    private func groups(_ items: [AlbumCandidate]) -> [[Int]] { AlbumGrouping.group(items) }

    // MARK: Grouping (the bug: songs by different artists ended up in different albums)

    func testFeaturedArtistsDoNotSplitAnAlbum() {
        let items = [
            candidate(artist: "Daft Punk"),
            candidate(artist: "Daft Punk feat. Pharrell Williams & Nile Rodgers"),
            candidate(artist: "Pharrell Williams"),
            candidate(artist: "Julian Casablancas")
        ]
        XCTAssertEqual(groups(items), [[0, 1, 2, 3]], "one folder, one album title: one album, whoever sings")
    }

    func testSameFolderSameTitleIsOneAlbumEvenWithUnrelatedArtists() {
        XCTAssertEqual(groups([candidate(artist: "A"), candidate(artist: "B"), candidate(artist: "C")]), [[0, 1, 2]])
    }

    func testAlbumArtistTagKeepsACompilationTogetherAcrossFolders() {
        let items = [
            candidate(album: "Pulp Fiction", albumArtist: "Various Artists", artist: "Dick Dale", folder: "OST/a"),
            candidate(album: "Pulp Fiction", albumArtist: "Various Artists", artist: "Kool & the Gang", folder: "OST/b"),
            candidate(album: "Pulp Fiction", albumArtist: "Various Artists", artist: "Dusty Springfield", folder: "Other")
        ]
        XCTAssertEqual(groups(items), [[0, 1, 2]])
    }

    func testVariousArtistsSpellingsAndTheCompilationFlagAllCountAsOne() {
        let items = [
            candidate(album: "Mix", albumArtist: "Various", artist: "A", folder: "x"),
            candidate(album: "Mix", albumArtist: "VA", artist: "B", folder: "y"),
            candidate(album: "Mix", albumArtist: nil, compilation: true, artist: "C", folder: "z")
        ]
        XCTAssertEqual(groups(items), [[0, 1, 2]])
    }

    func testDifferentAlbumArtistsWithTheSameTitleStayApart() {
        let items = [
            candidate(album: "Greatest Hits", albumArtist: "Queen", artist: "Queen", folder: "q"),
            candidate(album: "Greatest Hits", albumArtist: "ABBA", artist: "ABBA", folder: "q"),
        ]
        XCTAssertEqual(groups(items), [[0], [1]], "even in one folder, two different album artists are two albums")
    }

    func testSameTitleInDifferentFoldersWithDifferentArtistsStaysApart() {
        let items = [
            candidate(album: "Greatest Hits", artist: "Queen", folder: "Queen"),
            candidate(album: "Greatest Hits", artist: "ABBA", folder: "ABBA")
        ]
        XCTAssertEqual(groups(items), [[0], [1]])
    }

    func testSameArtistAcrossFoldersIsStillOneAlbum() {
        let items = [
            candidate(album: "Live", artist: "Band", folder: "Band/Live 1"),
            candidate(album: "Live", artist: "Band feat. Guest", folder: "Band/Live 2")
        ]
        XCTAssertEqual(groups(items), [[0, 1]], "they share an artist, as before")
    }

    func testDiscFoldersJoinAnAlbum() {
        let items = [
            candidate(album: "Big", artist: "A", folder: "Big/CD1"),
            candidate(album: "Big", artist: "B", folder: "Big/CD2"),
            candidate(album: "Big", artist: "C", folder: "Big/Disc 3"),
            candidate(album: "Big", artist: "D", folder: "Big/Bonus")
        ]
        XCTAssertEqual(groups(items), [[0, 1, 2], [3]], "CD1, CD2 and Disc 3 are one album; an unrelated folder is not")
        XCTAssertTrue(AlbumGrouping.isDiscFolderName("CD 1"))
        XCTAssertTrue(AlbumGrouping.isDiscFolderName("disc-02"))
        XCTAssertTrue(AlbumGrouping.isDiscFolderName("Volume 3"))
        XCTAssertFalse(AlbumGrouping.isDiscFolderName("Discography"))
        XCTAssertFalse(AlbumGrouping.isDiscFolderName("CDs of 1999"))
    }

    func testAnUntaggedSongJoinsTheTaggedAlbumInItsFolder() {
        let items = [
            candidate(album: "Album", albumArtist: "Band", artist: "Band", folder: "x"),
            candidate(album: "Album", albumArtist: nil, artist: "Someone Else", folder: "x")
        ]
        XCTAssertEqual(groups(items), [[0, 1]])
    }

    func testAnAlbumNeverMergesTwoDifferentAlbumArtistsThroughAMiddleman() {
        // An untagged song in the same folder matches both, but joining both would put Queen and ABBA in one album.
        let items = [
            candidate(album: "Hits", albumArtist: "Queen", artist: "Queen", folder: "x"),
            candidate(album: "Hits", albumArtist: nil, artist: "Queen", folder: "x"),
            candidate(album: "Hits", albumArtist: "ABBA", artist: "ABBA", folder: "x")
        ]
        let result = groups(items)
        XCTAssertEqual(result.count, 2)
        XCTAssertFalse(result.contains { $0.contains(0) && $0.contains(2) }, "Queen and ABBA are never in one album")
    }

    func testTitleMatchingIgnoresCaseAndBracketedEditionNames() {
        let items = [candidate(album: "Random Access Memories", artist: "A"), candidate(album: "RANDOM ACCESS MEMORIES (Deluxe Edition)", artist: "B")]
        XCTAssertEqual(groups(items), [[0, 1]])
    }

    func testGroupsKeepOrderOfFirstAppearance() {
        let items = [candidate(album: "B", artist: "x", folder: "b"), candidate(album: "A", artist: "y", folder: "a"), candidate(album: "B", artist: "x", folder: "b")]
        XCTAssertEqual(groups(items), [[0, 2], [1]])
    }

    // MARK: Artists

    func testPrimaryArtistsSplitFeaturedCredits() {
        XCTAssertEqual(AlbumGrouping.primaryArtists(of: "Daft Punk feat. Pharrell Williams & Nile Rodgers"), ["daft punk", "pharrell williams", "nile rodgers"])
        XCTAssertEqual(AlbumGrouping.primaryArtists(of: "A ft. B, C; D / E"), ["a", "b", "c", "d", "e"])
        XCTAssertEqual(AlbumGrouping.primaryArtists(of: "Unknown Artist"), [])
        XCTAssertEqual(AlbumGrouping.primaryArtists(of: "Simon & Garfunkel"), ["simon", "garfunkel"], "joined names are both counted, which only makes grouping more willing to merge")
    }

    func testDisplayArtistPrefersTheTagThenTheMainActThenVariousArtists() {
        XCTAssertEqual(AlbumGrouping.displayArtist(for: [candidate(albumArtist: "Daft Punk", artist: "Pharrell")]), "Daft Punk")
        XCTAssertEqual(AlbumGrouping.displayArtist(for: [candidate(albumArtist: "VA", artist: "x")]), "Various Artists")
        XCTAssertEqual(AlbumGrouping.displayArtist(for: [candidate(compilation: true, artist: "x")]), "Various Artists")

        let daftPunk = [
            candidate(artist: "Daft Punk"), candidate(artist: "Daft Punk feat. Pharrell Williams"),
            candidate(artist: "Daft Punk & Pharrell Williams"), candidate(artist: "Daft Punk feat. Julian Casablancas")
        ]
        XCTAssertEqual(AlbumGrouping.displayArtist(for: daftPunk), "Daft Punk", "a guest on one song does not change whose album it is")

        XCTAssertEqual(AlbumGrouping.displayArtist(for: [candidate(artist: "A"), candidate(artist: "B"), candidate(artist: "C")]), "Various Artists")
        XCTAssertEqual(AlbumGrouping.displayArtist(for: [candidate(artist: "Unknown Artist")]), "Unknown Artist")
        XCTAssertEqual(AlbumGrouping.displayArtist(for: []), "Unknown Artist")
    }

    func testCompilationFlagValues() {
        for value in ["1", "true", "TRUE", " yes ", "y"] { XCTAssertTrue(LocalFolderMusicProvider.isTrue(value), value) }
        for value in ["0", "false", "", "no", "2"] { XCTAssertFalse(LocalFolderMusicProvider.isTrue(value), value) }
    }

    // MARK: Catalog from scanned tracks

    private func raw(_ title: String, artist: String, album: String, albumArtist: String? = nil, folder: String, compilation: Bool = false, hasAlbumTag: Bool = true) -> LocalFolderMusicProvider.RawTrack {
        LocalFolderMusicProvider.RawTrack(
            url: folder_(folder).appendingPathComponent(title + ".flac"), title: title, artist: artist, album: album,
            albumArtist: albumArtist, isCompilation: compilation, hasAlbumTag: hasAlbumTag, genre: "x", duration: 200
        )
    }

    private func folder_(_ path: String) -> URL { URL(fileURLWithPath: "/music/" + path, isDirectory: true) }

    func testCatalogPutsSongsByDifferentArtistsInOneAlbum() throws {
        let catalog = LocalFolderMusicProvider.makeCatalog(from: [
            raw("Give Life Back to Music", artist: "Daft Punk", album: "Random Access Memories", folder: "RAM"),
            raw("Get Lucky", artist: "Daft Punk feat. Pharrell Williams & Nile Rodgers", album: "Random Access Memories", folder: "RAM"),
            raw("Misirlou", artist: "Dick Dale", album: "Pulp Fiction", albumArtist: "Various Artists", folder: "PF")
        ], root: folder_(""))

        XCTAssertEqual(catalog.albums.count, 2)
        let ram = try XCTUnwrap(catalog.albums.first { $0.title == "Random Access Memories" })
        XCTAssertEqual(ram.trackIDs.count, 2)
        XCTAssertEqual(ram.artistName, "Daft Punk")
        XCTAssertEqual(Set(catalog.tracks.filter { $0.albumTitle == "Random Access Memories" }.map(\.albumID)), [ram.id], "every song points at the album")
        XCTAssertEqual(catalog.albums.first { $0.title == "Pulp Fiction" }?.artistName, "Various Artists")
    }

    func testAlbumIDsAreStableAndDistinct() {
        let tracks = [
            raw("a", artist: "Queen", album: "Greatest Hits", folder: "Queen"),
            raw("b", artist: "ABBA", album: "Greatest Hits", folder: "ABBA")
        ]
        let first = LocalFolderMusicProvider.makeCatalog(from: tracks, root: folder_(""))
        let second = LocalFolderMusicProvider.makeCatalog(from: tracks, root: folder_(""))
        XCTAssertEqual(first.albums.map(\.id), second.albums.map(\.id))
        XCTAssertEqual(Set(first.albums.map(\.id)).count, 2, "two different albums with one title get different IDs")
    }

    func testAlbumsWithoutAnAlbumTagAreMarked() {
        let catalog = LocalFolderMusicProvider.makeCatalog(from: [
            raw("a", artist: "X", album: "FolderName", folder: "FolderName", hasAlbumTag: false),
            raw("b", artist: "X", album: "Tagged", folder: "T")
        ], root: folder_(""))
        XCTAssertEqual(catalog.albums.first { $0.title == "FolderName" }?.isTagged, false)
        XCTAssertEqual(catalog.albums.first { $0.title == "Tagged" }?.isTagged, true)
    }

    // MARK: MusicBrainz matcher (response shapes copied from live MusicBrainz responses)

    private nonisolated static func recording(_ title: String, score: Int = 100, releases: [(title: String, group: String, groupTitle: String, type: String)]) -> String {
        let list = releases.map {
            #"{"id":"r-\#($0.group)","title":"\#($0.title)","release-group":{"id":"\#($0.group)","title":"\#($0.groupTitle)","primary-type":"\#($0.type)"}}"#
        }.joined(separator: ",")
        return #"{"id":"rec","score":\#(score),"title":"\#(title)","releases":[\#(list)]}"#
    }

    /// The song a recording search is for, taken from `recording:"<song>" AND release:"<album>"`.
    private nonisolated static func songAsked(in request: URLRequest) -> String {
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "query" }?.value ?? ""
        guard let start = query.range(of: "recording:\""), let end = query.range(of: "\" AND release:") else { return "" }
        return String(query[start.upperBound..<end.lowerBound])
    }

    private nonisolated static func search(_ recordings: [String]) -> String { #"{"created":"x","count":\#(recordings.count),"offset":0,"recordings":[\#(recordings.joined(separator: ","))]}"# }

    private nonisolated static func groupLookup(_ id: String, title: String, credit: String, secondary: [String] = []) -> String {
        let types = secondary.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"id":"\#(id)","title":"\#(title)","primary-type":"Album","secondary-types":[\#(types)],"artist-credit":[{"name":"\#(credit)","joinphrase":"","artist":{"name":"\#(credit)"}}]}"#
    }

    private func matcher(_ handler: @escaping @Sendable (URLRequest) -> StubFetcher.Reply) -> (MusicBrainzAlbumMatcher, StubFetcher) {
        let fetcher = StubFetcher(handler)
        return (MusicBrainzAlbumMatcher(fetcher: fetcher, minimumInterval: .zero), fetcher)
    }

    func testMatcherIdentifiesAnAlbumByItsSongsNotByTheirArtists() async throws {
        let (matcher, fetcher) = matcher { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/ws/2/release-group/") { return .json(Self.groupLookup("rg-ram", title: "Random Access Memories", credit: "Daft Punk")) }
            let song = Self.songAsked(in: request)
            return .json(Self.search([Self.recording(song, releases: [("Random Access Memories", "rg-ram", "Random Access Memories", "Album")])]))
        }

        let identity = try await matcher.identify(AlbumMatchRequest(albumTitle: "Random Access Memories", trackTitles: ["Get Lucky", "Instant Crush", "Lose Yourself to Dance", "Doin' It Right"]))

        XCTAssertEqual(identity?.releaseGroupID, "rg-ram")
        XCTAssertEqual(identity?.title, "Random Access Memories")
        XCTAssertEqual(identity?.artist, "Daft Punk")
        XCTAssertEqual(identity?.isCompilation, false)
        let searches = fetcher.requests.filter { $0.url?.path == "/ws/2/recording" }
        XCTAssertEqual(searches.count, MusicBrainzAlbumMatcher.sampleSize, "a few songs are sampled, not every one")
        for request in searches {
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "query" }?.value ?? ""
            XCTAssertFalse(query.contains("artist:"), "the track artist is deliberately not part of the search: \(query)")
            XCTAssertTrue(query.contains(#"release:"Random Access Memories""#))
        }
    }

    func testMatcherRecognisesACompilationAsVariousArtists() async throws {
        let (matcher, _) = matcher { request in
            if request.url?.absoluteString.contains("/ws/2/release-group/") == true {
                return .json(Self.groupLookup("rg-pulp", title: "Pulp Fiction: Music From the Motion Picture", credit: "Various Artists", secondary: ["Soundtrack"]))
            }
            let song = Self.songAsked(in: request)
            let heard = song == "Misirlou" ? "Misirlou (single version)" : song // the real recording carries a version suffix
            return .json(Self.search([Self.recording(heard, releases: [("Pulp Fiction: Music From the Motion Picture", "rg-pulp", "Pulp Fiction: Music From the Motion Picture", "Album")])]))
        }
        // Different artists on every song, none of them the album artist.
        let identity = try await matcher.identify(AlbumMatchRequest(albumTitle: "Pulp Fiction", trackTitles: ["Misirlou", "Jungle Boogie"]))
        XCTAssertEqual(identity?.releaseGroupID, "rg-pulp")
        XCTAssertEqual(identity?.artist, "Various Artists")
        XCTAssertEqual(identity?.isCompilation, true)
    }

    func testMatcherNeedsTwoSongsToAgreeOnALargerAlbum() async throws {
        // Only one of three sampled songs is found on the release group: not enough to trust.
        let calls = CallCounter()
        let (matcher, _) = matcher { request in
            let query = request.url?.absoluteString ?? ""
            if query.contains("/ws/2/release-group/") { return .json(Self.groupLookup("rg", title: "Album", credit: "Band")) }
            calls.increment()
            return calls.count == 1
                ? .json(Self.search([Self.recording("Song One", releases: [("Album", "rg", "Album", "Album")])]))
                : .json(Self.search([]))
        }
        let identity = try await matcher.identify(AlbumMatchRequest(albumTitle: "Album", trackTitles: ["Song One", "Song Two", "Song Three"]))
        XCTAssertNil(identity)
    }

    func testMatcherAcceptsASingleSongForATinyAlbum() async throws {
        let (matcher, _) = matcher { request in
            if request.url?.absoluteString.contains("/ws/2/release-group/") == true { return .json(Self.groupLookup("rg", title: "Tiny", credit: "Band")) }
            return .json(Self.search([Self.recording("Only Song", releases: [("Tiny", "rg", "Tiny", "Album")])]))
        }
        let identity = try await matcher.identify(AlbumMatchRequest(albumTitle: "Tiny", trackTitles: ["Only Song"]))
        XCTAssertEqual(identity?.releaseGroupID, "rg")
    }

    func testMatcherIgnoresWrongSongsLowScoresSinglesAndOtherAlbums() async throws {
        let responses = [
            Self.recording("Interview / Song", releases: [("Album", "rg-interview", "Album", "Album")]),                      // a different song
            Self.recording("Song", score: 40, releases: [("Album", "rg-low", "Album", "Album")]),                              // weak match
            Self.recording("Song", releases: [("Album", "rg-single", "Album", "Single")]),                                    // a single, not an album
            Self.recording("Song", releases: [("Some Other Record", "rg-other", "Some Other Record", "Album")])               // different album title
        ]
        let (matcher, _) = matcher { _ in .json(Self.search(responses)) }
        let identity = try await matcher.identify(AlbumMatchRequest(albumTitle: "Album", trackTitles: ["Song"]))
        XCTAssertNil(identity)
    }

    func testMatcherPrefersTheReleaseGroupMostSongsAgreeOn() async throws {
        let (matcher, _) = matcher { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/ws/2/release-group/rg-best") { return .json(Self.groupLookup("rg-best", title: "Album", credit: "Band")) }
            // Every song is on "rg-best". Only the first is also on a reissue, which gets one vote against three.
            let song = Self.songAsked(in: request)
            var releases = [("Album", "rg-best", "Album", "Album")]
            if song == "First Song Title" { releases.append(("Album", "rg-reissue", "Album", "Album")) }
            return .json(Self.search([Self.recording(song, releases: releases)]))
        }
        let identity = try await matcher.identify(AlbumMatchRequest(albumTitle: "Album", trackTitles: ["First Song Title", "Second Song Title", "Third Song Title"]))
        XCTAssertEqual(identity?.releaseGroupID, "rg-best")
    }

    func testMatcherReportsNetworkProblemsAndSkipsEmptyRequests() async throws {
        let (limited, _) = matcher { _ in StubFetcher.Reply(status: 503, body: Data(), headers: ["Retry-After": "2"]) }
        do {
            _ = try await limited.identify(AlbumMatchRequest(albumTitle: "Album", trackTitles: ["Song"]))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? OnlineServiceError, .rateLimited(retryAfter: 2))
        }

        let (silent, fetcher) = matcher { _ in .json("{}") }
        let noTracks = try await silent.identify(AlbumMatchRequest(albumTitle: "Album", trackTitles: []))
        let noTitle = try await silent.identify(AlbumMatchRequest(albumTitle: "   ", trackTitles: ["Song"]))
        XCTAssertNil(noTracks)
        XCTAssertNil(noTitle)
        XCTAssertTrue(fetcher.requests.isEmpty, "nothing is sent when there is nothing to ask")
    }

    func testSampleSelectionPrefersLongDistinctTitles() {
        XCTAssertEqual(MusicBrainzAlbumMatcher.pickSamples(from: ["Hi", "A Much Longer Title", "hi", "Medium Title", "Another Long One", "  "]).count, 3)
        XCTAssertEqual(MusicBrainzAlbumMatcher.pickSamples(from: ["Hi", "A Much Longer Title", "hi", "Medium Title", "Another Long One"]).first, "A Much Longer Title")
        XCTAssertEqual(MusicBrainzAlbumMatcher.pickSamples(from: ["Same", "same", "SAME"]), ["Same"])
        XCTAssertTrue(MusicBrainzAlbumMatcher.pickSamples(from: []).isEmpty)
    }

    // MARK: Cache

    func testAlbumCacheRemembersMatchesAndMissesFor14Days() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("albums-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let cache = AlbumMatchCache(fileURL: file)
        let request = AlbumMatchRequest(albumTitle: "Album", trackTitles: ["B", "A"])
        let key = AlbumMatchCache.key(for: request)
        XCTAssertEqual(cache.lookup(key), .unknown)

        let identity = AlbumIdentity(releaseGroupID: "rg", title: "Album", artist: "Band", isCompilation: false)
        cache.store(identity, for: key)
        XCTAssertEqual(AlbumMatchCache(fileURL: file).lookup(key), .matched(identity), "survives a relaunch")
        XCTAssertEqual(AlbumMatchCache.key(for: AlbumMatchRequest(albumTitle: "ALBUM", trackTitles: ["a", "b"])), key, "order and case do not matter")
        XCTAssertNotEqual(AlbumMatchCache.key(for: AlbumMatchRequest(albumTitle: "Album", trackTitles: ["A", "B", "C"])), key, "a changed track list is a new question")

        let missKey = "miss"
        let now = Date()
        cache.store(nil, for: missKey, now: now)
        XCTAssertEqual(cache.lookup(missKey, now: now.addingTimeInterval(3600)), .noMatch)
        XCTAssertEqual(cache.lookup(missKey, now: now.addingTimeInterval(15 * 24 * 3600)), .unknown, "a miss is retried after two weeks")

        cache.clear()
        XCTAssertEqual(cache.lookup(key), .unknown)
        XCTAssertEqual(AlbumMatchCache(fileURL: nil).lookup(key), .unknown)
    }

    // MARK: Refiner

    private func scanned() -> MusicCatalog {
        LocalFolderMusicProvider.makeCatalog(from: [
            raw("Get Lucky", artist: "Daft Punk feat. Pharrell Williams", album: "Random Access Memories", folder: "A"),
            // A different spelling in another folder with another artist: tags alone cannot tell this is the same album.
            raw("Instant Crush", artist: "Julian Casablancas", album: "Random Access Memories - Daft Punk", folder: "B"),
            raw("Misirlou", artist: "Dick Dale", album: "Pulp Fiction", folder: "C"),
            raw("Lonely", artist: "Someone", album: "Unmatched", folder: "D")
        ], root: folder_(""))
    }

    func testRefinerMergesAlbumsThatResolveToOneReleaseGroup() throws {
        let catalog = scanned()
        let ramA = try XCTUnwrap(catalog.albums.first { $0.title == "Random Access Memories" })
        let ramB = try XCTUnwrap(catalog.albums.first { $0.title == "Random Access Memories - Daft Punk" })
        XCTAssertNotEqual(ramA.id, ramB.id, "the scan alone keeps these two apart; that is what the online match is for")
        let identity = AlbumIdentity(releaseGroupID: "rg-ram", title: "Random Access Memories", artist: "Daft Punk", isCompilation: false)

        let refined = AlbumRefiner.refine(catalog, identities: [ramA.id: identity, ramB.id: identity])

        XCTAssertEqual(refined.albums.count, 3, "two albums became one")
        let merged = try XCTUnwrap(refined.albums.first { $0.musicBrainzID == "rg-ram" })
        XCTAssertEqual(merged.title, "Random Access Memories")
        XCTAssertEqual(merged.artistName, "Daft Punk")
        XCTAssertEqual(Set(merged.trackIDs), Set(ramA.trackIDs + ramB.trackIDs))
        XCTAssertEqual(refined.tracks.filter { $0.albumID == merged.id }.count, 2)
        XCTAssertEqual(Set(refined.tracks.filter { $0.albumID == merged.id }.map(\.albumTitle)), ["Random Access Memories"])
        XCTAssertEqual(refined.tracks.map(\.id), catalog.tracks.map(\.id), "songs keep their IDs, so playlists and favorites are untouched")
        XCTAssertEqual(refined.albums.first { $0.title == "Unmatched" }, catalog.albums.first { $0.title == "Unmatched" }, "unmatched albums are left alone")
    }

    func testRefinerWithNothingToApplyChangesNothing() {
        let catalog = scanned()
        XCTAssertEqual(AlbumRefiner.refine(catalog, identities: [:]), catalog)
    }

    func testRefinerAppliesACanonicalNameToASingleAlbum() throws {
        let catalog = scanned()
        let pulp = try XCTUnwrap(catalog.albums.first { $0.title == "Pulp Fiction" })
        let identity = AlbumIdentity(releaseGroupID: "rg-pulp", title: "Pulp Fiction: Music From the Motion Picture", artist: "Various Artists", isCompilation: true)

        let refined = AlbumRefiner.refine(catalog, identities: [pulp.id: identity])

        let album = try XCTUnwrap(refined.albums.first { $0.musicBrainzID == "rg-pulp" })
        XCTAssertEqual(album.title, "Pulp Fiction: Music From the Motion Picture")
        XCTAssertEqual(album.artistName, "Various Artists")
        XCTAssertEqual(refined.tracks.first { $0.title == "Misirlou" }?.albumTitle, album.title)
        XCTAssertEqual(refined.albums.count, catalog.albums.count)
    }

    func testRefinedAlbumIDIsStableAcrossRuns() throws {
        let catalog = scanned()
        let album = try XCTUnwrap(catalog.albums.first)
        let identity = AlbumIdentity(releaseGroupID: "rg-x", title: "T", artist: "A", isCompilation: false)
        let one = AlbumRefiner.refine(catalog, identities: [album.id: identity]).albums.first { $0.musicBrainzID == "rg-x" }?.id
        let two = AlbumRefiner.refine(catalog, identities: [album.id: identity]).albums.first { $0.musicBrainzID == "rg-x" }?.id
        XCTAssertNotNil(one)
        XCTAssertEqual(one, two)
    }

    // MARK: Controller

    private struct StubMatcher: OnlineAlbumMatching {
        let counter: CallCounter
        let handler: @Sendable (AlbumMatchRequest) async throws -> AlbumIdentity?
        func identify(_ request: AlbumMatchRequest) async throws -> AlbumIdentity? {
            counter.increment()
            return try await handler(request)
        }
    }

    private func makeController(folder: URL, matcher: OnlineAlbumMatching?, cache: AlbumMatchCache = AlbumMatchCache(fileURL: nil), settings: OnlineServicesSettings = OnlineServicesSettings(defaults: nil)) throws -> (MusicOverlayController, MusicSourceSettings) {
        let defaultsName = "NRAlbumTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        addTeardownBlock { defaults.removePersistentDomain(forName: defaultsName) }
        let source = MusicSourceSettings(defaults: defaults)
        let controller = MusicOverlayController(
            sourceSettings: source, onlineSettings: settings, audio: FakeAudioPlayback(), albumMatcher: matcher, albumCache: cache
        )
        source.select(.localFolder)
        source.setLocalFolder(folder)
        return (controller, source)
    }

    private func writeSilentWAV(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        data.append(Data("RIFF".utf8)); u32(36 + 8000); data.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(8000); u32(8000); u16(1); u16(8)
        data.append(Data("data".utf8)); u32(8000); data.append(Data(repeating: 128, count: 8000))
        try data.write(to: url)
    }

    private func libraryFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NRAlbums-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        // WAV files carry no tags, so each folder becomes one album named after the folder.
        for album in ["Album One", "Album Two"] {
            for song in ["a", "b"] { try writeSilentWAV(root.appendingPathComponent("\(album)/\(album) \(song).wav")) }
        }
        return root
    }

    func testControllerStartsOutWithoutMatchingWhenThereIsNoMatcher() async throws {
        let (controller, _) = try makeController(folder: try libraryFolder(), matcher: nil)
        await controller.waitForReload()
        XCTAssertEqual(controller.albumMatchStatus, .off)
        XCTAssertEqual(controller.catalog.albums.count, 2)
    }

    func testUntaggedFolderAlbumsAreNotSentOnline() async throws {
        let counter = CallCounter()
        let matcher = StubMatcher(counter: counter) { _ in nil }
        let (controller, _) = try makeController(folder: try libraryFolder(), matcher: matcher)
        await controller.waitForReload()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(counter.count, 0, "an album that only has a folder name has nothing worth asking MusicBrainz about")
        XCTAssertEqual(controller.albumMatchStatus, .off)
    }

    // MARK: Controller flow with tagged albums

    /// Two albums by two spellings that a scan cannot join, plus one unrelated album.
    private func taggedCatalog() -> MusicCatalog {
        LocalFolderMusicProvider.makeCatalog(from: [
            raw("Get Lucky", artist: "Daft Punk feat. Pharrell Williams", album: "Random Access Memories", folder: "A"),
            raw("Instant Crush", artist: "Julian Casablancas", album: "Random Access Memories - Daft Punk", folder: "B"),
            raw("Misirlou", artist: "Dick Dale", album: "Pulp Fiction", folder: "C")
        ], root: folder_(""))
    }

    private func ramIdentity() -> AlbumIdentity {
        AlbumIdentity(releaseGroupID: "rg-ram", title: "Random Access Memories", artist: "Daft Punk", isCompilation: false)
    }

    /// A controller in "local folder" mode that has just finished scanning `catalog`.
    private func controllerWithScan(
        _ catalog: MusicCatalog, matcher: OnlineAlbumMatching?, cache: AlbumMatchCache = AlbumMatchCache(fileURL: nil),
        online: OnlineServicesSettings = OnlineServicesSettings(defaults: nil)
    ) throws -> MusicOverlayController {
        let defaultsName = "NRAlbumFlow.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        addTeardownBlock { defaults.removePersistentDomain(forName: defaultsName) }
        let source = MusicSourceSettings(defaults: defaults)
        source.select(.localFolder)
        let controller = MusicOverlayController(
            sourceSettings: source, onlineSettings: online, audio: FakeAudioPlayback(), albumMatcher: matcher, albumCache: cache
        )
        controller.applyCatalog(catalog, lyrics: EmptyLyricsProvider())
        return controller
    }

    func testBackgroundMatchingMergesAlbumsAndRemembersTheResult() async throws {
        let counter = CallCounter()
        let identity = ramIdentity()
        let matcher = StubMatcher(counter: counter) { request in
            request.albumTitle.hasPrefix("Random Access Memories") ? identity : nil
        }
        let cache = AlbumMatchCache(fileURL: nil)
        let scan = taggedCatalog()
        XCTAssertEqual(scan.albums.count, 3)

        let controller = try controllerWithScan(scan, matcher: matcher, cache: cache)
        controller.startAlbumMatching()
        XCTAssertEqual(controller.albumMatchStatus, .matching(done: 0, total: 3))
        await controller.waitForAlbumMatching()

        XCTAssertEqual(counter.count, 3, "each album is looked up once")
        XCTAssertEqual(controller.catalog.albums.count, 2, "the two spellings became one album")
        let merged = try XCTUnwrap(controller.catalog.albums.first { $0.musicBrainzID == "rg-ram" })
        XCTAssertEqual(merged.title, "Random Access Memories")
        XCTAssertEqual(merged.artistName, "Daft Punk")
        XCTAssertEqual(merged.trackIDs.count, 2)
        XCTAssertEqual(controller.albumMatchStatus, .done(matched: 2, total: 3))

        // A second run (the next launch) is answered from the cache, with no questions asked.
        let again = try controllerWithScan(scan, matcher: matcher, cache: cache)
        again.startAlbumMatching()
        XCTAssertEqual(counter.count, 3, "no new lookups")
        XCTAssertEqual(again.catalog.albums.count, 2, "the merged album appears immediately")
        XCTAssertEqual(again.albumMatchStatus, .done(matched: 2, total: 3))
        await again.waitForAlbumMatching()
    }

    func testMergingKeepsTheSelectedAlbumSelected() async throws {
        let identity = ramIdentity()
        let matcher = StubMatcher(counter: CallCounter()) { request in request.albumTitle == "Pulp Fiction" ? nil : identity }
        let controller = try controllerWithScan(taggedCatalog(), matcher: matcher)
        controller.selectCategory(.albums)
        let pulp = try XCTUnwrap(controller.currentBrowseResults.firstIndex { $0.title == "Pulp Fiction" })
        controller.select(index: pulp)
        XCTAssertEqual(controller.selectedBrowseResult?.title, "Pulp Fiction")

        controller.startAlbumMatching()
        await controller.waitForAlbumMatching()

        XCTAssertEqual(controller.currentBrowseResults.count, 2)
        XCTAssertEqual(controller.selectedBrowseResult?.title, "Pulp Fiction", "albums merging around it must not move the carousel off what you were looking at")
        XCTAssertEqual(controller.navigationState.destination, .albums)
    }

    func testMatchingDoesNotDisturbPlaybackOrPlaylists() async throws {
        let identity = ramIdentity()
        let matcher = StubMatcher(counter: CallCounter()) { _ in identity }
        let scan = taggedCatalog()
        let controller = try controllerWithScan(scan, matcher: matcher)
        let song = try XCTUnwrap(scan.tracks.first { $0.title == "Instant Crush" })
        controller.selectTrack(song)

        controller.startAlbumMatching()
        await controller.waitForAlbumMatching()

        XCTAssertEqual(controller.playerState.currentTrack?.id, song.id)
        XCTAssertTrue(controller.playerState.isPlaying)
        XCTAssertEqual(controller.catalog.tracks.map(\.id), scan.tracks.map(\.id), "song IDs never change")
        XCTAssertEqual(controller.catalog.tracks.first { $0.id == song.id }?.albumTitle, "Random Access Memories")
    }

    func testTurningTheSettingOffRestoresTheScannedAlbumsAndStopsAsking() async throws {
        let counter = CallCounter()
        let identity = ramIdentity()
        let matcher = StubMatcher(counter: counter) { _ in identity }
        let online = OnlineServicesSettings(defaults: nil)
        let scan = taggedCatalog()
        let controller = try controllerWithScan(scan, matcher: matcher, online: online)
        controller.startAlbumMatching()
        await controller.waitForAlbumMatching()
        XCTAssertEqual(controller.catalog.albums.count, 1)

        online.setAlbumMatchingEnabled(false)

        XCTAssertEqual(controller.albumMatchStatus, .off)
        XCTAssertEqual(controller.catalog, scan, "back to grouping by tags alone")
        let asked = counter.count
        controller.startAlbumMatching()
        XCTAssertEqual(counter.count, asked, "nothing is sent while the setting is off")
    }

    func testNetworkErrorsAreNotRememberedSoTheyAreRetried() async throws {
        let counter = CallCounter()
        let matcher = StubMatcher(counter: counter) { _ in throw OnlineServiceError.http(500) }
        let cache = AlbumMatchCache(fileURL: nil)
        let controller = try controllerWithScan(taggedCatalog(), matcher: matcher, cache: cache)

        controller.startAlbumMatching()
        await controller.waitForAlbumMatching()

        XCTAssertEqual(counter.count, 3)
        XCTAssertEqual(controller.catalog.albums.count, 3, "a failed lookup leaves the album exactly as scanned")
        let request = AlbumMatchRequest(albumTitle: "Pulp Fiction", trackTitles: ["Misirlou"])
        XCTAssertEqual(cache.lookup(AlbumMatchCache.key(for: request)), .unknown, "an outage must not be remembered as 'no match'")
    }

    func testAlbumsMusicBrainzDoesNotKnowAreRememberedAsMisses() async throws {
        let counter = CallCounter()
        let matcher = StubMatcher(counter: counter) { _ in nil }
        let cache = AlbumMatchCache(fileURL: nil)
        let scan = taggedCatalog()
        let controller = try controllerWithScan(scan, matcher: matcher, cache: cache)
        controller.startAlbumMatching()
        await controller.waitForAlbumMatching()
        XCTAssertEqual(counter.count, 3)
        XCTAssertEqual(controller.albumMatchStatus, .done(matched: 0, total: 3))

        let again = try controllerWithScan(scan, matcher: matcher, cache: cache)
        again.startAlbumMatching()
        await again.waitForAlbumMatching()
        XCTAssertEqual(counter.count, 3, "a known miss is not asked again")
    }

    func testAlbumsWithoutAnAlbumTagAreNeverSentOnline() async throws {
        let counter = CallCounter()
        let matcher = StubMatcher(counter: counter) { _ in nil }
        let catalog = LocalFolderMusicProvider.makeCatalog(from: [
            raw("a", artist: "X", album: "SomeFolder", folder: "SomeFolder", hasAlbumTag: false)
        ], root: folder_(""))
        let controller = try controllerWithScan(catalog, matcher: matcher)
        controller.startAlbumMatching()
        await controller.waitForAlbumMatching()
        XCTAssertEqual(counter.count, 0)
        XCTAssertEqual(controller.albumMatchStatus, .off)
    }

    func testMatchingIsOnlyDoneForLocalFiles() async throws {
        let counter = CallCounter()
        let matcher = StubMatcher(counter: counter) { _ in nil }
        let controller = MusicOverlayController(audio: FakeAudioPlayback(), albumMatcher: matcher)
        controller.startAlbumMatching()
        await controller.waitForAlbumMatching()
        XCTAssertEqual(counter.count, 0, "the fictional demo catalog is never looked up")
        XCTAssertEqual(controller.albumMatchStatus, .off)
    }

    func testArtworkUsesTheAlbumArtistAndTheMatchedReleaseGroup() async throws {
        let identity = ramIdentity()
        let controller = try controllerWithScan(taggedCatalog(), matcher: StubMatcher(counter: CallCounter()) { _ in identity })
        controller.startAlbumMatching()
        await controller.waitForAlbumMatching()

        let track = try XCTUnwrap(controller.catalog.tracks.first { $0.title == "Instant Crush" })
        let request = try XCTUnwrap(controller.artwork.request(for: .track(track)))
        XCTAssertEqual(request.artist, "Daft Punk", "the album artist, not the featured track artist Julian Casablancas")
        XCTAssertEqual(request.releaseGroupID, "rg-ram", "the cover is fetched directly, with no search")
        XCTAssertEqual(request.album, "Random Access Memories")

        let sibling = try XCTUnwrap(controller.catalog.tracks.first { $0.title == "Get Lucky" })
        XCTAssertEqual(controller.artwork.request(for: .track(sibling))?.key, request.key, "both songs share one cover")
    }

    func testArtworkFetchesTheMatchedReleaseGroupDirectly() async throws {
        let fetcher = StubFetcher { request in
            request.url?.host == "coverartarchive.org" ? StubFetcher.Reply(status: 200, body: makePNG()) : .json("{}", status: 500)
        }
        let provider = MusicBrainzArtworkProvider(fetcher: fetcher, minimumInterval: .zero)

        let data = try await provider.artwork(artist: "Daft Punk", album: "Random Access Memories", releaseGroupID: "rg-ram")

        XCTAssertNotNil(data)
        XCTAssertEqual(fetcher.requests.count, 1, "no MusicBrainz search is needed once the release group is known")
        XCTAssertEqual(fetcher.requests.first?.url?.absoluteString, "https://coverartarchive.org/release-group/rg-ram/front-500")
    }

    // MARK: Opening an album shows all of its songs

    /// A 34-song compilation like a downloaded soundtrack: every song by a different artist, one album-artist tag.
    private func soundtrackCatalog(songs: Int = 34) -> MusicCatalog {
        LocalFolderMusicProvider.makeCatalog(
            from: (1...songs).map { number in
                raw(String(format: "Song %02d", number), artist: "Artist \(number)", album: "The Album", albumArtist: "The Soundtrack", folder: "Downloads")
            } + [raw("Other", artist: "Someone", album: "Another Album", folder: "Elsewhere")],
            root: folder_("")
        )
    }

    func testAnAlbumByManyArtistsIsOneAlbumWithEverySong() throws {
        let catalog = soundtrackCatalog()
        XCTAssertEqual(catalog.albums.count, 2)
        let album = try XCTUnwrap(catalog.albums.first { $0.title == "The Album" })
        XCTAssertEqual(album.trackIDs.count, 34, "34 songs by 34 artists were once 33 albums")
        XCTAssertEqual(album.artistName, "The Soundtrack")
    }

    func testOpeningAnAlbumListsAllItsSongsInsteadOfPlayingOne() throws {
        let catalog = soundtrackCatalog()
        let controller = MusicOverlayController(catalog: catalog, lyricsProvider: EmptyLyricsProvider(), audio: FakeAudioPlayback())
        controller.selectCategory(.albums)
        let index = try XCTUnwrap(controller.currentBrowseResults.firstIndex { $0.title == "The Album" })
        controller.select(index: index)
        let before = controller.playerState.currentTrack?.id

        controller.confirmSelection()

        XCTAssertEqual(controller.navigationState.destination, .playlistDetail)
        XCTAssertEqual(controller.selectedPlaylistTracks.count, 34, "every song is listed")
        XCTAssertEqual(controller.currentPlaylist?.name, "The Album")
        XCTAssertEqual(controller.playerState.currentTrack?.id, before, "opening an album does not start playing it")
        XCTAssertFalse(controller.playerState.isPlaying)
        XCTAssertEqual(controller.currentBrowseResults.count, 34, "keyboard navigation moves through the songs")
    }

    func testPlayingAnOpenAlbumQueuesAllOfItsSongs() throws {
        let catalog = soundtrackCatalog()
        let controller = MusicOverlayController(catalog: catalog, lyricsProvider: EmptyLyricsProvider(), audio: FakeAudioPlayback())
        let album = try XCTUnwrap(catalog.albums.first { $0.title == "The Album" })
        controller.openAlbum(album)

        controller.playPlaylist(try XCTUnwrap(controller.currentPlaylist))

        XCTAssertTrue(controller.playerState.isPlaying)
        let queued = Set(controller.playerState.queue.map(\.id))
        XCTAssertTrue(Set(album.trackIDs).isSubset(of: queued), "the whole album is in the queue")
        XCTAssertEqual(controller.playerState.currentTrack?.id, album.trackIDs.first)
    }

    func testBackReturnsToTheCarouselAtTheSameAlbum() throws {
        let catalog = soundtrackCatalog()
        let controller = MusicOverlayController(catalog: catalog, lyricsProvider: EmptyLyricsProvider(), audio: FakeAudioPlayback())
        controller.selectCategory(.albums)
        let index = try XCTUnwrap(controller.currentBrowseResults.firstIndex { $0.title == "The Album" })
        controller.select(index: index)
        controller.confirmSelection()
        controller.select(index: 5)

        controller.closeDetail()

        XCTAssertEqual(controller.navigationState.destination, .albums, "back to the Albums carousel, not to Songs")
        XCTAssertEqual(controller.selectedBrowseResult?.title, "The Album", "on the album that was opened")
        XCTAssertEqual(controller.activeCategory, .albums)
    }

    func testBackFromAnAlbumOpenedInSearchGoesBackToWhereSearchStarted() throws {
        let catalog = soundtrackCatalog()
        let controller = MusicOverlayController(catalog: catalog, lyricsProvider: EmptyLyricsProvider(), audio: FakeAudioPlayback())
        controller.selectCategory(.playlists)
        controller.openSearch()
        controller.updateSearchQuery("The Album")
        let result = try XCTUnwrap(controller.searchResults.first { $0.title == "The Album" })

        controller.select(result: result)
        XCTAssertEqual(controller.selectedPlaylistTracks.count, 34)
        XCTAssertFalse(controller.isSearchPresented)

        controller.closeDetail()
        XCTAssertEqual(controller.navigationState.destination, .playlists)
        XCTAssertEqual(controller.selectionIndex, 0)
    }

    func testOpeningAnArtistListsTheirSongs() throws {
        let catalog = soundtrackCatalog()
        let controller = MusicOverlayController(catalog: catalog, lyricsProvider: EmptyLyricsProvider(), audio: FakeAudioPlayback())
        let artist = try XCTUnwrap(catalog.artists.first { $0.name == "Artist 7" })
        controller.select(result: .artist(artist))
        XCTAssertEqual(controller.navigationState.destination, .playlistDetail)
        XCTAssertEqual(controller.selectedPlaylistTracks.map(\.title), ["Song 07"])
        XCTAssertEqual(controller.currentPlaylist?.name, "Artist 7")
    }

    func testAlbumsAndArtistsAreNeverEditableLikeUserPlaylists() throws {
        let catalog = soundtrackCatalog()
        let controller = MusicOverlayController(catalog: catalog, lyricsProvider: EmptyLyricsProvider(), audio: FakeAudioPlayback())
        controller.openAlbum(try XCTUnwrap(catalog.albums.first { $0.title == "The Album" }))
        let song = try XCTUnwrap(controller.selectedPlaylistTracks.first)

        controller.removeFromCurrentPlaylist(song)
        controller.requestDeleteCurrentPlaylist()
        controller.beginRename(try XCTUnwrap(controller.currentPlaylist))

        XCTAssertEqual(controller.selectedPlaylistTracks.count, 34)
        XCTAssertFalse(controller.isConfirmingPlaylistDelete)
        XCTAssertNil(controller.playlistEditor)
    }

    func testAnAlbumCanStillBeAddedToAPlaylistFromItsDetailView() throws {
        let catalog = soundtrackCatalog()
        let store = PlaylistStore(defaults: nil)
        _ = try store.create(name: "Mine")
        let controller = MusicOverlayController(catalog: catalog, lyricsProvider: EmptyLyricsProvider(), playlistStore: store, audio: FakeAudioPlayback())
        let album = try XCTUnwrap(catalog.albums.first { $0.title == "The Album" })

        controller.addToPlaylist(try XCTUnwrap(controller.userPlaylists.first), tracks: controller.tracks(for: .album(album)))

        XCTAssertEqual(store.playlists.first?.trackIDs.count, 34)
    }
}
