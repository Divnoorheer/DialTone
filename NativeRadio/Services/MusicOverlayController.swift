import AppKit
import Combine
import SwiftUI

internal final class MusicOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

enum AlbumMatchStatus: Equatable {
    case off
    case matching(done: Int, total: Int)
    case done(matched: Int, total: Int)
}

enum PlaylistEditorMode: Equatable {
    case create
    case rename(String)
}

/// The "Add to playlist" menu: which songs are being added, and what to call them in its header.
struct PlaylistPicker: Equatable {
    var trackIDs: [String]
    var summary: String
}

struct PlaylistEditor: Equatable {
    var mode: PlaylistEditorMode
    /// Tracks to put in the new playlist when it is created (from "Add to playlist > New Playlist...").
    var pendingTrackIDs: [String] = []
}

@MainActor
final class MusicOverlayController: NSObject, ObservableObject {
    @Published private(set) var catalog: MusicCatalog {
        didSet {
            trackIndex = Self.index(of: catalog)
            browseResultsCache = nil
        }
    }
    private(set) var lyricsProvider: LyricsProviding
    let sourceSettings: MusicSourceSettings?
    let equalizer: EqualizerSettings
    let volume: VolumeSettings
    let onlineSettings: OnlineServicesSettings
    let artwork: ArtworkStore
    let playlistStore: PlaylistStore
    private let favoriteTrackStore: FavoriteTrackStore
    let playbackHistoryStore: PlaybackHistoryStore
    /// Set by the app delegate so views can open the settings window.
    var onOpenSettings: (() -> Void)?

    @Published private(set) var navigationState = MusicNavigationState() {
        didSet { browseResultsCache = nil }
    }
    @Published private(set) var searchQuery = ""
    @Published private(set) var searchResults: [MusicSearchResult] = [] {
        didSet { browseResultsCache = nil }
    }
    @Published private(set) var recentSearches: [String] = []
    @Published private(set) var playerState: MusicPlayerState {
        didSet {
            if playerState.favoriteTrackIDs != oldValue.favoriteTrackIDs {
                favoriteTrackStore.save(playerState.favoriteTrackIDs)
                browseResultsCache = nil
            }
            syncEngine(from: oldValue)
            let trackChanged = playerState.currentTrack?.id != oldValue.currentTrack?.id
            if trackChanged {
                refreshLyrics()
            }
            reportPlaybackIfNeeded(from: oldValue, trackChanged: trackChanged)
        }
    }
    @Published private(set) var sourceState: MusicSourceState = .ready
    @Published private(set) var selectionIndex = 0
    @Published private(set) var isQueuePresented = false
    @Published private(set) var isHistoryPresented = false
    @Published private(set) var queueMessage: String?
    @Published private(set) var isPresented = false
    @Published private(set) var isSearchPresented = false
    @Published private(set) var isLyricsPresented = false
    @Published private(set) var isEqualizerPresented = false
    @Published private(set) var lyricsState: LyricsState = .idle
    @Published private(set) var albumMatchStatus: AlbumMatchStatus = .off
    @Published private(set) var playlistEditor: PlaylistEditor?
    @Published private(set) var playlistPicker: PlaylistPicker?
    /// The track whose per-row options menu (heart / queue / play) is open, if any.
    @Published private(set) var rowMenuTrackID: String?
    /// In a song list, true when the keyboard highlight is on the PLAY ALL button rather than on a track.
    @Published private(set) var detailPlayAllFocused = false
    /// In the carousel, true when the selected item's quick-action bar (play / queue / like) is shown.
    @Published private(set) var carouselActionsShown = false
    @Published private(set) var pickerIndex = 0
    @Published private(set) var playlistEditorError: String?
    @Published private(set) var isConfirmingPlaylistDelete = false
    @Published private(set) var playlistDraftName = ""
    @Published private(set) var categoryTransition = CategoryTransition(id: 0, direction: 1)

    private var panel: NSPanel?
    private var keyboardMonitor: Any?
    private var browseDestinationBeforeSearch: BrowseDestination = .home
    private var playbackClock: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var automaticRescanTask: Task<Void, Never>?
    private var localFolderWatcher: LocalFolderWatcher?
    private let engine: AudioPlayback
    private let uiSounds: UISoundPlaying
    private var isSyncingFromEngine = false
    private let onlineLyrics: OnlineLyricsFetching?
    private let lyricsCache: LyricsCache
    private var lyricsTask: Task<Void, Never>?
    private var lyricsMisses: Set<String> = []
    private var toastTask: Task<Void, Never>?
    private var trackIndex: [String: MusicTrack] = [:]
    private var playlistObservation: AnyCancellable?
    private var historyObservation: AnyCancellable?
    private var volumeObservation: AnyCancellable?
    private var reporters: [PlaybackReporting]
    private let albumMatcher: OnlineAlbumMatching?
    private let albumCache: AlbumMatchCache
    private var albumTask: Task<Void, Never>?
    private var detailReturn: DetailReturn?
    /// The catalog as scanned, before online album matching merged anything. Matching always starts from this.
    private var scannedCatalog: MusicCatalog?
    private var isTicking = false
    private var artworkTask: Task<Void, Never>?
    private var browseResultsCache: [MusicSearchResult]?

    /// With no `sourceSettings` the controller stays on the catalog it was given (used by tests and previews).
    init(
        catalog: MusicCatalog = .mock,
        lyricsProvider: LyricsProviding = MockLyricsProvider(),
        sourceSettings: MusicSourceSettings? = nil,
        equalizer: EqualizerSettings = EqualizerSettings(defaults: nil),
        volume: VolumeSettings = VolumeSettings(defaults: nil),
        onlineSettings: OnlineServicesSettings = OnlineServicesSettings(defaults: nil),
        onlineLyrics: OnlineLyricsFetching? = nil,
        lyricsCache: LyricsCache = LyricsCache(directory: nil),
        artwork: ArtworkStore = ArtworkStore(),
        playlistStore: PlaylistStore = PlaylistStore(defaults: nil),
        favoriteTrackStore: FavoriteTrackStore = FavoriteTrackStore(defaults: nil),
        playbackHistoryStore: PlaybackHistoryStore = PlaybackHistoryStore(defaults: nil),
        audio: AudioPlayback? = nil,
        uiSounds: UISoundPlaying? = nil,
        reporters: [PlaybackReporting] = [],
        albumMatcher: OnlineAlbumMatching? = nil,
        albumCache: AlbumMatchCache = AlbumMatchCache(fileURL: nil)
    ) {
        self.reporters = reporters
        self.albumMatcher = albumMatcher
        self.albumCache = albumCache
        self.engine = audio ?? AudioPlaybackEngine()
        self.uiSounds = uiSounds ?? UISoundPlayer()
        self.catalog = catalog
        self.trackIndex = Self.index(of: catalog)
        self.lyricsProvider = lyricsProvider
        self.sourceSettings = sourceSettings
        self.equalizer = equalizer
        self.volume = volume
        self.onlineSettings = onlineSettings
        self.onlineLyrics = onlineLyrics
        self.lyricsCache = lyricsCache
        self.artwork = artwork
        self.playlistStore = playlistStore
        self.favoriteTrackStore = favoriteTrackStore
        self.playbackHistoryStore = playbackHistoryStore
        self.playerState = MusicPlayerState(
            queue: Array(catalog.tracks.prefix(1)),
            favoriteTrackIDs: favoriteTrackStore.trackIDs
        )
        super.init()
        engine.apply(equalizer: equalizer.state)
        equalizer.onChange = { [weak self] state in self?.engine.apply(equalizer: state) }
        engine.setVolume(volume.effectiveGain)
        volume.onChange = { [weak self] gain in self?.engine.setVolume(gain) }
        // The slider is in the overlay, which watches only this controller.
        volumeObservation = volume.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }

        artwork.isOnlineEnabled = onlineSettings.isArtworkEnabled
        artwork.catalogProvider = { [weak self] in self?.catalog ?? MusicCatalog(tracks: [], albums: [], artists: [], playlists: []) }
        artwork.extraPlaylistsProvider = { [weak self] in self?.userPlaylists ?? [] }
        onlineSettings.onChange = { [weak self] in self?.onlineSettingsChanged() }
        // Views watch only this controller, so forward playlist changes through it.
        playlistObservation = playlistStore.objectWillChange.sink { [weak self] _ in
            self?.browseResultsCache = nil
            self?.objectWillChange.send()
        }
        historyObservation = playbackHistoryStore.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }

        refreshLyrics()
        startPlaybackClock()
        if let sourceSettings {
            sourceSettings.onChange = { [weak self] in
                guard let self else { return }
                self.configureLocalFolderWatcher()
                self.reloadCatalog()
            }
            configureLocalFolderWatcher()
            reloadCatalog()
        }
    }

    deinit {
        playbackClock?.cancel()
        reloadTask?.cancel()
        automaticRescanTask?.cancel()
        lyricsTask?.cancel()
        toastTask?.cancel()
        albumTask?.cancel()
    }

    private static func index(of catalog: MusicCatalog) -> [String: MusicTrack] {
        Dictionary(catalog.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Music source

    /// Message shown in place of the carousel when the current section has nothing to show.
    var emptyCatalogMessage: String {
        switch sourceState {
        case .loading:
            return "Loading your music…"
        case .failed(let message):
            return message
        case .ready:
            if navigationState.destination == .library {
                return "Like a song to find it here."
            }
            if let sourceSettings, sourceSettings.selectedKind == .localFolder {
                guard sourceSettings.localFolderURL != nil else { return "Choose a music folder in Settings." }
                if let note = catalog.scanNote { return "No playable audio files found. \(note)" }
                return "No audio files found in that folder."
            }
            return "Nothing in this section yet."
        }
    }

    /// Loads the catalog for the provider chosen in Settings. Safe to call repeatedly; the latest call wins.
    func reloadCatalog(preservingPlayback: Bool = false) {
        automaticRescanTask?.cancel()
        automaticRescanTask = nil
        reloadTask?.cancel()
        guard let sourceSettings else { return }
        guard let provider = sourceSettings.makeProvider() else {
            if !preservingPlayback {
                applyCatalog(Self.emptyCatalog, lyrics: EmptyLyricsProvider())
            }
            sourceState = .ready
            return
        }

        if !preservingPlayback {
            applyCatalog(Self.emptyCatalog, lyrics: EmptyLyricsProvider())
        }
        sourceState = .loading
        reloadTask = Task { @MainActor [weak self] in
            do {
                let loaded = try await provider.loadCatalog()
                guard !Task.isCancelled, let self else { return }
                self.applyCatalog(loaded, lyrics: EmptyLyricsProvider(), preservingPlayback: preservingPlayback)
                self.sourceState = .ready
                if provider.kind == .localFolder { self.startAlbumMatching() }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.sourceState = .failed(error.localizedDescription)
            }
        }
    }

    func rescanLocalMusic() {
        reloadCatalog(preservingPlayback: true)
    }

    private func configureLocalFolderWatcher() {
        localFolderWatcher?.stop()
        localFolderWatcher = nil
        guard sourceSettings?.selectedKind == .localFolder,
              let folderURL = sourceSettings?.localFolderURL else { return }

        let watcher = LocalFolderWatcher(folderURL: folderURL) { [weak self] in
            Task { @MainActor [weak self] in self?.scheduleAutomaticRescan() }
        }
        do {
            try watcher.start()
            localFolderWatcher = watcher
        } catch {
            showToast("AUTOMATIC RESCAN UNAVAILABLE: \(error.localizedDescription)")
        }
    }

    private func scheduleAutomaticRescan() {
        automaticRescanTask?.cancel()
        automaticRescanTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self else { return }
            self.reloadCatalog(preservingPlayback: true)
        }
    }

    /// Resolves once the most recent reload has finished.
    func waitForReload() async {
        await reloadTask?.value
    }

    private static let emptyCatalog = MusicCatalog(tracks: [], albums: [], artists: [], playlists: [])

    /// Installs a freshly loaded catalog and resets browsing, search and the player. Used after every scan.
    func applyCatalog(_ newCatalog: MusicCatalog, lyrics: LyricsProviding, preservingPlayback: Bool = false) {
        albumTask?.cancel()
        scannedCatalog = newCatalog
        albumMatchStatus = .off
        if !preservingPlayback {
            resetSearchState(returningTo: .home)
        }
        catalog = newCatalog
        lyricsProvider = lyrics
        if preservingPlayback {
            var refreshedPlayerState = playerState
            refreshedPlayerState.refreshTracks(with: newCatalog.tracks)
            playerState = refreshedPlayerState
            if navigationState.destination == .search {
                searchResults = search(searchQuery)
                selectionIndex = searchResults.isEmpty ? 0 : min(selectionIndex, searchResults.count - 1)
            } else {
                selectionIndex = currentBrowseResults.isEmpty ? 0 : min(selectionIndex, currentBrowseResults.count - 1)
            }
        } else {
            navigationState = MusicNavigationState()
            selectionIndex = 0
            isQueuePresented = false
            isHistoryPresented = false
            playerState = MusicPlayerState(
                queue: Array(newCatalog.tracks.prefix(1)),
                favoriteTrackIDs: favoriteTrackStore.trackIDs
            )
        }
        artwork.refresh()
    }

    // MARK: UI sounds

    /// MusicPlayerState.isPlaying is the authoritative transport state. A paused or stopped player permits UI sounds;
    /// an active player suppresses them so they never compete with music.
    private func playUISound(_ sound: UISound) {
        guard !playerState.isPlaying else { return }
        uiSounds.play(sound)
    }

    // MARK: Audio engine

    /// Keeps the audio engine in step with the player state whenever the state changes.
    private func syncEngine(from old: MusicPlayerState) {
        // Compare against what the engine actually has loaded, not against the previous state: the first track in
        // the queue is never "changed to", so it would otherwise never be loaded.
        let url = playerState.currentTrack?.playbackURL
        if url != engine.loadedURL {
            engine.transition(to: url, playing: playerState.isPlaying, fadeDuration: 0.35)
            return
        }

        if playerState.isPlaying != old.isPlaying {
            if playerState.isPlaying { engine.play() } else { engine.pause() }
        }

        if !isSyncingFromEngine, engine.hasItem, engine.duration > 0, playerState.progress != old.progress {
            engine.seek(to: playerState.progress * engine.duration)
        }
    }

    private func advanceToNextTrack() {
        isTicking = false // a new track is a real change that listeners must hear about
        let finishedID = playerState.currentTrack?.id
        guard let finishedTrack = playerState.finishCurrentTrack() else { return }
        playbackHistoryStore.record(trackID: finishedTrack.id)
        // Repeat One, or a one-song queue, replays the same file. The state does not change in a way the audio engine
        // can see, so restart it directly.
        if playerState.currentTrack?.id == finishedID, engine.hasItem {
            if playerState.isPlaying {
                engine.seek(to: 0)
                engine.play()
            } else if playerState.queue.isEmpty {
                engine.pauseAndRewind()
            }
        }
    }

    // MARK: Playback clock and lyrics

    /// Advances playback while active so progress and lyrics move in real time.
    private func startPlaybackClock() {
        playbackClock = Task { @MainActor [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self else { return }
                let now = ContinuousClock.now
                let components = (now - last).components
                let elapsed = Double(components.seconds) + Double(components.attoseconds) / 1e18
                last = now
                self.tickPlaybackClock(elapsed: elapsed)
            }
        }
    }

    func tickPlaybackClock(elapsed: TimeInterval) {
        guard playerState.isPlaying, playerState.currentTrack != nil else { return }
        // Clock ticks move the position continuously; outside listeners extrapolate, so they are not told about each tick.
        isTicking = true
        defer { isTicking = false }

        // Tracks with real audio follow the audio engine's clock; others advance on a synthetic clock.
        if engine.hasItem, engine.duration > 0 {
            if engine.hasFinished(duration: engine.duration) {
                advanceToNextTrack()
                return
            }
            isSyncingFromEngine = true
            playerState.setProgress(engine.currentTime / engine.duration)
            isSyncingFromEngine = false
            return
        }

        playerState.advance(by: elapsed)
        if playerState.progress >= 1 {
            advanceToNextTrack()
        }
    }

    var currentLyrics: [LyricLine] {
        if case .loaded(let content) = lyricsState { return content.lines }
        return []
    }

    var recentlyPlayedTracks: [MusicTrack] {
        playbackHistoryStore.trackIDs.compactMap { trackIndex[$0] }
    }

    var lyricsAreSynced: Bool {
        if case .loaded(let content) = lyricsState { return content.isSynced }
        return false
    }

    var lyricsSource: String? {
        if case .loaded(let content) = lyricsState { return content.source }
        return nil
    }

    /// Index of the line being sung, or nil for unsynced lyrics and before the first line.
    var currentLyricIndex: Int? {
        guard lyricsAreSynced, let track = playerState.currentTrack else { return nil }
        // Small tolerance so progress -> seconds rounding never lands just before a line's timestamp.
        return LyricsTimeline.currentIndex(at: playerState.progress * track.duration + 0.001, in: currentLyrics)
    }

    /// Finds lyrics for the current track. Bundled and local sources are checked first; the internet is only asked
    /// while the lyrics panel is open, so skipping through tracks does not send requests.
    func refreshLyrics() {
        lyricsTask?.cancel()
        guard let track = playerState.currentTrack else {
            lyricsState = .idle
            return
        }

        let bundled = lyricsProvider.lyrics(for: track)
        if !bundled.isEmpty {
            lyricsState = .loaded(LyricsContent(lines: bundled, isSynced: true, source: "Demo"))
            return
        }
        if let url = track.playbackURL, let sidecar = SidecarLyrics.load(for: url) {
            lyricsState = .loaded(sidecar)
            return
        }

        let lookup = LyricsLookup(track: track)
        if let cached = lyricsCache.load(lookup) {
            lyricsState = .loaded(cached)
            return
        }
        guard track.playbackURL != nil else {
            lyricsState = .unavailable("No lyrics for this track.")
            return
        }
        guard let onlineLyrics, onlineSettings.isLyricsEnabled else {
            lyricsState = .unavailable("Online lyrics are turned off in Settings.")
            return
        }
        guard TextMatching.normalize(track.artistName) != "unknown artist", track.duration >= 1 else {
            lyricsState = .unavailable("Add artist and title tags to this file to look up lyrics.")
            return
        }
        if lyricsMisses.contains(lookup.cacheKey) {
            lyricsState = .unavailable("No lyrics found.")
            return
        }
        guard isLyricsPresented else {
            lyricsState = .idle
            return
        }

        lyricsState = .loading
        lyricsTask = Task { @MainActor [weak self] in
            do {
                let result = try await onlineLyrics.lookup(lookup)
                guard !Task.isCancelled, let self, self.playerState.currentTrack?.id == track.id else { return }
                switch result {
                case .found(let content):
                    self.lyricsCache.store(content, for: lookup)
                    self.lyricsState = .loaded(content)
                case .instrumental:
                    self.lyricsState = .unavailable("Instrumental.")
                case .notFound:
                    self.lyricsMisses.insert(lookup.cacheKey)
                    self.lyricsState = .unavailable("No lyrics found.")
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self, self.playerState.currentTrack?.id == track.id else { return }
                self.lyricsState = .unavailable(
                    (error as? OnlineServiceError)?.errorDescription ?? "Couldn't reach the lyrics service."
                )
            }
        }
    }

    // MARK: Album matching

    /// Pairs the scanned albums with MusicBrainz in the background and merges albums it says are one. Albums that were
    /// matched before come from the cache and apply immediately; new ones are looked up one at a time, and the catalog
    /// is refreshed every few albums so the library improves while it works.
    func startAlbumMatching() {
        albumTask?.cancel()
        guard let scanned = scannedCatalog else { return }
        guard let albumMatcher, onlineSettings.isAlbumMatchingEnabled, sourceSettings?.selectedKind == .localFolder else {
            albumMatchStatus = .off
            if catalog != scanned { replaceCatalogKeepingPosition(scanned) } // switched off: back to grouping by tags only
            return
        }

        let tracksByID = Dictionary(scanned.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var identities: [String: AlbumIdentity] = [:]
        var pending: [(albumID: String, request: AlbumMatchRequest, key: String)] = []
        var candidates = 0
        for album in scanned.albums where album.isTagged {
            let titles = album.trackIDs.compactMap { tracksByID[$0]?.title }
            guard !titles.isEmpty else { continue }
            candidates += 1
            let request = AlbumMatchRequest(albumTitle: album.title, trackTitles: titles)
            let key = AlbumMatchCache.key(for: request)
            switch albumCache.lookup(key) {
            case .matched(let identity): identities[album.id] = identity
            case .noMatch: break
            case .unknown: pending.append((album.id, request, key))
            }
        }

        applyAlbumIdentities(identities, to: scanned)
        guard !pending.isEmpty else {
            albumMatchStatus = candidates == 0 ? .off : .done(matched: identities.count, total: candidates)
            return
        }

        albumMatchStatus = .matching(done: 0, total: pending.count)
        let total = candidates
        albumTask = Task { @MainActor [weak self] in
            var finished = 0
            for item in pending {
                guard !Task.isCancelled, let self else { return }
                do {
                    let identity = try await albumMatcher.identify(item.request)
                    guard !Task.isCancelled else { return }
                    self.albumCache.store(identity, for: item.key)
                    if let identity { identities[item.albumID] = identity }
                } catch is CancellationError {
                    return
                } catch OnlineServiceError.rateLimited(let retryAfter) {
                    // Asked too fast: wait as long as the service says, then carry on with the next album.
                    try? await Task.sleep(for: .seconds(min(max(retryAfter ?? 5, 1), 60)))
                } catch {
                    // A network problem for this album: leave it uncached so it is tried again next time.
                }
                finished += 1
                self.albumMatchStatus = .matching(done: finished, total: pending.count)
                if finished % 5 == 0 { self.applyAlbumIdentities(identities, to: scanned) }
            }
            guard !Task.isCancelled, let self else { return }
            self.applyAlbumIdentities(identities, to: scanned)
            self.albumMatchStatus = .done(matched: identities.count, total: total)
        }
    }

    /// Resolves once the background album matching has finished (or been cancelled).
    func waitForAlbumMatching() async {
        await albumTask?.value
    }

    private func applyAlbumIdentities(_ identities: [String: AlbumIdentity], to scanned: MusicCatalog) {
        let refined = AlbumRefiner.refine(scanned, identities: identities)
        guard refined != catalog else { return }
        replaceCatalogKeepingPosition(refined)
    }

    /// Swaps in a refined catalog without touching playback, search or navigation, and keeps the same item selected.
    private func replaceCatalogKeepingPosition(_ newCatalog: MusicCatalog) {
        let selectedID = selectedBrowseResult?.id
        catalog = newCatalog
        let results = currentBrowseResults
        if let selectedID, let index = results.firstIndex(where: { $0.id == selectedID }) {
            selectionIndex = index
        } else {
            selectionIndex = min(selectionIndex, max(results.count - 1, 0))
        }
        artwork.refresh()
    }

    // MARK: Reporting to the system and Discord

    private var currentSnapshot: PlaybackSnapshot? {
        guard let track = playerState.currentTrack else { return nil }
        return PlaybackSnapshot(
            trackID: track.id, title: track.title, artist: track.artistName, album: track.albumTitle,
            duration: track.duration, elapsed: playerState.progress * track.duration, isPlaying: playerState.isPlaying
        )
    }

    /// Tells the system and Discord when the track, the play/pause state, or (after a seek) the position changes.
    private func reportPlaybackIfNeeded(from old: MusicPlayerState, trackChanged: Bool) {
        guard !reporters.isEmpty else { return }
        let playPauseChanged = playerState.isPlaying != old.isPlaying
        let seeked = !isTicking && !isSyncingFromEngine && playerState.progress != old.progress
        guard trackChanged || playPauseChanged || seeked else { return }
        reportPlayback()
        if trackChanged { loadNowPlayingArtwork() }
    }

    func reportPlayback() {
        let snapshot = currentSnapshot
        for reporter in reporters { reporter.report(snapshot) }
    }

    /// Adds a listener after construction (the system media controls need the controller to exist first).
    func addReporter(_ reporter: PlaybackReporting) {
        reporters.append(reporter)
        reporter.report(currentSnapshot)
        loadNowPlayingArtwork()
    }

    private func loadNowPlayingArtwork() {
        artworkTask?.cancel()
        guard let track = playerState.currentTrack, let request = artwork.request(for: .track(track)) else { return }
        artworkTask = Task { @MainActor [weak self] in
            let image = await self?.artwork.image(for: request)
            guard !Task.isCancelled, let self, self.playerState.currentTrack?.id == track.id else { return }
            for reporter in self.reporters { reporter.updateArtwork(image, forTrackID: track.id) }
        }
    }

    /// What the system's media keys and Control Center can ask for.
    var mediaCommandHandlers: MediaCommandHandlers {
        MediaCommandHandlers(
            play: { [weak self] in self?.setPlaying(true) },
            pause: { [weak self] in self?.setPlaying(false) },
            togglePlayPause: { [weak self] in self?.togglePlayPause() },
            next: { [weak self] in self?.playNext() },
            previous: { [weak self] in self?.playPrevious() },
            seek: { [weak self] seconds in self?.seek(toSeconds: seconds) }
        )
    }

    func setPlaying(_ shouldPlay: Bool) {
        guard playerState.currentTrack != nil, playerState.isPlaying != shouldPlay else { return }
        playerState.togglePlayPause()
    }

    func seek(toSeconds seconds: TimeInterval) {
        guard let track = playerState.currentTrack, track.duration > 0 else { return }
        playerState.setProgress(seconds / track.duration)
    }

    /// Resolves once the current online lyrics lookup, if any, has finished.
    func waitForLyrics() async {
        await lyricsTask?.value
    }

    private func onlineSettingsChanged() {
        artwork.isOnlineEnabled = onlineSettings.isArtworkEnabled
        artwork.refresh()
        lyricsMisses.removeAll()
        refreshLyrics()
        startAlbumMatching()
    }

    /// Shows a short message above the player, then clears it.
    private func showToast(_ message: String) {
        queueMessage = message
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.queueMessage = nil
        }
    }

    /// Hides the lyrics and equalizer panels. Opening a song list (album, artist, genre, playlist) or search calls this,
    /// so a panel never floats on top of a list. Switching between the carousels (Songs, Albums, Artists, Genres)
    /// leaves the panels alone. They only reopen when the user presses L or E.
    func closeCenterPanels() {
        isLyricsPresented = false
        isEqualizerPresented = false
        playlistPicker = nil
        pickerIndex = 0
        rowMenuTrackID = nil
        carouselActionsShown = false
    }

    func toggleLyrics() {
        isLyricsPresented.toggle()
        if isLyricsPresented {
            isEqualizerPresented = false
            refreshLyrics()
        }
    }

    func toggleEqualizer() {
        isEqualizerPresented.toggle()
        if isEqualizerPresented { isLyricsPresented = false }
    }

    /// True when the current track is played through the audio engine, so the equalizer is audible.
    var equalizerAffectsCurrentTrack: Bool {
        playerState.currentTrack?.playbackURL != nil
    }

    func seekToLyric(at index: Int) {
        let lines = currentLyrics
        guard lyricsAreSynced, let track = playerState.currentTrack, track.duration > 0, lines.indices.contains(index) else { return }
        playerState.setProgress(lines[index].time / track.duration)
    }

    var currentBrowseResults: [MusicSearchResult] {
        if let browseResultsCache { return browseResultsCache }
        let results: [MusicSearchResult]
        switch navigationState.destination {
        case .home, .songs:
            results = catalog.tracks.map(MusicSearchResult.track)
        case .albums:
            results = catalog.albums.map(MusicSearchResult.album)
        case .artists:
            results = catalog.artistsAlphabetical.map(MusicSearchResult.artist)
        case .genres:
            results = catalog.genres.map { MusicSearchResult.playlist(genrePlaylist($0)) }
        case .playlists:
            results = browsePlaylists.map(MusicSearchResult.playlist)
        case .library:
            results = catalog.tracks.filter { playerState.favoriteTrackIDs.contains($0.id) }.map(MusicSearchResult.track)
        case .search:
            results = searchResults
        case .playlistDetail:
            results = selectedPlaylistTracks.map(MusicSearchResult.track)
        }
        browseResultsCache = results
        return results
    }

    var selectedBrowseResult: MusicSearchResult? {
        guard currentBrowseResults.indices.contains(selectionIndex) else { return nil }
        return currentBrowseResults[selectionIndex]
    }

    var previousBrowseResult: MusicSearchResult? {
        carouselResult(offset: -1)
    }

    var nextBrowseResult: MusicSearchResult? {
        carouselResult(offset: 1)
    }

    var suggestedSearches: [String] {
        var seen = Set<String>()
        var suggestions: [String] = []
        for playlist in catalog.playlists {
            if seen.insert(playlist.name).inserted {
                suggestions.append(playlist.name)
                if suggestions.count == 5 { return suggestions }
            }
        }
        for album in catalog.albums {
            if seen.insert(album.title).inserted {
                suggestions.append(album.title)
                if suggestions.count == 5 { return suggestions }
            }
        }
        for track in catalog.tracks {
            if seen.insert(track.title).inserted {
                suggestions.append(track.title)
                if suggestions.count == 5 { return suggestions }
            }
        }
        return suggestions
    }

    func toggle() {
        isPresented ? dismiss() : present()
    }

    func present() {
        if panel == nil {
            panel = makePanel()
            installKeyboardMonitor()
        }
        guard let panel, let screen = screenUnderPointer() else {
            // No screen (for example a headless test host): there is nowhere to show the panel, but the
            // presented state still flips so the rest of the app behaves as if the overlay is open.
            isPresented = true
            return
        }
        panel.setFrame(screen.frame, display: false)
        panel.alphaValue = 0
        withAnimation(.easeOut(duration: 0.26)) {
            isPresented = true
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    func dismiss() {
        guard isPresented else { return }
        closeSearch()
        withAnimation(.easeIn(duration: 0.14)) {
            isPresented = false
        }

        // A headless host can enter the presented state without having a window to animate.
        // Keep the controller state reversible so tests and non-WindowServer sessions do not get stuck open.
        guard let panel else { return }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isPresented else { return }
                self.panel?.orderOut(nil)
            }
        })
    }

    func goHome() {
        isConfirmingPlaylistDelete = false
        resetSearchState(returningTo: .home)
        navigationState.returnHome()
        selectionIndex = 0
        isQueuePresented = false
    }

    func selectCategory(_ category: BrowseCategory) {
        let categories = BrowseCategory.allCases
        let from = categories.firstIndex(of: activeCategory) ?? 0
        let to = categories.firstIndex(of: category) ?? 0
        if to != from {
            categoryTransition = CategoryTransition(id: categoryTransition.id + 1, direction: to > from ? 1 : -1)
            playUISound(.scroll)
        }
        navigate(to: category.destination)
    }

    var activeCategory: BrowseCategory {
        navigationState.destination.category ?? .songs
    }

    func selectNextCategory() {
        cycleCategory(by: 1)
    }

    func selectPreviousCategory() {
        cycleCategory(by: -1)
    }

    private func cycleCategory(by step: Int) {
        let categories = BrowseCategory.allCases
        guard let current = categories.firstIndex(of: activeCategory) else { return }
        let next = ((current + step) % categories.count + categories.count) % categories.count
        selectCategory(categories[next])
        // Wrapping (last -> first) still reads as continuing in the pressed direction.
        categoryTransition.direction = step > 0 ? 1 : -1
    }

    func navigate(to destination: BrowseDestination) {
        // Switching carousel closes the add-to-playlist menu, but leaves lyrics and the equalizer open (those only
        // close when a song list or search opens).
        playlistPicker = nil
        pickerIndex = 0
        carouselActionsShown = false
        isConfirmingPlaylistDelete = false
        resetSearchState()
        navigationState.navigate(to: destination)
        selectionIndex = 0
        isQueuePresented = false
    }

    func openSearch() {
        guard !isSearchPresented else { return }
        closeCenterPanels()
        browseDestinationBeforeSearch = browseDestinationForSearch
        searchQuery = ""
        searchResults = []
        selectionIndex = 0
        isSearchPresented = true
        navigationState.navigate(to: .search)
        isQueuePresented = false
    }

    func closeSearch() {
        guard isSearchPresented || navigationState.destination == .search || !searchQuery.isEmpty else { return }
        resetSearchState()
        selectionIndex = 0
    }

    func updateSearchQuery(_ query: String) {
        // SwiftUI can call a TextField binding setter with the unchanged value; ignore it.
        guard query != searchQuery else { return }
        let normalizedQuery = MusicCatalog.normalizedSearchText(query)

        if isSearchPresented {
            // An open search panel stays open until it is explicitly closed.
            searchQuery = query
            searchResults = normalizedQuery.isEmpty ? [] : search(query)
            selectionIndex = 0
            return
        }

        // Text arriving while search is closed only opens search when it has content.
        guard !normalizedQuery.isEmpty else { return }
        browseDestinationBeforeSearch = browseDestinationForSearch
        searchQuery = query
        isSearchPresented = true
        navigationState.navigate(to: .search)
        searchResults = search(query)
        selectionIndex = 0
    }

    /// Catalog matches plus the user's own playlists, which the catalog does not know about.
    private func search(_ query: String) -> [MusicSearchResult] {
        let own = MusicCatalog(tracks: [], albums: [], artists: [], playlists: userPlaylists).search(query: query)
        return own + catalog.search(query: query)
    }

    func commitSearch() {
        let normalizedQuery = MusicCatalog.normalizedSearchText(searchQuery)
        guard !normalizedQuery.isEmpty else {
            closeSearch()
            return
        }
        recentSearches.removeAll { MusicCatalog.normalizedSearchText($0) == normalizedQuery }
        recentSearches.insert(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines), at: 0)
        recentSearches = Array(recentSearches.prefix(5))
    }

    func clearSearch() {
        guard isSearchPresented else { return }
        searchQuery = ""
        searchResults = []
        selectionIndex = 0
    }

    func select(index: Int) {
        let results = currentBrowseResults
        guard !results.isEmpty else { return }
        let newIndex = ((index % results.count) + results.count) % results.count
        if newIndex != selectionIndex {
            carouselActionsShown = false
            selectionIndex = newIndex
            playUISound(.scroll)
        } else {
            selectionIndex = newIndex
        }
    }

    func selectNext() {
        if navigationState.destination == .playlistDetail {
            // Order: PLAY ALL, then track 0, 1, 2 ...
            if detailPlayAllFocused {
                detailPlayAllFocused = false
                selectionIndex = 0
                playUISound(.scroll)
            } else if selectionIndex + 1 < currentBrowseResults.count {
                selectionIndex += 1
                playUISound(.scroll)
            }
            return
        }
        select(index: selectionIndex + 1)
    }

    func selectPrevious() {
        if navigationState.destination == .playlistDetail {
            if detailPlayAllFocused {
                return // already at the top
            } else if selectionIndex == 0 {
                detailPlayAllFocused = true // step up onto PLAY ALL
                playUISound(.scroll)
            } else {
                selectionIndex -= 1
                playUISound(.scroll)
            }
            return
        }
        select(index: selectionIndex - 1)
    }

    func confirmSelection() {
        if navigationState.destination == .playlistDetail, detailPlayAllFocused {
            if let playlist = currentPlaylist { playPlaylist(playlist) }
            return
        }
        guard let result = selectedBrowseResult else { return }
        select(result: result)
    }

    func select(result: MusicSearchResult) {
        switch result {
        case .playlist(let playlist):
            openPlaylist(playlist)
        case .album(let album):
            openAlbum(album)
        case .artist(let artist):
            openArtist(artist)
        case .track(let track):
            // Inside a song list (album, playlist, genre, artist), playing a track also queues the rest of the list
            // after it. Elsewhere (the Songs carousel, search) it just plays that one track.
            if navigationState.destination == .playlistDetail {
                playFromCurrentList(startingAt: track)
            } else {
                selectTrack(track)
            }
        }
        playUISound(.select)
    }

    /// Plays `track`, then queues the songs that come after it in the current list, then the ones before it.
    /// So picking the 3rd song of an album plays 3, 4, 5 … then 1, 2.
    func playFromCurrentList(startingAt track: MusicTrack) {
        let list = selectedPlaylistTracks
        guard let start = list.firstIndex(where: { $0.id == track.id }) else {
            selectTrack(track)
            return
        }
        let ordered = Array(list[start...] + list[..<start])
        playerState.setQueue(ordered, playingFirst: true)
    }

    /// Albums and artists open the same song list a playlist does, so every song on them can be seen and played.
    func openAlbum(_ album: MusicAlbum) {
        openDetail(MusicPlaylist(
            id: "album:" + album.id, name: album.title, description: album.artistName,
            trackIDs: album.trackIDs, accentHex: album.accentHex, artworkSeed: album.artworkSeed
        ))
    }

    /// A genre shown as a song list. It is a playlist in disguise, with an ID that says where it came from.
    func genrePlaylist(_ genre: MusicGenre) -> MusicPlaylist {
        let count = genre.trackIDs.count
        return MusicPlaylist(
            id: "genre:" + genre.id, name: genre.name, description: "\(count) \(count == 1 ? "song" : "songs")",
            trackIDs: genre.trackIDs, accentHex: genre.accentHex, artworkSeed: genre.artworkSeed
        )
    }

    func openArtist(_ artist: MusicArtist) {
        openDetail(MusicPlaylist(
            id: "artist:" + artist.id, name: artist.name, description: artist.genre,
            trackIDs: catalog.tracks.filter { $0.artistID == artist.id }.map(\.id),
            accentHex: artist.accentHex, artworkSeed: artist.artworkSeed
        ))
    }

    /// Where BACK goes from a song list: the carousel (or search results' category) at the item that was opened.
    private struct DetailReturn {
        var destination: BrowseDestination
        var selectionIndex: Int
    }

    func closeDetail() {
        rowMenuTrackID = nil
        detailPlayAllFocused = false
        let target = detailReturn ?? DetailReturn(destination: .home, selectionIndex: 0)
        detailReturn = nil
        if target.destination == .home || target.destination == .playlistDetail {
            goHome()
        } else {
            navigate(to: target.destination)
            select(index: target.selectionIndex)
        }
    }

    func openPlaylist(_ playlist: MusicPlaylist) {
        openDetail(playlist)
    }

    private func openDetail(_ playlist: MusicPlaylist) {
        closeCenterPanels()
        let wasSearching = isSearchPresented || navigationState.destination == .search
        let indexBefore = selectionIndex
        isConfirmingPlaylistDelete = false
        resetSearchState()
        if navigationState.destination != .playlistDetail {
            // From search results there is no meaningful carousel position, so go back to the start of that category.
            detailReturn = DetailReturn(destination: navigationState.destination, selectionIndex: wasSearching ? 0 : indexBefore)
        }
        navigationState.openPlaylist(playlist)
        selectionIndex = 0
        detailPlayAllFocused = true
        isQueuePresented = false
    }

    func selectTrack(_ track: MusicTrack) {
        playerState.play(track: track)
    }

    func togglePlayPause() {
        playerState.togglePlayPause()
    }

    func playPrevious() {
        playerState.previousTrack()
    }

    func playNext() {
        playerState.nextTrack() // a manual Next always moves on, even with Repeat off
    }

    var isShuffled: Bool { playerState.isShuffled }
    var repeatMode: RepeatMode { playerState.repeatMode }

    func toggleShuffle() {
        playerState.toggleShuffle()
    }

    func cycleRepeatMode() {
        playerState.cycleRepeatMode()
    }

    func setProgress(_ value: Double) {
        playerState.setProgress(value)
    }

    func toggleFavorite() {
        playerState.toggleFavorite()
    }

    func toggleFavorite(for track: MusicTrack) {
        playerState.toggleFavorite(for: track)
    }

    @discardableResult
    func enqueue(_ track: MusicTrack) -> QueueEnqueueResult {
        let result = playerState.enqueue(track)
        showToast(result == .enqueued ? "\(track.title) ADDED TO QUEUE" : "\(track.title) IS ALREADY IN QUEUE")
        return result
    }

    func toggleQueue() {
        isQueuePresented.toggle()
        if isQueuePresented { isHistoryPresented = false }
    }

    func clearQueue() {
        playerState.clearQueue()
    }

    func toggleHistory() {
        isHistoryPresented.toggle()
        if isHistoryPresented { isQueuePresented = false }
    }

    func selectHistoryTrack(_ track: MusicTrack) {
        isHistoryPresented = false
        playerState.select(track: track)
    }

    func clearPlaybackHistory() {
        playbackHistoryStore.clear()
    }

    func stop() {
        if let keyboardMonitor {
            NSEvent.removeMonitor(keyboardMonitor)
            self.keyboardMonitor = nil
        }
        automaticRescanTask?.cancel()
        localFolderWatcher?.stop()
        localFolderWatcher = nil
    }

    func makePanel() -> NSPanel {
        let panel = MusicOverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false
        let hostingView = NSHostingView(rootView: MusicOverlayView(controller: self))
        hostingView.sizingOptions = []
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView
        return panel
    }

    // MARK: Custom playlists

    private static let playlistAccents = ["#8D7BFF", "#FFB86B", "#F16D8A", "#69D4B2", "#EFA9FF", "#6BC4FF", "#FF8F6B", "#C3E86B"]

    /// The user's playlists as catalog playlists. Tracks that are not in the loaded catalog (for example when another
    /// music source is selected) are left out of the view but stay saved.
    var userPlaylists: [MusicPlaylist] {
        playlistStore.playlists.map { stored in
            let ids = stored.trackIDs.filter { trackIndex[$0] != nil }
            let hash = LocalFolderMusicProvider.stableHash(stored.id)
            return MusicPlaylist(
                id: stored.id, name: stored.name,
                description: "Your playlist · \(ids.count) \(ids.count == 1 ? "song" : "songs")",
                trackIDs: ids,
                accentHex: Self.playlistAccents[Int(hash % UInt64(Self.playlistAccents.count))],
                artworkSeed: Int(hash % 997) + 200,
                isUserCreated: true,
                coverImagePath: stored.coverImagePath
            )
        }
    }

    var browsePlaylists: [MusicPlaylist] {
        userPlaylists + catalog.playlists
    }

    /// The open playlist, read fresh so edits show immediately.
    var currentPlaylist: MusicPlaylist? {
        guard let snapshot = navigationState.selectedPlaylist else { return nil }
        return browsePlaylists.first { $0.id == snapshot.id } ?? (snapshot.isUserCreated ? nil : snapshot)
    }

    var selectedPlaylistTracks: [MusicTrack] {
        currentPlaylist?.trackIDs.compactMap { trackIndex[$0] } ?? []
    }

    func tracks(for result: MusicSearchResult) -> [MusicTrack] {
        switch result {
        case .track(let track): return [track]
        case .album(let album): return album.trackIDs.compactMap { trackIndex[$0] }
        case .artist(let artist): return catalog.tracks.filter { $0.artistID == artist.id }
        case .playlist(let playlist): return playlist.trackIDs.compactMap { trackIndex[$0] }
        }
    }

    func addToPlaylist(_ playlist: MusicPlaylist, tracks: [MusicTrack]) {
        guard playlist.isUserCreated, !tracks.isEmpty else { return }
        do {
            let added = try playlistStore.add(trackIDs: tracks.map(\.id), to: playlist.id)
            if added == 0 {
                showToast(tracks.count == 1 ? "ALREADY IN \(playlist.name.uppercased())" : "ALL \(tracks.count) SONGS ALREADY IN \(playlist.name.uppercased())")
            } else {
                showToast("ADDED \(added) \(added == 1 ? "SONG" : "SONGS") TO \(playlist.name.uppercased())")
            }
        } catch {
            showToast(error.localizedDescription.uppercased())
        }
    }

    func beginCreatePlaylist(adding tracks: [MusicTrack] = []) {
        playlistPicker = nil
        playlistEditor = PlaylistEditor(mode: .create, pendingTrackIDs: tracks.map(\.id))
        playlistDraftName = ""
        playlistEditorError = nil
        isLyricsPresented = false
        isEqualizerPresented = false
    }

    func importPlaylist(from url: URL) throws -> (playlist: UserPlaylist, skippedEntryCount: Int) {
        let imported = try PlaylistStore.M3UPlaylistFile.read(from: url, tracks: catalog.tracks)
        let playlist = try playlistStore.create(name: imported.name, trackIDs: imported.trackIDs)
        return (playlist, imported.skippedEntryCount)
    }

    func exportPlaylist(_ playlist: MusicPlaylist, to url: URL) throws {
        guard playlist.isUserCreated, let stored = playlistStore.playlist(withID: playlist.id) else {
            throw PlaylistError.notFound
        }
        let tracks = stored.trackIDs.compactMap { trackIndex[$0] }
        try PlaylistStore.M3UPlaylistFile.write(tracks: tracks, to: url)
    }

    // MARK: Add-to-playlist menu

    /// Rows of the menu: "New playlist" first, then the user's playlists.
    var pickerRowCount: Int { 1 + userPlaylists.count }

    func beginAddToPlaylist(_ tracks: [MusicTrack]) {
        guard !tracks.isEmpty else { return }
        let ids = tracks.map(\.id)
        // Pressing the same add-to-playlist button again closes the menu, like a toggle.
        if let open = playlistPicker, open.trackIDs == ids {
            playlistPicker = nil
            pickerIndex = 0
            return
        }
        let summary = tracks.count == 1 ? tracks[0].title : "\(tracks.count) songs"
        playlistPicker = PlaylistPicker(trackIDs: ids, summary: summary)
        pickerIndex = 0
        isQueuePresented = false
    }

    func movePicker(by step: Int) {
        let count = pickerRowCount
        pickerIndex = ((pickerIndex + step) % count + count) % count
        playUISound(.scroll)
    }

    func setPickerIndex(_ index: Int) {
        guard index >= 0, index < pickerRowCount, index != pickerIndex else { return }
        pickerIndex = index
        playUISound(.scroll)
    }

    /// Row 0 starts a new playlist with these songs; the others add them to that playlist.
    func confirmPicker(at index: Int? = nil) {
        guard let picker = playlistPicker else { return }
        let row = index ?? pickerIndex
        let tracks = picker.trackIDs.compactMap { trackIndex[$0] }
        playlistPicker = nil
        pickerIndex = 0
        if row == 0 {
            beginCreatePlaylist(adding: tracks)
        } else if userPlaylists.indices.contains(row - 1) {
            addToPlaylist(userPlaylists[row - 1], tracks: tracks)
        }
        playUISound(.select)
    }

    func cancelPlaylistPicker() {
        playlistPicker = nil
        pickerIndex = 0
    }

    func beginRename(_ playlist: MusicPlaylist) {
        guard playlist.isUserCreated else { return }
        playlistEditor = PlaylistEditor(mode: .rename(playlist.id))
        playlistDraftName = playlist.name
        playlistEditorError = nil
    }

    func updatePlaylistDraft(_ name: String) {
        guard name != playlistDraftName else { return }
        playlistDraftName = name
        playlistEditorError = nil
    }

    func submitPlaylistEditor() {
        guard let editor = playlistEditor else { return }
        do {
            switch editor.mode {
            case .create:
                let created = try playlistStore.create(name: playlistDraftName, trackIDs: editor.pendingTrackIDs)
                let count = created.trackIDs.count
                showToast(count > 0
                          ? "CREATED \(created.name.uppercased()) WITH \(count) \(count == 1 ? "SONG" : "SONGS")"
                          : "CREATED \(created.name.uppercased())")
            case .rename(let id):
                try playlistStore.rename(id: id, to: playlistDraftName)
                showToast("PLAYLIST RENAMED")
            }
            closePlaylistEditor()
        } catch {
            playlistEditorError = error.localizedDescription
        }
    }

    func cancelPlaylistEditor() {
        closePlaylistEditor()
    }

    private func closePlaylistEditor() {
        playlistEditor = nil
        playlistDraftName = ""
        playlistEditorError = nil
    }

    func setPlaylistCover(_ path: String?) {
        guard let playlist = currentPlaylist, playlist.isUserCreated else { return }
        playlistStore.setCoverImagePath(path, for: playlist.id)
        artwork.refresh()
        showToast(path == nil ? "COVER REMOVED" : "COVER UPDATED")
    }

    func removeFromCurrentPlaylist(_ track: MusicTrack) {
        guard let playlist = currentPlaylist, playlist.isUserCreated else { return }
        playlistStore.remove(trackID: track.id, from: playlist.id)
        showToast("REMOVED FROM \(playlist.name.uppercased())")
    }

    func moveInCurrentPlaylist(_ track: MusicTrack, by offset: Int) {
        guard let playlist = currentPlaylist, playlist.isUserCreated else { return }
        playlistStore.move(trackID: track.id, in: playlist.id, by: offset)
    }

    /// First tap asks for confirmation, second tap deletes.
    func requestDeleteCurrentPlaylist() {
        guard currentPlaylist?.isUserCreated == true else { return }
        isConfirmingPlaylistDelete = true
    }

    func cancelDeletePlaylist() {
        isConfirmingPlaylistDelete = false
    }

    func confirmDeleteCurrentPlaylist() {
        guard isConfirmingPlaylistDelete, let playlist = currentPlaylist, playlist.isUserCreated else { return }
        playlistStore.delete(id: playlist.id)
        isConfirmingPlaylistDelete = false
        navigate(to: .playlists)
        showToast("DELETED \(playlist.name.uppercased())")
    }

    /// Plays the playlist from its first song, with the rest queued after it (replacing the queue).
    func playPlaylist(_ playlist: MusicPlaylist) {
        let tracks = playlist.trackIDs.compactMap { trackIndex[$0] }
        guard !tracks.isEmpty else { return }
        playerState.setQueue(tracks, playingFirst: true)
    }

    // MARK: Queue add / remove

    /// True when the track is already waiting in the queue (used to show add vs remove).
    func isInQueue(_ track: MusicTrack) -> Bool {
        playerState.queue.contains { $0.id == track.id }
    }

    func addToQueue(_ track: MusicTrack) {
        let result = playerState.enqueue(track)
        showToast(result == .enqueued ? "\(track.title.uppercased()) ADDED TO QUEUE" : "\(track.title.uppercased()) IS ALREADY IN QUEUE")
    }

    /// Removes a track from the queue. The currently playing track cannot be removed this way.
    func removeFromQueue(_ track: MusicTrack) {
        guard playerState.currentTrack?.id != track.id else {
            showToast("CAN'T REMOVE THE PLAYING TRACK")
            return
        }
        guard isInQueue(track) else { return }
        playerState.removeFromQueue(trackID: track.id)
        showToast("\(track.title.uppercased()) REMOVED FROM QUEUE")
    }

    // MARK: Per-row options menu (the ✕ button on a song row)

    func toggleCarouselActions() {
        carouselActionsShown.toggle()
    }

    func closeCarouselActions() {
        carouselActionsShown = false
    }

    func openRowMenu(for track: MusicTrack) {
        rowMenuTrackID = (rowMenuTrackID == track.id) ? nil : track.id
    }

    func closeRowMenu() {
        rowMenuTrackID = nil
    }

    func toggleInQueue(_ track: MusicTrack) {
        if isInQueue(track) { removeFromQueue(track) } else { addToQueue(track) }
    }

    private var browseDestinationForSearch: BrowseDestination {
        navigationState.destination.category == nil && navigationState.destination != .home
            ? .home
            : navigationState.destination
    }

    private func resetSearchState(returningTo destination: BrowseDestination? = nil) {
        let wasSearchActive = isSearchPresented || navigationState.destination == .search || !searchQuery.isEmpty
        let destination = destination ?? (browseDestinationBeforeSearch == .search ? .home : browseDestinationBeforeSearch)
        isSearchPresented = false
        searchQuery = ""
        searchResults = []
        if wasSearchActive {
            navigationState.navigate(to: destination)
        }
    }

    private func carouselResult(offset: Int) -> MusicSearchResult? {
        let results = currentBrowseResults
        guard !results.isEmpty else { return nil }
        let index = ((selectionIndex + offset) % results.count + results.count) % results.count
        return results[index]
    }

    static func isTextEntryResponder(_ responder: NSResponder?) -> Bool {
        responder is NSTextField || responder is NSTextView
    }

    /// Steps back one level: close the open menu, panel, search or song list, in that order. With nothing left,
    /// Escape (`closesOverlayWhenEmpty: true`) dismisses the overlay, while Backspace leaves it open.
    func goBack(closesOverlayWhenEmpty: Bool) {
        var didGoBack = false
        if playlistPicker != nil {
            cancelPlaylistPicker()
            didGoBack = true
        } else if playlistEditor != nil {
            cancelPlaylistEditor()
            didGoBack = true
        } else if isLyricsPresented || isEqualizerPresented {
            isLyricsPresented = false
            isEqualizerPresented = false
            didGoBack = true
        } else if isSearchPresented {
            closeSearch()
            didGoBack = true
        } else if navigationState.destination == .playlistDetail {
            closeDetail()
            didGoBack = true
        } else if closesOverlayWhenEmpty {
            dismiss()
            didGoBack = true
        }
        if didGoBack { playUISound(.back) }
    }

    private func installKeyboardMonitor() {
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isPresented else { return event }
            switch event.keyCode {
            case 51 where Self.isTextEntryResponder(event.window?.firstResponder):
                return event // Backspace deletes text while a field is focused
            case 53, 51:
                // Escape (53) and Backspace (51) both step back one level.
                self.goBack(closesOverlayWhenEmpty: event.keyCode == 53)
                return nil
            default:
                guard !Self.isTextEntryResponder(event.window?.firstResponder) else { return event }
                if self.playlistPicker != nil {
                    switch event.keyCode {
                    case 126: self.movePicker(by: -1); return nil
                    case 125: self.movePicker(by: 1); return nil
                    case 36, 76, 49: self.confirmPicker(); return nil
                    default: return nil // the menu is modal: other keys do nothing while it is open
                    }
                }
                switch event.keyCode {
                case 123, 126:
                    // Left or Up: previous item in the carousel / song list.
                    self.selectPrevious()
                    return nil
                case 124, 125:
                    // Right or Down: next item.
                    self.selectNext()
                    return nil
                case 46:
                    guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
                    self.volume.toggleMute()
                    return nil
                case 27, 78: // - and keypad -
                    guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
                    self.volume.nudge(by: -VolumeSettings.step)
                    return nil
                case 24, 69: // = (the + key) and keypad +
                    guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
                    self.volume.nudge(by: VolumeSettings.step)
                    return nil
                case 14:
                    guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
                    self.toggleEqualizer()
                    return nil
                case 37:
                    guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
                    self.toggleLyrics()
                    return nil
                case 48:
                    // Tab switches category (Shift+Tab goes back); arrows are used for the carousel now.
                    guard !self.isSearchPresented, self.navigationState.destination != .playlistDetail else { return event }
                    if event.modifierFlags.contains(.shift) { self.selectPreviousCategory() } else { self.selectNextCategory() }
                    return nil
                case 49, 36, 76:
                    self.confirmSelection()
                    return nil
                default:
                    return event
                }
            }
        }
    }

    private func screenUnderPointer() -> NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main ?? NSScreen.screens.first
    }
}

extension MusicNavigationState {
    func selectedPlaylistTracks(in catalog: MusicCatalog) -> [MusicTrack] {
        guard let selectedPlaylist else { return [] }
        return selectedPlaylist.trackIDs.compactMap { id in catalog.tracks.first { $0.id == id } }
    }
}
