import AppKit
import CratediggerKit
import ServiceManagement
import SwiftUI

/// Settings ▸ General: login, menu bar, hotkey, notifications (SPEC §14).
struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var settings
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginProblem: String?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(get: { loginStatus == .enabled }, set: setLogin))
                if loginStatus == .requiresApproval {
                    HStack {
                        Label("Allow it in System Settings ▸ General ▸ Login Items.", systemImage: "info.circle").foregroundStyle(.secondary)
                        Spacer()
                        Button("Open…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let loginProblem { Label(loginProblem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.caution) }
            }
            Section("Menu bar") {
                Toggle("Show the icon in the menu bar", isOn: $settings.showMenuBarIcon)
                Toggle("Keep running when the window closes", isOn: $settings.keepRunning)
                if settings.keepRunning, !settings.showMenuBarIcon {
                    Text("Without the icon, open \(AppInfo.name) again from Finder or Spotlight to see its window.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent("Download the link in the clipboard") { HotKeyField(hotKey: $settings.hotKey) }
                if let hotKey = settings.hotKey, HotKeyCenter.isUsedByMacOS(hotKey) {
                    Label("macOS uses \(hotKey.display) itself, so it won't reach \(AppInfo.name). Choose another one.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.caution)
                }
            } header: {
                Text("Hotkey")
            } footer: {
                Text("Works in every app. The first time, macOS may ask whether \(AppInfo.name) may read the clipboard.").foregroundStyle(.secondary)
            }
            Section {
                Toggle("When a download finishes", isOn: $settings.notifyFinished)
                Toggle("When a download fails", isOn: $settings.notifyFailed)
            } header: {
                Text("Notifications")
            } footer: {
                Text("macOS asks for permission after your first finished download.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 620, height: 510)
        .onAppear { loginStatus = SMAppService.mainApp.status }
    }

    private func setLogin(_ on: Bool) {
        loginProblem = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginProblem = "macOS didn't accept that: \(error.localizedDescription)"
        }
        loginStatus = SMAppService.mainApp.status
    }
}

/// Click, then press the new combination. Escape keeps the old one, ⌫ switches it off.
struct HotKeyField: View {
    @Binding var hotKey: HotKey?
    @State private var recording = false
    @State private var problem: String?
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                Button(recording ? "Press keys…" : hotKey?.display ?? "Off") { recording ? stop() : start() }
                    .monospacedDigit()
                    .accessibilityLabel("Hotkey")
                    .accessibilityValue(hotKey?.display ?? "Off")
                if hotKey != nil, !recording {
                    Button { hotKey = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tertiary)
                        .help("Switch the hotkey off")
                        .accessibilityLabel("Switch the hotkey off")
                }
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.caution) }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        problem = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) {
                stop()
            } else if event.keyCode == 51, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) {
                hotKey = nil
                stop()
            } else if let pressed = HotKey(event: event) {
                problem = pressed.problem
                if pressed.problem == nil {
                    hotKey = pressed
                    stop()
                }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}
