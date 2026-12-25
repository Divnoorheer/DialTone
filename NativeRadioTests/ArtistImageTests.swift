import AppKit
import XCTest
@testable import NativeRadio

@MainActor
final class ArtistImageTests: XCTestCase {
    private static let searchJSON = #"{"artists":[{"id":"mb-daft","name":"Daft Punk","score":100,"type":"Group"}]}"#
    private static let detailJSON = #"{"relations":[{"type":"wikidata","url":{"resource":"https://www.wikidata.org/wiki/Q185828"}},{"type":"image","url":{"resource":"https://commons.wikimedia.org/wiki/File:Daftpunk.jpg"}}]}"#
    private static let commonsJSON = #"{"query":{"pages":{"-1":{"imageinfo":[{"thumburl":"https://upload.wikimedia.org/thumb-500.jpg","url":"https://upload.wikimedia.org/full.jpg"}]}}}}"#

    private func provider(image: Data = makePNG(), _ extra: (@Sendable (URLRequest) -> StubFetcher.Reply?)? = nil) -> (MusicBrainzArtistImageProvider, StubFetcher) {
        let search = Self.searchJSON, detail = Self.detailJSON, commons = Self.commonsJSON
        let fetcher = StubFetcher { request in
            if let extra, let r = extra(request) { return r }
            let url = request.url?.absoluteString ?? ""
            if url.contains("/ws/2/artist/mb-daft") { return .json(detail) }
            if url.contains("/ws/2/artist") { return .json(search) }
            if url.contains("commons.wikimedia.org/w/api.php") { return .json(commons) }
            if url.contains("upload.wikimedia.org") { return StubFetcher.Reply(status: 200, body: image) }
            return .json("{}", status: 404)
        }
        return (MusicBrainzArtistImageProvider(fetcher: fetcher, minimumInterval: .zero), fetcher)
    }

    func testFindsAPhotoViaMusicBrainzImageRelationAndCommons() async throws {
        let png = makePNG()
        let (provider, fetcher) = provider(image: png)

        let data = try await provider.image(forArtist: "Daft Punk")

        XCTAssertEqual(data, png)
        let paths = fetcher.requests.map { $0.url?.absoluteString ?? "" }
        XCTAssertTrue(paths.contains { $0.contains("/ws/2/artist?") }, "searches for the artist")
        XCTAssertTrue(paths.contains { $0.contains("/ws/2/artist/mb-daft") && $0.contains("url-rels") }, "reads its relationships")
        XCTAssertTrue(paths.contains { $0.contains("commons.wikimedia.org/w/api.php") && $0.contains("File:Daftpunk.jpg") }, "resolves the Commons file")
        XCTAssertTrue(paths.contains { $0.contains("upload.wikimedia.org") }, "downloads the image")
        for request in fetcher.requests where request.url?.host == "musicbrainz.org" {
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), AppIdentity.userAgent)
        }
    }

    func testRejectsAWeakOrWrongArtistMatch() async throws {
        let (lowScore, _) = provider { request in
            request.url?.absoluteString.contains("/ws/2/artist?") == true ? .json(#"{"artists":[{"id":"x","name":"Daft Punk","score":40}]}"#) : nil
        }
        let noConfidentMatch = try await lowScore.image(forArtist: "Daft Punk")
        XCTAssertNil(noConfidentMatch)

        let (wrongName, _) = provider { request in
            request.url?.absoluteString.contains("/ws/2/artist?") == true ? .json(#"{"artists":[{"id":"x","name":"Completely Different Band","score":100}]}"#) : nil
        }
        let wrong = try await wrongName.image(forArtist: "Daft Punk")
        XCTAssertNil(wrong)
    }

    func testFallsBackToWikidataWhenThereIsNoCommonsImageRelation() async throws {
        let png = makePNG()
        let search = Self.searchJSON, commons = Self.commonsJSON
        let fetcher = StubFetcher { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/ws/2/artist/mb-daft") {
                // Only a Wikidata relation, no "image" relation.
                return .json(#"{"relations":[{"type":"wikidata","url":{"resource":"https://www.wikidata.org/wiki/Q185828"}}]}"#)
            }
            if url.contains("/ws/2/artist") { return .json(search) }
            if url.contains("wikidata.org/w/api.php") {
                return .json(#"{"claims":{"P18":[{"mainsnak":{"datavalue":{"value":"Daft Punk Photo.jpg"}}}]}}"#)
            }
            if url.contains("commons.wikimedia.org/w/api.php") { return .json(commons) }
            if url.contains("upload.wikimedia.org") { return StubFetcher.Reply(status: 200, body: png) }
            return .json("{}", status: 404)
        }
        let provider = MusicBrainzArtistImageProvider(fetcher: fetcher, minimumInterval: .zero)

        let data = try await provider.image(forArtist: "Daft Punk")

        XCTAssertEqual(data, png, "with no Commons relation, the Wikidata P18 image is used")
        XCTAssertTrue(fetcher.requests.contains { $0.url?.absoluteString.contains("wbgetclaims") == true })
    }

    func testFanartIsPreferredWhenAKeyIsSet() async throws {
        let png = makePNG()
        let search = Self.searchJSON
        let fetcher = StubFetcher { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("webservice.fanart.tv/v3/music/mb-daft") {
                XCTAssertTrue(url.contains("api_key=mykey"), "sends the key")
                return .json(#"{"artistthumb":[{"url":"https://fanart.example/thumb.jpg"}],"artistbackground":[{"url":"https://fanart.example/bg.jpg"}]}"#)
            }
            if url.contains("fanart.example/thumb.jpg") { return StubFetcher.Reply(status: 200, body: png) }
            if url.contains("/ws/2/artist") { return .json(search) }
            return .json("{}", status: 404)
        }
        let provider = MusicBrainzArtistImageProvider(fetcher: fetcher, minimumInterval: .zero, fanartKey: { "mykey" })

        let data = try await provider.image(forArtist: "Daft Punk")

        XCTAssertEqual(data, png, "the fanart.tv thumbnail is used")
        let paths = fetcher.requests.map { $0.url?.absoluteString ?? "" }
        XCTAssertTrue(paths.contains { $0.contains("webservice.fanart.tv") })
        XCTAssertFalse(paths.contains { $0.contains("commons.wikimedia.org") }, "the keyless sources are not reached once fanart succeeds")
    }

    func testBadFanartKeyFallsThroughToTheKeylessSources() async throws {
        let png = makePNG()
        let (provider, fetcher) = provider(image: png) { request in
            let url = request.url?.absoluteString ?? ""
            // fanart.tv rejects a bad key; the Commons path should still run.
            return url.contains("webservice.fanart.tv") ? StubFetcher.Reply(status: 403, body: Data()) : nil
        }
        // Rebuild with a key, keeping the same stub behaviour for the other hosts.
        let search = Self.searchJSON, detail = Self.detailJSON, commons = Self.commonsJSON
        let keyed = StubFetcher { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("webservice.fanart.tv") { return StubFetcher.Reply(status: 403, body: Data()) }
            if url.contains("/ws/2/artist/mb-daft") { return .json(detail) }
            if url.contains("/ws/2/artist") { return .json(search) }
            if url.contains("commons.wikimedia.org/w/api.php") { return .json(commons) }
            if url.contains("upload.wikimedia.org") { return StubFetcher.Reply(status: 200, body: png) }
            return .json("{}", status: 404)
        }
        _ = fetcher // silence unused
        let keyedProvider = MusicBrainzArtistImageProvider(fetcher: keyed, minimumInterval: .zero, fanartKey: { "badkey" })

        let data = try await keyedProvider.image(forArtist: "Daft Punk")

        XCTAssertEqual(data, png, "a rejected fanart key does not block the Commons image")
        XCTAssertTrue(keyed.requests.contains { $0.url?.absoluteString.contains("upload.wikimedia.org") == true })
    }

    func testFallsBackToAnAlbumCoverWhenNoPortraitExists() async throws {
        let cover = makePNG()
        let search = Self.searchJSON
        let fetcher = StubFetcher { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/ws/2/artist/mb-daft") { return .json(#"{"relations":[]}"#) }
            if url.contains("/ws/2/artist") { return .json(search) }
            if url.contains("wikidata.org/w/api.php") { return .json(#"{"claims":{}}"#) }
            if url.contains("/ws/2/release-group/") {
                return .json(#"{"release-groups":[{"id":"rg-1"},{"id":"rg-2"}]}"#)
            }
            if url.contains("coverartarchive.org/release-group/rg-1/front-500") { return StubFetcher.Reply(status: 404, body: Data()) }
            if url.contains("coverartarchive.org/release-group/rg-2/front-500") { return StubFetcher.Reply(status: 200, body: cover) }
            return .json("{}", status: 404)
        }
        let provider = MusicBrainzArtistImageProvider(fetcher: fetcher, minimumInterval: .zero)

        let data = try await provider.image(forArtist: "Daft Punk")

        XCTAssertEqual(data, cover, "when no portrait is found, an album cover is used")
        let paths = fetcher.requests.map { $0.url?.absoluteString ?? "" }
        XCTAssertTrue(paths.contains { $0.contains("release-group/rg-1/front-500") }, "tries the first cover")
        XCTAssertTrue(paths.contains { $0.contains("release-group/rg-2/front-500") }, "falls through to the next on a 404")
    }

    func testNoImageAnywhereGivesNothing() async throws {
        let (provider, _) = provider { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/ws/2/artist/mb-daft") { return .json(#"{"relations":[]}"#) }
            if url.contains("wikidata.org/w/api.php") { return .json(#"{"claims":{}}"#) }
            return nil
        }
        let data = try await provider.image(forArtist: "Daft Punk")
        XCTAssertNil(data, "no Commons image and no Wikidata image means no photo")
    }

    func testRateLimitIsReported() async {
        let (provider, _) = provider { request in
            request.url?.absoluteString.contains("/ws/2/artist?") == true ? StubFetcher.Reply(status: 503, body: Data(), headers: ["Retry-After": "3"]) : nil
        }
        do {
            _ = try await provider.image(forArtist: "Daft Punk")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? OnlineServiceError, .rateLimited(retryAfter: 3))
        }
    }

    // MARK: Artwork store routing

    private func fileTrack(id: String, artist: String, album: String) -> MusicTrack {
        MusicTrack(id: id, title: id, artistID: "artist-" + artist, artistName: artist, albumID: "al-" + album, albumTitle: album,
                   genre: "g", duration: 100, accentHex: "#fff", artworkSeed: 1, playbackURL: URL(fileURLWithPath: "/m/\(id).flac"))
    }

    func testArtistResultUsesTheArtistPhotoProviderNotATrackCover() async {
        let coverCalls = CallCounter()
        let portraitCalls = CallCounter()
        let portrait = makePNG()
        let store = ArtworkStore(
            online: StubArtworkFetcher(counter: coverCalls, data: makePNG()),
            artistImages: StubArtistImageFetcher(counter: portraitCalls, data: portrait)
        )
        let artist = MusicArtist(id: "artist-Daft Punk", name: "Daft Punk", genre: "Electronic", accentHex: "#fff", artworkSeed: 1)
        let catalog = MusicCatalog(tracks: [fileTrack(id: "t1", artist: "Daft Punk", album: "RAM")], albums: [], artists: [artist], playlists: [])
        store.catalogProvider = { catalog }

        let request = try! XCTUnwrap(store.request(for: .result(.artist(artist))))
        XCTAssertTrue(request.isArtistPhoto)
        XCTAssertNil(request.album)
        XCTAssertNil(request.fileURL, "an artist portrait does not come from a track file")

        let image = await store.image(for: request)
        XCTAssertNotNil(image)
        XCTAssertEqual(portraitCalls.count, 1, "the artist image provider is used")
        XCTAssertEqual(coverCalls.count, 0, "the album-cover provider is not")
    }

    func testAlbumsStillUseTheCoverProviderNotTheArtistProvider() async {
        let coverCalls = CallCounter()
        let portraitCalls = CallCounter()
        let store = ArtworkStore(
            online: StubArtworkFetcher(counter: coverCalls, data: makePNG()),
            artistImages: StubArtistImageFetcher(counter: portraitCalls, data: makePNG())
        )
        let track = fileTrack(id: "t1", artist: "Daft Punk", album: "RAM")
        let album = MusicAlbum(id: "al-RAM", title: "RAM", artistID: "artist-Daft Punk", artistName: "Daft Punk", trackIDs: ["t1"], releaseYear: 0, accentHex: "#fff", artworkSeed: 1)
        store.catalogProvider = { MusicCatalog(tracks: [track], albums: [album], artists: [], playlists: []) }

        let request = try! XCTUnwrap(store.request(for: .result(.album(album))))
        XCTAssertFalse(request.isArtistPhoto)
        _ = await store.image(for: request)
        XCTAssertEqual(coverCalls.count, 1)
        XCTAssertEqual(portraitCalls.count, 0)
    }

    func testUnknownOrVariousArtistsGetNoPortraitRequest() {
        let store = ArtworkStore()
        for name in ["Unknown Artist", "Various Artists", "  "] {
            let artist = MusicArtist(id: "x", name: name, genre: "g", accentHex: "#fff", artworkSeed: 1)
            store.catalogProvider = { MusicCatalog(tracks: [], albums: [], artists: [artist], playlists: []) }
            XCTAssertNil(store.request(for: .result(.artist(artist))), name)
        }
    }
}

struct StubArtistImageFetcher: OnlineArtistImageFetching {
    let counter: CallCounter
    let data: Data?
    func image(forArtist name: String) async throws -> Data? {
        counter.increment()
        return data
    }
}
