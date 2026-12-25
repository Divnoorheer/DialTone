import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var shortcutManager: GlobalShortcutManager
    @ObservedObject var sourceSettings: MusicSourceSettings
    @ObservedObject var onlineSettings: OnlineServicesSettings
    @ObservedObject var discordSettings: DiscordSettings
    @ObservedObject var discordPresence: DiscordPresenceManager
    @ObservedObject var controller: MusicOverlayController
    var clearOnlineCaches: () -> Void = {}
    @State private var playlistFileStatus: String?

    var body: some View {
        // A grouped Form on macOS clips rather than scrolls, so it is placed inside a ScrollView. The window is
        // resizable, and this scrolls whenever the content is taller than the window.
        ScrollView {
            formContent
                .padding(.vertical, 8)
        }
        .frame(width: 540)
        .frame(minHeight: 360, idealHeight: 640, maxHeight: 820)
    }

    private var formContent: some View {
        Form {
            musicSourceSection
            playlistFilesSection
            onlineServicesSection
            discordSection
            Section("Global shortcut") {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Open music browser")
                        Text("Works while another app is active").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(shortcutManager.isRecording ? "Press keys…" : shortcutManager.binding.displayName)
                        .font(.system(.body, design: .monospaced))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                }
                HStack {
                    Button(shortcutManager.isRecording ? "Cancel" : "Record shortcut") {
                        if shortcutManager.isRecording { shortcutManager.cancelRecording() } else { shortcutManager.beginRecording() }
                    }
                    Button("Restore ⌥Q") { shortcutManager.restoreDefault() }
                        .disabled(shortcutManager.binding == .defaultBinding)
                }
                HStack {
                    Image(systemName: shortcutManager.isShortcutRegistered ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(shortcutManager.isShortcutRegistered ? .green : .orange)
                    Text(shortcutManager.isShortcutRegistered
                         ? "Shortcut active"
                         : "Shortcut unavailable. Use the menu-bar Show Music Browser command.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Text("Browse and play music from a folder on this Mac. The default shortcut is Option+Q. Press Escape or the shortcut again to dismiss the music browser.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 540)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var albumMatchStatusView: some View {
        switch controller.albumMatchStatus {
        case .off:
            EmptyView()
        case .matching(let done, let total):
            HStack(spacing: 8) {
                ProgressView(value: Double(done), total: Double(max(total, 1))).frame(width: 120)
                Text("Matching albums… \(done) of \(total)").font(.footnote).foregroundStyle(.secondary)
            }
        case .done(let matched, let total):
            Text("Matched \(matched) of \(total) albums with MusicBrainz.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: Discord

    private var discordSection: some View {
        Section("Discord Rich Presence") {
            Toggle(isOn: Binding(get: { discordSettings.isEnabled }, set: { discordSettings.setEnabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show what I'm listening to on Discord")
                    Text("Other people on Discord can see this. It is off until you turn it on, and the Discord desktop app must be running.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if discordSettings.isEnabled {
                TextField("Application ID", text: Binding(
                    get: { discordSettings.applicationID },
                    set: { discordSettings.setApplicationID($0) }
                ))
                .font(.system(.body, design: .monospaced))
                Toggle("Show song title and artist", isOn: Binding(
                    get: { discordSettings.showsTrackDetails },
                    set: { discordSettings.setShowsTrackDetails($0) }
                ))
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: discordStatusSymbol).foregroundStyle(discordStatusColor)
                    Text(discordStatusText).font(.footnote).foregroundStyle(.secondary)
                }
                Text("Discord needs an application to attach the presence to. Create one for free at discord.com/developers/applications, name it what you want shown after \"Listening to\", and paste its Application ID here.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Optional album art: upload a Rich Presence asset to your Discord application using the album key, such as “album_neon_weather” for “Neon Weather”. Local cover files are not sent to Discord.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var discordStatusSymbol: String {
        switch discordPresence.status {
        case .connected: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .waitingForDiscord: return "clock"
        case .idle, .off: return "circle"
        }
    }

    private var discordStatusColor: Color {
        switch discordPresence.status {
        case .connected: return .green
        case .failed: return .orange
        default: return .secondary
        }
    }

    private var discordStatusText: String {
        switch discordPresence.status {
        case .off: return "Off."
        case .idle: return "Ready. Play a song to show it on your profile."
        case .waitingForDiscord:
            if let error = discordPresence.connectionError {
                return "\(error) Retrying automatically."
            }
            return "Waiting for the Discord app. This retries automatically."
        case .connected: return "Connected. Your listening is showing on your Discord profile."
        case .failed(let message): return message
        }
    }

    // MARK: Online services

    private var onlineServicesSection: some View {
        Section("Online services") {
            Toggle(isOn: Binding(get: { onlineSettings.isLyricsEnabled }, set: { onlineSettings.setLyricsEnabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Find lyrics online")
                    Text("Synced lyrics from LRCLIB (lrclib.net). Sends the song title, artist, album and length.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: Binding(get: { onlineSettings.isArtworkEnabled }, set: { onlineSettings.setArtworkEnabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Find missing artwork online")
                    Text("Covers from MusicBrainz and the Cover Art Archive. Sends the artist and album name.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: Binding(get: { onlineSettings.isAlbumMatchingEnabled }, set: { onlineSettings.setAlbumMatchingEnabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Match albums online")
                    Text("Groups songs into the right album using MusicBrainz, even when featured artists differ. Sends song and album titles, not artists.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            albumMatchStatusView
            Text("Artwork inside your files and cover.jpg / folder.jpg images are always used first, and a .lrc file next to a song is used before searching online.")
                .font(.footnote).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("fanart.tv API key (optional)")
                TextField("Personal API key", text: Binding(
                    get: { onlineSettings.fanartKey },
                    set: { onlineSettings.setFanartKey($0) }
                ))
                .textFieldStyle(.roundedBorder)
                Text("With a key, artist photos come from fanart.tv first, which has a portrait for far more artists. Get a free personal key at fanart.tv/get-an-api-key (non-commercial use; please keep its attribution). Without a key, Dialtone falls back to one of the artist's album covers.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Contact (sent to the online services)")
                TextField("you@example.com or your project URL", text: Binding(
                    get: { onlineSettings.contact },
                    set: { onlineSettings.setContact($0) }
                ))
                .textFieldStyle(.roundedBorder)
                Text("LRCLIB, MusicBrainz and Wikimedia ask each app to identify itself. Enter your own email or page here; if you were given this app, replace the previous owner's. Leave it empty to use a neutral default.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Clear downloaded lyrics and artwork") { clearOnlineCaches() }
                Spacer()
            }
        }
    }

    // MARK: Music source

    private var musicSourceSection: some View {
        Section("Music source") {
            ForEach(MusicProviderKind.allCases) { kind in
                providerRow(kind)
            }

            if sourceSettings.selectedKind == .localFolder {
                HStack(spacing: 8) {
                    Text(sourceSettings.localFolderURL?.path ?? "No folder chosen")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Choose Folder…") { chooseFolder() }
                    Button("Rescan") { controller.rescanLocalMusic() }
                        .disabled(sourceSettings.localFolderURL == nil)
                }
            }

            sourceStatus
        }
    }

    private var playlistFilesSection: some View {
        Section("Playlist files") {
            HStack {
                Button("Import M3U…", action: importPlaylistFile)
                    .disabled(controller.catalog.tracks.isEmpty)
                Text("M3U and M3U8 files are matched against the selected music folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if controller.userPlaylists.isEmpty {
                Text("Create a playlist in the music browser to export it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(controller.userPlaylists) { playlist in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(playlist.name)
                            Text("\(playlist.trackIDs.count) \(playlist.trackIDs.count == 1 ? "song" : "songs")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Export…") { exportPlaylist(playlist) }
                            .disabled(playlist.trackIDs.isEmpty)
                    }
                }
            }

            if let playlistFileStatus {
                Text(playlistFileStatus)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func importPlaylistFile() {
        let panel = NSOpenPanel()
        let playlistTypes = ["m3u", "m3u8"].compactMap { UTType(filenameExtension: $0) }
        if !playlistTypes.isEmpty {
            panel.allowedContentTypes = playlistTypes
        }
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        panel.message = "Import tracks that are already in your selected music folder."
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let result = try controller.importPlaylist(from: url)
            let importedCount = result.playlist.trackIDs.count
            let skipped = result.skippedEntryCount
            playlistFileStatus = skipped == 0
                ? "Imported \(result.playlist.name) with \(importedCount) songs."
                : "Imported \(result.playlist.name) with \(importedCount) songs; skipped \(skipped) entries not found in your library."
        } catch {
            playlistFileStatus = "Import failed: \(error.localizedDescription)"
        }
    }

    private func exportPlaylist(_ playlist: MusicPlaylist) {
        let panel = NSSavePanel()
        if let m3u8Type = UTType(filenameExtension: "m3u8") {
            panel.allowedContentTypes = [m3u8Type]
        }
        panel.nameFieldStringValue = "\(playlist.name).m3u8"
        panel.isExtensionHidden = false
        panel.prompt = "Export"
        panel.message = "Export this playlist as an M3U8 file."
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try controller.exportPlaylist(playlist, to: url)
            playlistFileStatus = "Exported \(playlist.name) to \(url.lastPathComponent)."
        } catch {
            playlistFileStatus = "Export failed: \(error.localizedDescription)"
        }
    }

    private func providerRow(_ kind: MusicProviderKind) -> some View {
        let isSelected = sourceSettings.selectedKind == kind
        return Button { sourceSettings.select(kind) } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(kind.isAvailable ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(kind.title)
                        if let reason = kind.unavailableReason {
                            Text(reason)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.quaternary, in: Capsule())
                        }
                    }
                    Text(kind.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .contentShape(Rectangle())
            .opacity(kind.isAvailable ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!kind.isAvailable)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var sourceStatus: some View {
        switch controller.sourceState {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Scanning your music…").font(.footnote).foregroundStyle(.secondary)
            }
        case .failed(let message):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        case .ready:
            VStack(alignment: .leading, spacing: 4) {
                Text(summaryLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let note = controller.catalog.scanNote, !controller.catalog.tracks.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle").foregroundStyle(.orange)
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var summaryLine: String {
        let catalog = controller.catalog
        guard !catalog.tracks.isEmpty else { return controller.emptyCatalogMessage }
        return "\(catalog.tracks.count) songs · \(catalog.albums.count) albums · \(catalog.playlists.count) playlists"
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Choose the folder that contains your music."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sourceSettings.setLocalFolder(url)
        sourceSettings.select(.localFolder)
    }
}
