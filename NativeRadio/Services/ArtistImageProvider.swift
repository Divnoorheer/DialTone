import Foundation

/// Finds a photo of an artist, as opposed to using one of their track covers.
///
/// Source: MusicBrainz knows an artist's "image" relationship, which points at a Wikimedia Commons file page
/// (and often a direct Wikidata image). This resolves that to an actual image through the Wikimedia API.
/// Both are free and need no key. MusicBrainz asks for about one request a second, which the throttle enforces.
protocol OnlineArtistImageFetching: Sendable {
    /// Image data for the named artist, or nil when none is found.
    func image(forArtist name: String) async throws -> Data?
}

struct MusicBrainzArtistImageProvider: OnlineArtistImageFetching {
    private let fetcher: HTTPFetching
    private let throttle: RequestThrottle
    private let musicBrainzBase: String
    private let commonsBase: String
    private let fanartBase: String
    private let coverArtBase: String
    /// Reads the current fanart.tv key (empty = disabled) at request time, so a key set in Settings takes effect without a relaunch.
    private let fanartKey: @Sendable () -> String
    static let maxImageBytes = 8_000_000

    init(
        fetcher: HTTPFetching = URLSessionFetcher(),
        minimumInterval: Duration = .milliseconds(1_100),
        musicBrainzBase: String = "https://musicbrainz.org",
        commonsBase: String = "https://commons.wikimedia.org",
        fanartBase: String = "https://webservice.fanart.tv/v3/music",
        coverArtBase: String = "https://coverartarchive.org",
        fanartKey: @escaping @Sendable () -> String = { AppIdentity.fanartKey }
    ) {
        self.fetcher = fetcher
        self.throttle = RequestThrottle(minimumInterval: minimumInterval)
        self.musicBrainzBase = musicBrainzBase
        self.commonsBase = commonsBase
        self.fanartBase = fanartBase
        self.coverArtBase = coverArtBase
        self.fanartKey = fanartKey
    }

    // MARK: Response shapes (checked against a live MusicBrainz artist lookup)

    private struct ArtistSearch: Decodable {
        struct Artist: Decodable {
            let id: String
            let name: String?
            let score: Int?
            let type: String?
        }
        let artists: [Artist]
    }

    private struct ArtistDetail: Decodable {
        struct Relation: Decodable {
            let type: String?
            let url: URLValue?
            struct URLValue: Decodable { let resource: String? }
        }
        let relations: [Relation]?
    }

    private struct CommonsResponse: Decodable {
        struct Query: Decodable {
            struct Page: Decodable {
                struct ImageInfo: Decodable { let thumburl: String?; let url: String? }
                let imageinfo: [ImageInfo]?
            }
            let pages: [String: Page]?
        }
        let query: Query?
    }

    private struct WikidataClaims: Decodable {
        struct Claims: Decodable {
            let p18: [Claim]?
            private enum CodingKeys: String, CodingKey { case p18 = "P18" }
        }
        struct Claim: Decodable { let mainsnak: Snak? }
        struct Snak: Decodable { let datavalue: DataValue? }
        struct DataValue: Decodable { let value: String? }
        let claims: Claims?
    }

    private struct FanartResponse: Decodable {
        struct Image: Decodable { let url: String? }
        let artistthumb: [Image]?
        let artistbackground: [Image]?
    }

    private struct ReleaseGroupSearch: Decodable {
        struct Group: Decodable { let id: String }
        let releaseGroups: [Group]
        private enum CodingKeys: String, CodingKey { case releaseGroups = "release-groups" }
    }

    func image(forArtist name: String) async throws -> Data? {
        guard let id = try await findArtist(named: name) else { return nil }

        // 1. fanart.tv, when a key is set. It is the only source that returns a real artist portrait for most artists,
        //    which is why the keyless sources leave so many artists without an image.
        let key = fanartKey()
        if !key.isEmpty,
           // A bad key makes fanart.tv reject the request; swallow that so the keyless sources below still run.
           let imageURL = try? await fanartImageURL(forArtist: id, key: key),
           let data = try await download(imageURL) {
            return data
        }

        // 2. MusicBrainz's "image" relation (a Commons file), or only a Wikidata P18 image. Both are keyless.
        if let commonsFile = try await imageFilePage(forArtist: id),
           let imageURL = try await resolveCommonsThumbnail(pageURL: commonsFile),
           let data = try await download(imageURL) {
            return data
        }
        if let wikidataID = try await wikidataID(forArtist: id),
           let imageURL = try await wikidataImageURL(wikidataID),
           let data = try await download(imageURL) {
            return data
        }

        // 3. Last resort: one of the artist's album covers, so a tile shows something rather than the solid default.
        return try await albumCover(forArtist: name)
    }

    /// fanart.tv keeps dedicated artist photos keyed by MusicBrainz artist ID. Prefer a thumbnail, then a background.
    private func fanartImageURL(forArtist id: String, key: String) async throws -> String? {
        guard let url = OnlineHTTP.url(fanartBase, path: "/\(id)", query: [("api_key", key)]) else { return nil }
        guard let response: FanartResponse = try await fetchJSON(url) else { return nil }
        return response.artistthumb?.first?.url ?? response.artistbackground?.first?.url
    }

    /// Keyless fallback: find one of the artist's release groups and use its Cover Art Archive front cover.
    private func albumCover(forArtist name: String) async throws -> Data? {
        let query = "artist:\"\(MusicBrainzArtworkProvider.escape(name))\""
        guard let url = OnlineHTTP.url(musicBrainzBase, path: "/ws/2/release-group/", query: [
            ("query", query), ("fmt", "json"), ("limit", "5")
        ]) else { return nil }
        guard let search: ReleaseGroupSearch = try await fetchJSON(url) else { return nil }
        for group in search.releaseGroups {
            guard let coverURL = URL(string: "\(coverArtBase)/release-group/\(group.id)/front-500") else { continue }
            if let data = try await download(coverURL.absoluteString) { return data }
        }
        return nil
    }

    private func findArtist(named name: String) async throws -> String? {
        let query = "artist:\"\(MusicBrainzArtworkProvider.escape(name))\""
        guard let url = OnlineHTTP.url(musicBrainzBase, path: "/ws/2/artist", query: [("query", query), ("fmt", "json"), ("limit", "8")]) else {
            throw OnlineServiceError.invalidResponse
        }
        guard let search: ArtistSearch = try await fetchJSON(url) else { return nil }
        // Prefer a strong name match; MusicBrainz scores an exact match 100 but a stylized name lower, so accept
        // any result whose name matches, and otherwise the top-scored result if it is reasonably confident.
        if let matched = search.artists.first(where: { TextMatching.matches($0.name ?? "", name) }) {
            return matched.id
        }
        return search.artists.first(where: { ($0.score ?? 0) >= 85 })?.id
    }

    private func imageFilePage(forArtist id: String) async throws -> String? {
        let relations = try await relations(forArtist: id)
        return relations.first { $0.type == "image" }?.url?.resource
    }

    private func relations(forArtist id: String) async throws -> [ArtistDetail.Relation] {
        guard let url = OnlineHTTP.url(musicBrainzBase, path: "/ws/2/artist/\(id)", query: [("inc", "url-rels"), ("fmt", "json")]) else {
            throw OnlineServiceError.invalidResponse
        }
        return (try await fetchJSON(url) as ArtistDetail?)?.relations ?? []
    }

    private func wikidataID(forArtist id: String) async throws -> String? {
        let wikidata = try await relations(forArtist: id).first { $0.type == "wikidata" }?.url?.resource
        // ".../wiki/Q185828" -> "Q185828"
        return wikidata.flatMap { $0.split(separator: "/").last.map(String.init) }.flatMap { $0.hasPrefix("Q") ? $0 : nil }
    }

    /// Wikidata property P18 is the item's image, given as a Commons file name. Resolve it to a thumbnail.
    private func wikidataImageURL(_ entity: String) async throws -> String? {
        guard let url = OnlineHTTP.url("https://www.wikidata.org", path: "/w/api.php", query: [
            ("action", "wbgetclaims"), ("entity", entity), ("property", "P18"), ("format", "json")
        ]) else { return nil }
        guard let response: WikidataClaims = try await fetchJSON(url),
              let fileName = response.claims?.p18?.first?.mainsnak?.datavalue?.value else { return nil }
        return try await resolveCommonsThumbnail(pageURL: "commons.wikimedia.org/wiki/File:" + fileName)
    }

    /// Turns a Commons "File:…" reference into a 500px thumbnail URL via the Wikimedia API.
    private func resolveCommonsThumbnail(pageURL: String) async throws -> String? {
        guard let range = pageURL.range(of: "File:") else { return nil }
        // Keep the part after "File:", dropping any URL fragment or query, and decode percent-escapes.
        var fileTitle = String(pageURL[range.lowerBound...])
        if let hash = fileTitle.firstIndex(of: "#") { fileTitle = String(fileTitle[..<hash]) }
        if let q = fileTitle.firstIndex(of: "?") { fileTitle = String(fileTitle[..<q]) }
        let title = (fileTitle.removingPercentEncoding ?? fileTitle).replacingOccurrences(of: "_", with: " ")
        guard let url = OnlineHTTP.url(commonsBase, path: "/w/api.php", query: [
            ("action", "query"), ("titles", title),
            ("prop", "imageinfo"), ("iiprop", "url"), ("iiurlwidth", "500"), ("format", "json")
        ]) else { return nil }
        guard let response: CommonsResponse = try await fetchJSON(url) else { return nil }
        let info = response.query?.pages?.values.first?.imageinfo?.first
        return info?.thumburl ?? info?.url
    }

    private func fetchJSON<T: Decodable>(_ url: URL) async throws -> T? {
        var request = URLRequest(url: url)
        request.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        await throttle.wait()
        let (data, response) = try await fetcher.fetch(request)
        try OnlineHTTP.validate(response)
        if response.statusCode == 404 { return nil }
        guard let decoded = try? JSONDecoder().decode(T.self, from: data) else { throw OnlineServiceError.invalidResponse }
        return decoded
    }

    private func download(_ string: String) async throws -> Data? {
        guard let url = URL(string: string) else { return nil }
        var request = URLRequest(url: url)
        request.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetcher.fetch(request)
        try OnlineHTTP.validate(response)
        if response.statusCode == 404 { return nil }
        guard data.count <= Self.maxImageBytes, LocalArtwork.isImage(data) else { return nil }
        return data
    }
}
