import AppKit
import CratediggerKit
import SwiftUI
import UniformTypeIdentifiers

/// Main window: sidebar with Downloads (badge), Library and Subscriptions (SPEC §14).
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(ToolsModel.self) private var tools
    @Environment(\.openSettings) private var openSettings
    @State private var pasteMonitor = PasteMonitor()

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
        .background(WindowFrameKeeper())
        .toolbar {
            if !tools.toolsMissing, !tools.statuses.isEmpty, !tools.allRunning {
                Button("Fix Tools…", systemImage: "exclamationmark.triangle") {
                    app.settingsPane = .tools
                    openSettings()
                }
                    .help("A helper tool doesn't work. Open Settings ▸ Tools.")
            }
        }
        .sheet(isPresented: $tools.showsOnboarding) {
            OnboardingView()
        }
        .alert(app.alert?.title ?? "", isPresented: Binding(get: { app.alert != nil }, set: { if !$0 { app.alertDismissed() } }),
               presenting: app.alert) { alert in
            ForEach(Array(alert.choices.enumerated()), id: \.offset) { index, choice in
                Button(choice.title, role: choice.isDestructive ? .destructive : nil) { app.chooseInAlert(index) }
            }
            Button(alert.dismissTitle, role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: nil) { take($0) }
        .onAppear {
            tools.launch()
            app.launch()
            pasteMonitor.start(app)
            tools.offerOnboarding()
            app.offerToResume()
        }
        .onDisappear { pasteMonitor.stop() }
        .task {
            if DemoOptions.openSettings { openSettings() }
        }
    }

    /// Links, text and link files dropped anywhere in the window.
    private func take(_ providers: [NSItemProvider]) -> Bool {
        let usable = providers.filter { $0.canLoadObject(ofClass: URL.self) || $0.canLoadObject(ofClass: String.self) }
        guard !usable.isEmpty else { return false }
        Task {
            var urls: [URL] = []
            var texts: [String] = []
            for provider in usable {
                if provider.canLoadObject(ofClass: URL.self) {
                    let url: URL? = await withCheckedContinuation { done in
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
                    }
                    if let url { urls.append(url) }
                } else {
                    let text: String? = await withCheckedContinuation { done in
                        _ = provider.loadObject(ofClass: String.self) { text, _ in done.resume(returning: text) }
                    }
                    if let text { texts.append(text) }
                }
            }
            app.take(urls: urls, texts: texts)
        }
        return true
    }
}

/// ⌘V anywhere in the main window goes into the smart field (SPEC §14). A text field that
/// is being edited keeps its own paste, except that several lines become one.
final class PasteMonitor {
    private var token: Any?

    func start(_ app: AppModel) {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak app] event in
            guard let app, event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                  event.charactersIgnoringModifiers == "v", let window = event.window,
                  window.identifier?.rawValue.contains("main") == true, window.attachedSheet == nil else { return event }
            let pasteboard = NSPasteboard.general
            if window.firstResponder is NSTextView {
                guard app.selection ?? .downloads == .downloads, pasteboard.string(forType: .string)?.contains(where: \.isNewline) == true else { return event }
            }
            let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            if files.isEmpty {
                app.take(urls: [], texts: pasteboard.string(forType: .string).map { [$0] } ?? [])
            } else {
                app.take(urls: files)
            }
            return nil
        }
    }

    func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }
}
