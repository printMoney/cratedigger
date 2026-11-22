import CratediggerKit
import SwiftUI

/// Main window: sidebar with Downloads (badge), Library and Subscriptions (SPEC §14).
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(ToolsModel.self) private var tools
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var app = app
        @Bindable var tools = tools
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $app.selection) { item in
                Label(item.title, systemImage: item.symbol)
                    .badge(item == .downloads ? app.activeCount : 0)
                    .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            switch app.selection ?? .downloads {
            case .downloads: DownloadsView()
            case .library: LibraryView()
            case .subscriptions: SubscriptionsView()
            }
        }
        .navigationTitle(app.selection?.title ?? AppInfo.name)
        .frame(minWidth: 900, minHeight: 600)
        .toolbar {
            if !tools.needsOnboarding, !tools.statuses.isEmpty, !tools.allRunning {
                Button("Fix Tools…", systemImage: "exclamationmark.triangle") { openSettings() }
                    .help("A helper tool doesn't work. Open Settings ▸ Tools.")
            }
        }
        .sheet(isPresented: $tools.needsOnboarding) {
            OnboardingView()
        }
        .alert(item: $app.alert) { alert in
            switch alert {
            case let .downloadedBefore(date, request, probe):
                Alert(title: Text("Downloaded on \(date.formatted(date: .long, time: .omitted))"),
                      message: Text("Download it again?"),
                      primaryButton: .default(Text("Download Again")) { app.enqueue(request, probe: probe, skipChecks: true) },
                      secondaryButton: .cancel())
            case let .lowDiskSpace(needed, available, request, probe):
                Alert(title: Text("Not enough free space"),
                      message: Text("This needs about \(Format.bytes(needed)); \(Format.bytes(available)) are free."),
                      primaryButton: .destructive(Text("Download Anyway")) { app.enqueue(request, probe: probe, skipChecks: true) },
                      secondaryButton: .cancel())
            case let .message(title, message):
                Alert(title: Text(title), message: Text(message))
            }
        }
        .onAppear {
            tools.launch()
            app.launch()
        }
        .onChange(of: tools.location) { app.toolsChanged() }
        .task {
            if DemoOptions.openSettings { openSettings() }
        }
    }
}
