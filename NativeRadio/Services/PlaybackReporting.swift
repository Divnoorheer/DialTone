import AppKit
import Foundation

/// What is playing right now, as seen by things outside the app (the system's Now Playing, Discord).
struct PlaybackSnapshot: Equatable, Sendable {
    let trackID: String
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let elapsed: TimeInterval
    let isPlaying: Bool
}

/// Receives a snapshot whenever the track, play/pause state or position (after a seek) changes.
/// `nil` means nothing is playing. It is not called on every clock tick; listeners extrapolate from `elapsed`.
@MainActor
protocol PlaybackReporting: AnyObject {
    func report(_ snapshot: PlaybackSnapshot?)
    /// Cover art for the track with this ID, once it has been found.
    func updateArtwork(_ image: NSImage?, forTrackID trackID: String)
}

extension PlaybackReporting {
    func updateArtwork(_ image: NSImage?, forTrackID trackID: String) {}
}

/// What the system's media keys, Control Center and headphones can ask the app to do.
struct MediaCommandHandlers: Sendable {
    var play: @MainActor @Sendable () -> Void
    var pause: @MainActor @Sendable () -> Void
    var togglePlayPause: @MainActor @Sendable () -> Void
    var next: @MainActor @Sendable () -> Void
    var previous: @MainActor @Sendable () -> Void
    var seek: @MainActor @Sendable (TimeInterval) -> Void
}
