import SwiftUI

/// Settings window (⌘,). General (launch at login, menu bar, hotkey, notifications)
/// arrives with those features in M5.
struct SettingsView: View {
    enum Pane: String, Hashable { case music, video, network, tools, advanced }

    @State private var pane = DemoOptions.settingsTab.flatMap(Pane.init(rawValue:)) ?? .music

    var body: some View {
        TabView(selection: $pane) {
            Tab("Music", systemImage: "music.note", value: Pane.music) { MusicSettingsView() }
            Tab("Video", systemImage: "film", value: Pane.video) { VideoSettingsView() }
            Tab("Network", systemImage: "network", value: Pane.network) { NetworkSettingsView() }
            Tab("Tools", systemImage: "wrench.and.screwdriver", value: Pane.tools) { ToolsSettingsView() }
            Tab("Advanced", systemImage: "gearshape.2", value: Pane.advanced) { AdvancedSettingsView() }
        }
    }
}
