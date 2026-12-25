import AppKit
import MediaPlayer

final class ImageBox: @unchecked Sendable {
    let image: NSImage
    init(_ image: NSImage) { self.image = image }
}

/// Connects the app to macOS: the keyboard media keys (play/pause, next, previous), headphone and AirPods buttons,
/// and the Now Playing widget in Control Center, which also gets the song, artwork and a scrubber.
///
/// This is the system's own mechanism, so it needs no Accessibility permission. macOS sends media keys to the app that
/// most recently started playing, so another player that starts afterwards takes them over.
@MainActor
final class SystemMediaControls: PlaybackReporting {
    private var tokens: [(MPRemoteCommand, Any)] = []
    private var artwork: (trackID: String, image: NSImage)?
    private var latest: PlaybackSnapshot?

    init(handlers: MediaCommandHandlers) {
        let center = MPRemoteCommandCenter.shared()
        register(center.playCommand, Self.simpleHandler(handlers.play))
        register(center.pauseCommand, Self.simpleHandler(handlers.pause))
        register(center.togglePlayPauseCommand, Self.simpleHandler(handlers.togglePlayPause))
        register(center.nextTrackCommand, Self.simpleHandler(handlers.next))
        register(center.previousTrackCommand, Self.simpleHandler(handlers.previous))
        register(center.changePlaybackPositionCommand, Self.seekHandler(handlers.seek))

        // Not offered: these would have no meaning for this player.
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.seekForwardCommand.isEnabled = false
        center.seekBackwardCommand.isEnabled = false
        center.changeRepeatModeCommand.isEnabled = false
        center.changeShuffleModeCommand.isEnabled = false
        center.likeCommand.isEnabled = false
        center.dislikeCommand.isEnabled = false
        center.bookmarkCommand.isEnabled = false
    }

    private func register(_ command: MPRemoteCommand, _ handler: @escaping @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        command.isEnabled = true
        tokens.append((command, command.addTarget(handler: handler)))
    }

    // macOS calls these handlers on its own thread. They are built in `nonisolated` functions on purpose: a closure
    // written inside this @MainActor class would be treated as main-actor-only, and Swift 6 traps (EXC_BREAKPOINT)
    // when the system then calls it from another thread. Each one only hops to the main actor and returns.

    nonisolated static func simpleHandler(
        _ action: @escaping @MainActor @Sendable () -> Void
    ) -> @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { _ in
            Task { @MainActor in action() }
            return .success
        }
    }

    nonisolated static func seekHandler(
        _ seek: @escaping @MainActor @Sendable (TimeInterval) -> Void
    ) -> @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in seek(position) }
            return .success
        }
    }

    /// The system may ask for the artwork at any size, from any thread, so this must not be main-actor isolated.
    nonisolated static func makeArtwork(_ box: ImageBox) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: box.image.size) { _ in box.image }
    }

    func report(_ snapshot: PlaybackSnapshot?) {
        latest = snapshot
        publish()
    }

    func updateArtwork(_ image: NSImage?, forTrackID trackID: String) {
        if let image { artwork = (trackID, image) } else if artwork?.trackID == trackID { artwork = nil }
        if latest?.trackID == trackID { publish() }
    }

    /// Removes the Now Playing entry and the command handlers (when the app quits).
    func stop() {
        report(nil)
        for (command, token) in tokens { command.removeTarget(token) }
        tokens.removeAll()
    }

    private func publish() {
        let center = MPNowPlayingInfoCenter.default()
        guard let snapshot = latest else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: snapshot.title,
            MPMediaItemPropertyArtist: snapshot.artist,
            MPMediaItemPropertyAlbumTitle: snapshot.album,
            MPMediaItemPropertyPlaybackDuration: snapshot.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: snapshot.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: snapshot.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if let artwork, artwork.trackID == snapshot.trackID {
            info[MPMediaItemPropertyArtwork] = Self.makeArtwork(ImageBox(artwork.image))
        }
        center.nowPlayingInfo = info
        center.playbackState = snapshot.isPlaying ? .playing : .paused
    }
}
