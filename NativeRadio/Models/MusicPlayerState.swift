import Foundation

enum QueueEnqueueResult: Equatable {
    case enqueued
    case alreadyQueued
}

/// What happens when the current song ends, or the user presses next past the end of the queue.
enum RepeatMode: String, CaseIterable, Codable, Equatable {
    case off      // stop at the end of the queue
    case all      // wrap back to the start
    case one      // play the same song again

    /// The next mode when the repeat button is pressed.
    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

struct MusicPlayerState: Equatable {
    private(set) var queue: [MusicTrack]
    private(set) var currentIndex: Int
    private(set) var isPlaying: Bool
    private(set) var progress: Double
    private(set) var favoriteTrackIDs: Set<String>
    private(set) var stoppedTrack: MusicTrack?
    private(set) var isShuffled = false
    private(set) var repeatMode: RepeatMode = .off
    /// The order shuffle plays in: positions into `queue`. Empty when not shuffled.
    private var shuffleOrder: [Int] = []

    init(
        queue: [MusicTrack] = Array(MockMusicData.tracks.prefix(1)),
        currentIndex: Int = 0,
        favoriteTrackIDs: Set<String> = []
    ) {
        self.queue = queue
        self.currentIndex = queue.isEmpty ? 0 : max(0, min(currentIndex, queue.count - 1))
        self.isPlaying = false
        self.progress = 0
        self.favoriteTrackIDs = favoriteTrackIDs
        self.stoppedTrack = nil
    }

    var currentTrack: MusicTrack? {
        if let stoppedTrack { return stoppedTrack }
        guard queue.indices.contains(currentIndex) else { return nil }
        return queue[currentIndex]
    }

    var canClearQueue: Bool {
        !queue.isEmpty && (stoppedTrack != nil || queue.count > 1)
    }

    var isCurrentTrackFavorite: Bool {
        guard let currentTrack else { return false }
        return favoriteTrackIDs.contains(currentTrack.id)
    }

    mutating func togglePlayPause() {
        guard currentTrack != nil else { return }
        restoreStoppedTrackToQueue()
        isPlaying.toggle()
    }

    mutating func play() {
        guard currentTrack != nil else { return }
        restoreStoppedTrackToQueue()
        isPlaying = true
    }

    mutating func pause() {
        isPlaying = false
    }

    mutating func select(track: MusicTrack) {
        stoppedTrack = nil
        if let index = queue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = index
        } else {
            queue.append(track)
            currentIndex = queue.count - 1
        }
        progress = 0
        isPlaying = true
        rebuildShuffleOrder()
    }

    mutating func play(track: MusicTrack) {
        select(track: track)
    }

    /// Advances to the next song. `auto` is true when a song finished on its own (so Repeat One replays it);
    /// a manual Next always moves on. Returns false when the queue is finished and Repeat is off.
    @discardableResult
    mutating func next(auto: Bool = false) -> Bool {
        guard !queue.isEmpty else { return false }
        if stoppedTrack != nil {
            stoppedTrack = nil
            currentIndex = playOrder.first ?? 0
            progress = 0
            rebuildShuffleOrder()
            return true
        }
        if auto && repeatMode == .one { progress = 0; return true }

        let order = playOrder
        guard let position = order.firstIndex(of: currentIndex) else { currentIndex = order.first ?? 0; progress = 0; return true }
        if position + 1 < order.count {
            currentIndex = order[position + 1]
        } else if repeatMode == .all || !auto {
            // Wrap: always on a manual Next, and on auto-advance only when repeating the whole queue.
            guard repeatMode != .off || !auto else { return false }
            currentIndex = order.first ?? 0
        } else {
            return false // end of the queue, repeat off: stop
        }
        progress = 0
        return true
    }

    mutating func previous() {
        guard stoppedTrack == nil else { return }
        guard !queue.isEmpty else { return }
        // Pressing previous in the first few seconds goes back; later it restarts the song.
        if progress > 0.03 { progress = 0; return }
        let order = playOrder
        guard let position = order.firstIndex(of: currentIndex) else { progress = 0; return }
        currentIndex = position > 0 ? order[position - 1] : order[order.count - 1]
        progress = 0
    }

    mutating func nextTrack(auto: Bool = false) {
        _ = next(auto: auto)
    }

    /// Removes the finished track from the queue and advances, keeping the final track stopped outside the queue.
    /// Repeat One restarts the current track; Repeat All rotates completed tracks to the end.
    @discardableResult
    mutating func finishCurrentTrack() -> MusicTrack? {
        guard let finishedTrack = currentTrack else { return nil }
        let order = playOrder
        guard let position = order.firstIndex(of: currentIndex) else { return nil }

        if repeatMode == .one {
            stoppedTrack = nil
            progress = 0
            isPlaying = true
            return finishedTrack
        }

        var upcoming = Array(order.dropFirst(position + 1))
        if repeatMode == .all {
            upcoming.append(contentsOf: order.prefix(position))
            upcoming.append(currentIndex)
        }

        if upcoming.isEmpty {
            queue = []
            currentIndex = 0
            stoppedTrack = finishedTrack
            progress = 0
            isPlaying = false
            shuffleOrder = []
            return finishedTrack
        }

        stoppedTrack = nil
        queue = upcoming.map { queue[$0] }
        currentIndex = 0
        progress = 0
        isPlaying = !queue.isEmpty
        shuffleOrder = isShuffled ? Array(queue.indices) : []
        return finishedTrack
    }

    mutating func previousTrack() {
        previous()
    }

    /// The indices of `queue` in the order they play: shuffled order when shuffle is on, otherwise 0,1,2,...
    private var playOrder: [Int] {
        isShuffled && shuffleOrder.count == queue.count ? shuffleOrder : Array(queue.indices)
    }

    mutating func toggleShuffle() {
        setShuffled(!isShuffled)
    }

    mutating func setShuffled(_ shuffled: Bool) {
        guard shuffled != isShuffled else { return }
        isShuffled = shuffled
        rebuildShuffleOrder()
    }

    mutating func cycleRepeatMode() {
        repeatMode = repeatMode.next
    }

    mutating func setRepeatMode(_ mode: RepeatMode) {
        repeatMode = mode
    }

    /// Reshuffles, keeping the current song first so it keeps playing.
    private mutating func rebuildShuffleOrder() {
        guard isShuffled, !queue.isEmpty else { shuffleOrder = []; return }
        if stoppedTrack != nil {
            shuffleOrder = Array(queue.indices).shuffled()
            return
        }
        var rest = Array(queue.indices).filter { $0 != currentIndex }
        rest.shuffle()
        shuffleOrder = [currentIndex] + rest
    }

    mutating func setProgress(_ value: Double) {
        progress = min(max(value, 0), 1)
    }

    mutating func advance(by seconds: TimeInterval) {
        guard let currentTrack, currentTrack.duration > 0 else { return }
        setProgress(progress + seconds / currentTrack.duration)
    }

    mutating func toggleFavorite() {
        guard let currentTrack else { return }
        toggleFavorite(for: currentTrack)
    }

    mutating func toggleFavorite(for track: MusicTrack) {
        if favoriteTrackIDs.contains(track.id) {
            favoriteTrackIDs.remove(track.id)
        } else {
            favoriteTrackIDs.insert(track.id)
        }
    }

    @discardableResult
    mutating func enqueue(_ track: MusicTrack) -> QueueEnqueueResult {
        guard !queue.contains(where: { $0.id == track.id }) else { return .alreadyQueued }
        queue.append(track)
        if isShuffled { shuffleOrder.append(queue.count - 1) } // a new song plays last in the shuffle
        return .enqueued
    }

    @discardableResult
    mutating func enqueue(contentsOf tracks: [MusicTrack]) -> [QueueEnqueueResult] {
        tracks.map { enqueue($0) }
    }

    /// Replaces the whole queue with `tracks`. With `playingFirst`, starts at the first and plays; otherwise keeps
    /// the state paused at the start. Used by "Play All" and by playing a track in the context of its list.
    mutating func setQueue(_ tracks: [MusicTrack], playingFirst: Bool) {
        stoppedTrack = nil
        queue = tracks
        currentIndex = 0
        progress = 0
        isPlaying = playingFirst && !tracks.isEmpty
        rebuildShuffleOrder()
    }

    mutating func refreshTracks(with tracks: [MusicTrack]) {
        let catalog = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let currentID = currentTrack?.id
        let wasPlaying = isPlaying
        queue = queue.compactMap { track in
            catalog[track.id] ?? (stoppedTrack == nil && track.id == currentID ? track : nil)
        }
        if let stoppedTrack {
            self.stoppedTrack = catalog[stoppedTrack.id] ?? stoppedTrack
            currentIndex = 0
        } else {
            currentIndex = currentID.flatMap { id in queue.firstIndex { $0.id == id } } ?? 0
        }
        isPlaying = wasPlaying && currentTrack != nil
        if currentTrack == nil { progress = 0 }
        rebuildShuffleOrder()
    }

    mutating func removeFromQueue(trackID: String) {
        guard let index = queue.firstIndex(where: { $0.id == trackID }),
              stoppedTrack != nil || currentTrack?.id != trackID else { return }
        queue.remove(at: index)
        if queue.isEmpty {
            currentIndex = 0
            isPlaying = false
            progress = 0
        } else if index < currentIndex {
            currentIndex -= 1
        } else if currentIndex >= queue.count {
            currentIndex = queue.count - 1
        }
        rebuildShuffleOrder()
    }

    mutating func clearQueue() {
        guard let currentTrack else {
            queue.removeAll()
            stoppedTrack = nil
            currentIndex = 0
            isPlaying = false
            progress = 0
            shuffleOrder = []
            return
        }

        queue = [currentTrack]
        stoppedTrack = nil
        currentIndex = 0
        rebuildShuffleOrder()
    }

    private mutating func restoreStoppedTrackToQueue() {
        guard let stoppedTrack else { return }
        queue.insert(stoppedTrack, at: 0)
        self.stoppedTrack = nil
        currentIndex = 0
        progress = 0
        rebuildShuffleOrder()
    }
}
