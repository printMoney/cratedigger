import CratediggerKit
import SwiftUI

/// Remote artwork with a quiet placeholder; square for music, 16:9 for video.
struct Thumbnail: View {
    let url: URL?
    var square = true
    var height: CGFloat = 44

    var body: some View {
        let width = square ? height : height * 16 / 9
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: square ? "music.note" : "film")
                        .font(.system(size: height * 0.35))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(.rect(cornerRadius: max(4, height / 9)))
        .accessibilityHidden(true)
    }
}

/// Job state as a small coloured capsule.
struct StatusChip: View {
    let state: DownloadJob.State

    var body: some View {
        Text(title)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: .capsule)
    }

    private var title: String {
        switch state {
        case .queued: "Queued"
        case .downloading: "Downloading"
        case .processing: "Processing"
        case .paused: "Paused"
        case .done: "Done"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        }
    }

    private var color: Color {
        switch state {
        case .queued, .paused, .cancelled: .secondary
        case .downloading, .processing: .accentColor
        case .done: .green
        case .failed: .orange
        }
    }
}

/// "No re-encode ✓" in green or "Converts · Opus → AAC" in orange (SPEC §14).
struct QualityBadge: View {
    let verdict: QualityVerdict

    var body: some View {
        if let text = verdict.badge {
            Label(text, systemImage: verdict.isReencode ? "arrow.triangle.2.circlepath" : "checkmark.seal.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(verdict.isReencode ? .orange : .green)
                .help(verdict.isReencode
                      ? "The sound is converted into another format; a little quality is lost."
                      : "The original stream is kept: no quality is lost.")
        }
    }
}

/// "YouTube channel · 243 videos".
struct KindChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.quaternary, in: .capsule)
    }
}
