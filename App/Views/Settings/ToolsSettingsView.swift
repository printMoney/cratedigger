import AppKit
import CratediggerKit
import SwiftUI

/// Settings ▸ Tools: versions, update channel, check for updates, reinstall, reveal (SPEC §12).
struct ToolsSettingsView: View {
    @Environment(ToolsModel.self) private var tools

    var body: some View {
        @Bindable var tools = tools
        Form {
            Section {
                ForEach(ToolKind.allCases) { kind in
                    let status = tools.statuses.first { $0.kind == kind }
                    LabeledContent {
                        HStack(spacing: 8) {
                            Text(status?.version ?? (status == nil ? "…" : "Not working"))
                                .monospacedDigit()
                                .foregroundStyle(status?.runs == false ? .caution : .primary)
                            statusIcon(status)
                        }
                    } label: {
                        Text(kind.displayName)
                        Text(kind.purpose)
                    }
                }
            } header: {
                Text("Installed Tools")
            } footer: {
                Text(((tools.location == .managed ? tools.toolsFolder.path : ToolPaths.homebrewFolder) as NSString).abbreviatingWithTildeInPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Section {
                Picker("Use", selection: $tools.location) {
                    Text("Cratedigger's own tools").tag(ToolLocation.managed)
                    Text("Homebrew tools").tag(ToolLocation.homebrew)
                }
                .disabled(tools.isInstalling)
                if tools.location == .homebrew {
                    Text("Cratedigger doesn't update these. If YouTube stops working, run “brew upgrade yt-dlp” in Terminal or use Cratedigger's own tools.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if tools.location == .managed {
                    Picker("yt-dlp releases", selection: Binding(get: { tools.channel }, set: { channel in
                        Task { await tools.setChannel(channel) }
                    })) {
                        ForEach(UpdateChannel.allCases, id: \.self) { channel in
                            Text(channel.displayName).tag(channel)
                        }
                    }
                    .help("Nightly gets YouTube fixes sooner but is less tested")
                    Toggle("Update automatically", isOn: $tools.autoUpdate)
                        .help("Checks once a day at launch. YouTube often breaks older yt-dlp versions.")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let error = tools.installError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.caution)
                            .textSelection(.enabled)
                    }
                    if let message = tools.updateMessage {
                        Text(message).foregroundStyle(.secondary)
                    } else if let last = tools.lastUpdateCheck {
                        Text("Last checked \(last.formatted(.relative(presentation: .named))).").foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                HStack {
                    if tools.location == .managed {
                        if tools.pendingUpdates.isEmpty {
                            Button("Check for Updates") { Task { await tools.checkForUpdates(force: true) } }
                                .disabled(tools.isChecking || tools.isInstalling)
                        } else {
                            Button("Install Updates") { Task { await tools.installPendingUpdates() } }
                                .disabled(tools.isInstalling)
                        }
                        if tools.toolsMissing {
                            Button("Install") { Task { await tools.installMissing() } }
                                .buttonStyle(.borderedProminent)
                                .disabled(tools.isInstalling)
                                .help("Downloads and verifies the missing tools")
                        } else {
                            Button("Reinstall") { Task { await tools.reinstallAll() } }
                                .disabled(tools.isInstalling)
                                .help("Downloads and verifies all four tools again")
                        }
                    }
                    Spacer()
                    if tools.isInstalling || tools.isChecking { ProgressView().controlSize(.small) }
                    Button("Show in Finder") {
                        let folder = tools.location == .managed ? tools.toolsFolder : URL(filePath: ToolPaths.homebrewFolder)
                        NSWorkspace.shared.activateFileViewerSelecting([folder])
                    }
                }
            }
        }
        .formStyle(.grouped)
        // Tall enough that the buttons never hide below the fold.
        .frame(width: 620, height: 590)
        .task { await tools.refresh() }
    }

    @ViewBuilder private func statusIcon(_ status: ToolStatus?) -> some View {
        if let status {
            Image(systemName: status.runs ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(status.runs ? .good : .caution)
                .help(status.runs ? "Runs correctly" : "Problem: \(status.detail)")
                .accessibilityLabel(status.runs ? "Runs correctly" : "Problem: \(status.detail)")
        } else {
            ProgressView().controlSize(.small)
        }
    }
}
