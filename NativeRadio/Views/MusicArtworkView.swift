import AppKit
import SwiftUI

/// Holds the downloaded or embedded cover for one artwork view.
@MainActor
final class ArtworkImageLoader: ObservableObject {
    @Published private(set) var image: NSImage?

    func load(_ source: ArtworkSource, customImagePath: String?, from store: ArtworkStore) async {
        // A playlist with a cover the user chose uses it directly, ahead of anything the store would find.
        if let customImagePath, let custom = NSImage(contentsOfFile: customImagePath) {
            image = custom
            return
        }
        guard let request = store.request(for: source) else {
            image = nil
            return
        }
        let loaded = await store.image(for: request)
        guard !Task.isCancelled else { return }
        image = loaded
    }
}

/// Real cover art when it can be found (embedded in the file, a cover.jpg beside it, or online), otherwise generated artwork.
struct MusicArtworkView: View {
    let title: String
    let accentHex: String
    let artworkSeed: Int
    var size: CGFloat
    private let source: ArtworkSource
    /// Genres are shown as a flat colour, not generated geometry.
    private let solidColorOnly: Bool
    /// A cover image the user chose for a playlist, used ahead of any lookup.
    private let customImagePath: String?

    @EnvironmentObject private var store: ArtworkStore
    @StateObject private var loader = ArtworkImageLoader()

    init(result: MusicSearchResult, size: CGFloat) {
        self.title = result.title
        self.accentHex = result.accentHex
        self.artworkSeed = result.artworkSeed
        self.size = size
        self.source = .result(result)
        if case .playlist(let playlist) = result {
            self.solidColorOnly = playlist.id.hasPrefix("genre:")
            self.customImagePath = playlist.coverImagePath
        } else {
            self.solidColorOnly = false
            self.customImagePath = nil
        }
    }

    init(track: MusicTrack, size: CGFloat) {
        self.title = track.title
        self.accentHex = track.accentHex
        self.artworkSeed = track.artworkSeed
        self.size = size
        self.source = .track(track)
        self.solidColorOnly = false
        self.customImagePath = nil
    }

    var body: some View {
        Group {
            if solidColorOnly {
                // Genres never load an image; they are always the solid tile with their name.
                solidArtwork(showTitle: true)
            } else {
                // A flat colour tile is the default for everything until (or unless) a real image loads.
                solidArtwork(showTitle: false)
                    .overlay {
                        if let image = loader.image {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: size, height: size)
                                .clipped()
                                .transition(.opacity)
                        }
                    }
                    .animation(.easeInOut(duration: 0.25), value: loader.image != nil)
                    .task(id: LoadID(source: source, custom: customImagePath, revision: store.revision)) {
                        await loader.load(source, customImagePath: customImagePath, from: store)
                    }
            }
        }
    }

    private struct LoadID: Hashable {
        let source: ArtworkSource
        let custom: String?
        let revision: Int
    }

    /// A flat colour tile, the default artwork when no image is available. For genres it carries the genre name.
    private func solidArtwork(showTitle: Bool) -> some View {
        let accent = Color(hex: accentHex)
        return ZStack {
            // A gentle darkening toward the bottom keeps any text readable whatever colour the tile is.
            LinearGradient(colors: [accent, accent.opacity(0.75), Color.black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
            if showTitle {
                Text(title.uppercased())
                    .font(RadioTypography.pricedown(size: size * 0.24))
                    .tracking(0.6)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.55), radius: max(1, size * 0.01), y: max(1, size * 0.006))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.45)
                    .padding(size * 0.09)
            } else {
                // A small music glyph marks a tile that is waiting for, or has no, cover art.
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.3, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Rectangle())
        .overlay { Rectangle().stroke(Color.white.opacity(0.28), lineWidth: max(1, size * 0.006)) }
        .accessibilityLabel(showTitle ? "\(title) genre" : "Artwork for \(title)")
    }

}
private extension Color {
    init(hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var number: UInt64 = 0
        Scanner(string: value).scanHexInt64(&number)
        self.init(red: Double((number >> 16) & 0xFF) / 255, green: Double((number >> 8) & 0xFF) / 255, blue: Double(number & 0xFF) / 255)
    }
}
