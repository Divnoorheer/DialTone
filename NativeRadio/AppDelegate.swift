import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let shortcutManager = GlobalShortcutManager()
    let sourceSettings: MusicSourceSettings
    let equalizerSettings: EqualizerSettings
    let volumeSettings: VolumeSettings
    let discordSettings: DiscordSettings
    let discordPresence: DiscordPresenceManager
    private var mediaControls: SystemMediaControls?
    let onlineSettings: OnlineServicesSettings
    let artworkStore: ArtworkStore
    let lyricsCache: LyricsCache
    let albumCache: AlbumMatchCache
    let playlistStore: PlaylistStore
    let favoriteTrackStore: FavoriteTrackStore
    let playbackHistoryStore: PlaybackHistoryStore
    let overlayController: MusicOverlayController
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?

    override init() {
        let settings = MusicSourceSettings()
        sourceSettings = settings
        let equalizer = EqualizerSettings()
        equalizerSettings = equalizer
        let volume = VolumeSettings()
        volumeSettings = volume
        let discordSettings = DiscordSettings()
        self.discordSettings = discordSettings
        let presence = DiscordPresenceManager(settings: discordSettings)
        discordPresence = presence
        let online = OnlineServicesSettings()
        let artwork = ArtworkStore(online: MusicBrainzArtworkProvider(), artistImages: MusicBrainzArtistImageProvider(), diskCache: .standard())
        let lyrics = LyricsCache.standard()
        let playlists = PlaylistStore()
        let favorites = FavoriteTrackStore()
        onlineSettings = online
        artworkStore = artwork
        lyricsCache = lyrics
        let albums = AlbumMatchCache.standard()
        albumCache = albums
        playlistStore = playlists
        favoriteTrackStore = favorites
        let history = PlaybackHistoryStore()
        playbackHistoryStore = history
        overlayController = MusicOverlayController(
            sourceSettings: settings,
            equalizer: equalizer,
            volume: volume,
            onlineSettings: online,
            onlineLyrics: LRCLIBLyricsProvider(),
            lyricsCache: lyrics,
            artwork: artwork,
            playlistStore: playlists,
            favoriteTrackStore: favorites,
            playbackHistoryStore: history,
            reporters: [presence],
            albumMatcher: MusicBrainzAlbumMatcher(),
            albumCache: albums
        )
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureStatusItem()
        shortcutManager.onToggle = { [weak self] in self?.overlayController.toggle() }
        overlayController.onOpenSettings = { [weak self] in self?.showSettings() }

        // Media keys, headphone buttons and Control Center. Needs the controller, so it is attached after launch.
        let controls = SystemMediaControls(handlers: overlayController.mediaCommandHandlers)
        mediaControls = controls
        overlayController.addReporter(controls)
        shortcutManager.start()
    }

    @objc func showMusicBrowser() {
        overlayController.toggle()
    }

    /// Opens (or re-focuses) the settings window. The window is owned here rather than by a SwiftUI
    /// `Settings` scene because a menu-bar-only app cannot reliably open that scene from a menu item.
    @objc func showSettings() {
        // The music overlay sits above normal windows, so close it before showing settings.
        overlayController.dismiss()

        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView(
                shortcutManager: shortcutManager,
                sourceSettings: sourceSettings,
                onlineSettings: onlineSettings,
                discordSettings: discordSettings,
                discordPresence: discordPresence,
                controller: overlayController,
                clearOnlineCaches: { [weak self] in self?.clearOnlineCaches() }
            ))
            let window = NSWindow(contentViewController: hosting)
            window.title = "Dialtone Settings"
            // Resizable, so the scrolling settings can be made taller; capped by the view's own height limits.
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 540, height: 640))
            window.contentMinSize = NSSize(width: 540, height: 360)
            window.center()
            settingsWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Deletes downloaded lyrics and artwork. They are fetched again the next time they are needed.
    func clearOnlineCaches() {
        lyricsCache.clear()
        albumCache.clear()
        artworkStore.clearCache()
        overlayController.refreshLyrics()
    }

    var isSettingsWindowVisible: Bool {
        settingsWindow?.isVisible ?? false
    }

    func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(menuItem(title: "Show Music Browser", action: #selector(showMusicBrowser)))
        menu.addItem(menuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(menuItem(title: "Quit Dialtone", action: #selector(quitApp)))
        return menu
    }

    func applicationWillTerminate(_ notification: Notification) {
        shortcutManager.stop()
        mediaControls?.stop()
        discordPresence.stop()
        overlayController.stop()
        overlayController.dismiss()
        statusItem = nil
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            if let image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: "Dialtone") {
                image.isTemplate = true
                button.image = image
                button.toolTip = "Dialtone"
            } else {
                button.title = "DIAL"
                button.toolTip = "Dialtone"
            }
        }
        item.menu = makeStatusMenu()
        statusItem = item
    }

    private func menuItem(title: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        if !keyEquivalent.isEmpty {
            item.keyEquivalentModifierMask = [.command]
        }
        return item
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
