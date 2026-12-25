import SwiftUI

@main
struct NativeRadioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        RadioTypography.register()
    }

    // The app lives in the menu bar. Its settings window is created by AppDelegate.showSettings(),
    // so this scene only exists to satisfy SwiftUI's requirement for at least one scene.
    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Show Music Browser") { appDelegate.showMusicBrowser() }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { appDelegate.showSettings() }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
