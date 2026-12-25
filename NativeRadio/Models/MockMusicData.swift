import Foundation

enum MockMusicData {
    static let artists: [MusicArtist] = [
        MusicArtist(id: "mira-vale", name: "Mira Vale", genre: "Alt Electronic", accentHex: "#8D7BFF", artworkSeed: 11),
        MusicArtist(id: "static-club", name: "The Static Club", genre: "Leftfield House", accentHex: "#FFB86B", artworkSeed: 12),
        MusicArtist(id: "june-meridian", name: "June Meridian", genre: "Downtempo Soul", accentHex: "#F16D8A", artworkSeed: 13),
        MusicArtist(id: "golden-arcade", name: "Golden Arcade", genre: "Indie Transmissions", accentHex: "#69D4B2", artworkSeed: 14),
        MusicArtist(id: "velvet-circuit", name: "Velvet Circuit", genre: "Nocturne Pop", accentHex: "#EFA9FF", artworkSeed: 15)
    ]

    static let albums: [MusicAlbum] = [
        MusicAlbum(id: "neon-weather", title: "Neon Weather", artistID: "mira-vale", artistName: "Mira Vale", trackIDs: ["neon-weather", "city-static"], releaseYear: 2025, accentHex: "#8D7BFF", artworkSeed: 21),
        MusicAlbum(id: "glass-frequency", title: "Glass Frequency", artistID: "static-club", artistName: "The Static Club", trackIDs: ["glass-frequency", "signal-bloom"], releaseYear: 2024, accentHex: "#FFB86B", artworkSeed: 22),
        MusicAlbum(id: "soft-focus", title: "Soft Focus", artistID: "june-meridian", artistName: "June Meridian", trackIDs: ["soft-focus", "blue-hour"], releaseYear: 2023, accentHex: "#F16D8A", artworkSeed: 23),
        MusicAlbum(id: "open-road", title: "Open Road", artistID: "golden-arcade", artistName: "Golden Arcade", trackIDs: ["no-fixed-address", "slow-lights"], releaseYear: 2025, accentHex: "#69D4B2", artworkSeed: 24)
    ]

    static let tracks: [MusicTrack] = [
        MusicTrack(id: "neon-weather", title: "Neon Weather", artistID: "mira-vale", artistName: "Mira Vale", albumID: "neon-weather", albumTitle: "Neon Weather", genre: "Alt Electronic", duration: 214, accentHex: "#8D7BFF", artworkSeed: 31),
        MusicTrack(id: "city-static", title: "City Static", artistID: "mira-vale", artistName: "Mira Vale", albumID: "neon-weather", albumTitle: "Neon Weather", genre: "Alt Electronic", duration: 188, accentHex: "#8D7BFF", artworkSeed: 32),
        MusicTrack(id: "glass-frequency", title: "Glass Frequency", artistID: "static-club", artistName: "The Static Club", albumID: "glass-frequency", albumTitle: "Glass Frequency", genre: "Leftfield House", duration: 246, accentHex: "#FFB86B", artworkSeed: 33),
        MusicTrack(id: "signal-bloom", title: "Signal Bloom", artistID: "static-club", artistName: "The Static Club", albumID: "glass-frequency", albumTitle: "Glass Frequency", genre: "Leftfield House", duration: 201, accentHex: "#FFB86B", artworkSeed: 34),
        MusicTrack(id: "soft-focus", title: "Soft Focus", artistID: "june-meridian", artistName: "June Meridian", albumID: "soft-focus", albumTitle: "Soft Focus", genre: "Downtempo Soul", duration: 231, accentHex: "#F16D8A", artworkSeed: 35),
        MusicTrack(id: "blue-hour", title: "Blue Hour", artistID: "june-meridian", artistName: "June Meridian", albumID: "soft-focus", albumTitle: "Soft Focus", genre: "Downtempo Soul", duration: 205, accentHex: "#F16D8A", artworkSeed: 36),
        MusicTrack(id: "no-fixed-address", title: "No Fixed Address", artistID: "golden-arcade", artistName: "Golden Arcade", albumID: "open-road", albumTitle: "Open Road", genre: "Indie Transmissions", duration: 219, accentHex: "#69D4B2", artworkSeed: 37),
        MusicTrack(id: "slow-lights", title: "Slow Lights", artistID: "golden-arcade", artistName: "Golden Arcade", albumID: "open-road", albumTitle: "Open Road", genre: "Indie Transmissions", duration: 193, accentHex: "#69D4B2", artworkSeed: 38)
    ]

    static let playlists: [MusicPlaylist] = [
        MusicPlaylist(id: "late-checkout", name: "Late Checkout", description: "After-dark arrivals and fluorescent roads", trackIDs: ["neon-weather", "soft-focus", "slow-lights"], accentHex: "#8D7BFF", artworkSeed: 41),
        MusicPlaylist(id: "signal-hours", name: "Signal Hours", description: "Leftfield motion for the long way home", trackIDs: ["glass-frequency", "signal-bloom", "city-static"], accentHex: "#FFB86B", artworkSeed: 42),
        MusicPlaylist(id: "quiet-miles", name: "Quiet Miles", description: "A softer route through the city", trackIDs: ["blue-hour", "no-fixed-address", "soft-focus"], accentHex: "#69D4B2", artworkSeed: 43),
        MusicPlaylist(id: "all-local", name: "All Local", description: "Every fictional favorite in one place", trackIDs: tracks.map(\.id), accentHex: "#F16D8A", artworkSeed: 44)
    ]

    static let catalog = MusicCatalog(
        tracks: tracks,
        albums: albums,
        artists: artists,
        playlists: playlists
    )
}

/// Original, fictional lyrics for the mock catalog. Line times are spread evenly across each track
/// after a short instrumental intro, so they are approximate rather than recorded timings.
struct MockLyricsProvider: LyricsProviding {
    private static let text: [String: [String]] = [
        "neon-weather": [
            "Streetlights hum a borrowed tune",
            "Rain is writing neon on the glass",
            "I count the colors in the puddles",
            "Every crossing is a chance to go slow",
            "Hold the signal, don't let it fade",
            "We're driving through the weather we made",
            "Purple on the pavement, silver in the sky",
            "Take the long way, I don't mind",
            "Neon weather, carry me home"
        ],
        "city-static": [
            "Radio fuzz between two stations",
            "Your voice is somewhere in the noise",
            "Elevators hum a low refrain",
            "Footsteps keep time on the stairs",
            "Turn the dial, find the gap",
            "Static is just the city breathing",
            "Tell me what the wires say",
            "I'll listen till the morning light"
        ],
        "glass-frequency": [
            "Tap the window, hear it ring",
            "Glass is singing at a higher pitch",
            "Build the tower out of sound",
            "Floors of light and walls of air",
            "Hands up for the frequency",
            "Shatter nothing, shimmer everything",
            "Dance until the room resolves",
            "Hold that note a little longer"
        ],
        "signal-bloom": [
            "Something opens in the dark",
            "Petals made of radio waves",
            "Grow it slow on the antenna",
            "Every channel blooms at night",
            "Send a flower down the line",
            "Catch it in the early hours",
            "Signal bloom, signal bloom",
            "We are what the static grew"
        ],
        "soft-focus": [
            "Blur the edges, keep the glow",
            "Faces fade to gentle light",
            "I don't need the details tonight",
            "Close enough is close enough for me",
            "Pour another slow hello",
            "Let the picture settle in",
            "Soft focus on the way you smile",
            "Stay a little, stay a while"
        ],
        "blue-hour": [
            "The sky forgets it's day",
            "Windows turn the color of a sigh",
            "Between the sun and the street lamps",
            "There's a minute that belongs to us",
            "Blue hour, hold the door",
            "Nothing's late and nothing's early",
            "We'll be anywhere we want to be",
            "Until the lights come on"
        ],
        "no-fixed-address": [
            "Pack the maps we'll never use",
            "Home is wherever the engine hums",
            "Gas station sunrise, coffee and chrome",
            "No fixed address, no fixed plan",
            "Windows down on a nameless road",
            "Every mile marker, a small goodbye",
            "We were never lost, just early",
            "Sing it loud for the passing hills"
        ],
        "slow-lights": [
            "Taillights drifting in the haze",
            "Counting them like quiet stars",
            "Slow lights on a sleeping town",
            "Nobody's rushing anymore",
            "Let the highway hold us steady",
            "Dim the dash and breathe it in",
            "Slow lights, keep us company",
            "Wake me when we reach the sea"
        ]
    ]

    func lyrics(for track: MusicTrack) -> [LyricLine] {
        guard let lines = Self.text[track.id], !lines.isEmpty else { return [] }
        let intro: TimeInterval = min(12, track.duration * 0.08)
        let outro: TimeInterval = min(14, track.duration * 0.08)
        let span = max(1, track.duration - intro - outro)
        let step = span / Double(lines.count)
        return lines.enumerated().map { index, text in
            LyricLine(time: intro + step * Double(index), text: text)
        }
    }
}
