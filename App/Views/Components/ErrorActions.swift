import CratediggerKit
import SwiftUI

/// The button SPEC §13 offers next to an error, for a job or (nil) the link in the field.
struct ErrorActionButton: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openSettings) private var openSettings
    let diagnosis: Diagnosis
    var job: DownloadJob?

    var body: some View {
        if let title = diagnosis.action.buttonTitle {
            Button(title) {
                if app.perform(diagnosis.action, diagnosis: diagnosis, job: job) { openSettings() }
            }
            .help(diagnosis.action.hint ?? title)
        }
    }
}

/// A text field whose value counts when you press Return or leave it, and only if it makes
/// sense: half-typed values never reach a download.
struct CommitField: View {
    let title: String
    @Binding var value: String
    var prompt: String
    var monospaced = false
    var problem: (String) -> String? = { _ in nil }
    var normalize: (String) -> String = { $0 }
    /// Every keystroke, for a live preview.
    var onDraft: (String) -> Void = { _ in }
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            LabeledContent(title) {
                TextField(title, text: $draft, prompt: Text(prompt))
                    .labelsHidden()
                    .font(monospaced ? .body.monospaced() : .body)
                    .multilineTextAlignment(.trailing)
                    .focused($focused)
                    .onSubmit(commit)
            }
            if let problem = problem(draft) {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.caution)
            }
        }
        .onAppear { draft = value }
        // Reset and other changes from outside count even while it is being edited.
        .onChange(of: value) { if draft != value { draft = value } }
        .onChange(of: draft) { if focused { onDraft(draft) } }
        .onChange(of: focused) { if !focused { commit() } }
        .onDisappear(perform: commit)
    }

    private func commit() {
        guard problem(draft) == nil else { return }
        let next = normalize(draft)
        if next != value { value = next }
        if draft != next { draft = next }
    }
}
