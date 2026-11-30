import CratediggerKit
import SwiftUI

/// Settings window (⌘,). General (launch at login, menu bar, hotkey, notifications)
/// arrives with those features in M5.
struct SettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.settingsPane) {
            Tab("Music", systemImage: "music.note", value: SettingsPane.music) { MusicSettingsView() }
            Tab("Video", systemImage: "film", value: SettingsPane.video) { VideoSettingsView() }
            Tab("Network", systemImage: "network", value: SettingsPane.network) { NetworkSettingsView() }
            Tab("Tools", systemImage: "wrench.and.screwdriver", value: SettingsPane.tools) { ToolsSettingsView() }
            Tab("Advanced", systemImage: "gearshape.2", value: SettingsPane.advanced) { AdvancedSettingsView() }
        }
    }
}
