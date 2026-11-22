import CratediggerKit
import SwiftUI

/// Main window. M2: shows tool readiness and runs the first-run install;
/// the downloads UI (smart field, queue, library) replaces the placeholder in M4.
struct MainView: View {
    @Environment(ToolsModel.self) private var tools
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var tools = tools
        VStack(spacing: 14) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(AppInfo.name)
                .font(.largeTitle.bold())
            if tools.allRunning {
                Text(tools.statuses.map { "\($0.kind.displayName) \($0.version ?? "")" }.joined(separator: "  ·  "))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else if !tools.needsOnboarding && !tools.statuses.isEmpty {
                Button("Fix Tools…") { openSettings() }
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .sheet(isPresented: $tools.needsOnboarding) {
            OnboardingView()
        }
        .onAppear { tools.launch() }
        .task {
            if DemoOptions.openSettings { openSettings() }
        }
    }
}
