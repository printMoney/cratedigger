import CratediggerKit
import SwiftUI

/// Settings window (⌘,).
struct SettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.settingsPane) {
            Tab("General", systemImage: "gearshape", value: SettingsPane.general) { GeneralSettingsView() }
            Tab("Music", systemImage: "music.note", value: SettingsPane.music) { MusicSettingsView() }
            Tab("Video", systemImage: "film", value: SettingsPane.video) { VideoSettingsView() }
            Tab("Network", systemImage: "network", value: SettingsPane.network) { NetworkSettingsView() }
            Tab("Tools", systemImage: "wrench.and.screwdriver", value: SettingsPane.tools) { ToolsSettingsView() }
            Tab("Advanced", systemImage: "gearshape.2", value: SettingsPane.advanced) { AdvancedSettingsView() }
        }
    }
}
