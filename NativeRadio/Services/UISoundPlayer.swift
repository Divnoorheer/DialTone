import AppKit

/// The three supplied UI sounds and their existing feature mapping.
enum UISound: String, CaseIterable, Hashable {
    case back = "back ui"
    case scroll = "scroll"
    case select = "select"
}

@MainActor
protocol UISoundPlaying: AnyObject {
    func play(_ sound: UISound)
}

/// Loads the supplied UI sounds from the app bundle without changing their mapping.
@MainActor
final class UISoundPlayer: NSObject, UISoundPlaying, NSSoundDelegate {
    private let sounds: [UISound: NSSound]
    private let scrollSoundURL: URL?
    private var activeScrollSounds: [NSSound] = []

    init(bundle: Bundle = .main) {
        scrollSoundURL = bundle.url(forResource: UISound.scroll.rawValue, withExtension: "wav")
        sounds = Dictionary(uniqueKeysWithValues: UISound.allCases.compactMap { sound in
            guard let url = bundle.url(forResource: sound.rawValue, withExtension: "wav") else { return nil }
            guard let player = NSSound(contentsOf: url, byReference: false) else { return nil }
            return (sound, player)
        })
        super.init()
    }

    func play(_ sound: UISound) {
        guard sound == .scroll else {
            sounds[sound]?.play()
            return
        }

        // NSSound can only play one instance at a time. Create one player per scroll request so rapid
        // navigation events can overlap instead of restarting or dropping the previous request.
        guard let scrollSoundURL, let player = NSSound(contentsOf: scrollSoundURL, byReference: false) else { return }
        player.delegate = self
        activeScrollSounds.append(player)
        if !player.play() {
            activeScrollSounds.removeAll { $0 === player }
        }
    }

    func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
        activeScrollSounds.removeAll { $0 === sound }
    }
}
