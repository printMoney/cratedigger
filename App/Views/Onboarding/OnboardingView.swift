import CratediggerKit
import SwiftUI

/// First run: installs the four helper tools with one button and real progress (SPEC §12).
struct OnboardingView: View {
    @Environment(ToolsModel.self) private var tools
    @State private var asksHomebrew = false
    @State private var homebrewAdvice = ""

    private var finished: Bool {
        tools.rows.allSatisfy { if case .done = $0.phase { true } else { false } } || (tools.allRunning && !tools.isInstalling)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Welcome to Cratedigger")
                        .font(.title2.bold())
                    Text("Cratedigger needs four free helper tools to download and convert. They go into the app's own folder; nothing else on your Mac changes.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 0) {
                ForEach(tools.rows) { row in
                    ToolRow(row: row)
                    if row.kind != tools.rows.last?.kind { Divider().padding(.leading, 52) }
                }
            }
            .background(.background.secondary, in: .rect(cornerRadius: 10))

            HStack(alignment: .center, spacing: 12) {
                footerText
                Spacer(minLength: 12)
                if finished {
                    Button("Start Using Cratedigger") { tools.showsOnboarding = false }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(tools.isInstalling ? "Hide" : "Not Now") { tools.showsOnboarding = false }
                        .keyboardShortcut(.cancelAction)
                        .help(tools.isInstalling ? "The installation goes on" : "You can install them later from the Downloads window")
                    if tools.homebrewAvailable && !tools.isInstalling {
                        Button("Use Homebrew Tools…") {
                            Task {
                                homebrewAdvice = await tools.homebrewAdvice()
                                asksHomebrew = true
                            }
                        }
                        .help("Use yt-dlp, FFmpeg and Deno from /opt/homebrew/bin instead")
                    }
                    Button(tools.installError == nil ? "Install" : "Try Again") {
                        Task { await tools.installMissing() }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(tools.isInstalling)
                }
            }
        }
        .confirmationDialog("Use the Homebrew tools?", isPresented: $asksHomebrew) {
            Button("Use Homebrew Tools") {
                tools.location = .homebrew
                tools.showsOnboarding = false
            }
        } message: {
            Text(homebrewAdvice + " You can change this in Settings ▸ Tools.")
        }
        .padding(28)
        .frame(width: 580)
        .interactiveDismissDisabled(!finished)
    }

    @ViewBuilder private var footerText: some View {
        if let error = tools.installError {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.caution)
                .lineLimit(3)
                .font(.callout)
        } else if tools.isInstalling {
            Text("Installing… keep Cratedigger open.")
                .foregroundStyle(.secondary)
        } else if finished {
            Text("All set.")
                .foregroundStyle(.secondary)
        } else if let total = tools.totalDownloadSize {
            Text("About \(total.formatted(.byteCount(style: .file))) in all")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        } else {
            Text("Looking up the latest versions…")
                .foregroundStyle(.secondary)
        }
    }
}

private struct ToolRow: View {
    let row: ToolsModel.Row

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: row.kind.symbolName)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.kind.displayName).font(.headline)
                    if let version = row.version {
                        Text(version).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Text(row.kind.purpose)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            status
                .frame(width: 112, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var status: some View {
        switch row.phase {
        case .waiting:
            if let size = row.size {
                Text(size.formatted(.byteCount(style: .file))).foregroundStyle(.secondary).monospacedDigit()
            } else {
                Text("–").foregroundStyle(.tertiary)
            }
        case let .downloading(fraction):
            if let fraction {
                ProgressView(value: fraction).frame(width: 100)
                    .accessibilityLabel("Downloading \(Int(fraction * 100)) percent")
            } else {
                ProgressView().controlSize(.small)
            }
        case .verifying:
            Label("Checking", systemImage: "checkmark.shield").foregroundStyle(.secondary)
        case .installing:
            Label("Installing", systemImage: "shippingbox").foregroundStyle(.secondary)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.good)
                .font(.title3)
                .accessibilityLabel("Installed")
        case let .failed(message):
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.caution)
                .font(.title3)
                .help(message)
                .accessibilityLabel("Failed: \(message)")
        }
    }
}

extension ToolKind {
    var symbolName: String {
        switch self {
        case .ytDlp: "arrow.down.circle"
        case .ffmpeg: "waveform"
        case .ffprobe: "doc.text.magnifyingglass"
        case .deno: "puzzlepiece.extension"
        }
    }
}
