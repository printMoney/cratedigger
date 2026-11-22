import SwiftUI

/// Settings window (⌘,). More tabs (General, Music, Video, Network, Advanced) arrive in M4.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Tools", systemImage: "wrench.and.screwdriver") {
                ToolsSettingsView()
            }
        }
    }
}
