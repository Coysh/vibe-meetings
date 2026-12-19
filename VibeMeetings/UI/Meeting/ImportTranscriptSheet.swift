import SwiftUI

/// Paste a transcript from another tool; it replaces the meeting's transcript.
struct ImportTranscriptSheet: View {
    @Binding var text: String
    let onImport: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Import transcript")
                    .font(.headline)
                Spacer()
            }

            Text("Paste a transcript from another tool. It replaces this meeting's transcript, so you can write a summary from it. Plain text works; it's stored as a single block rather than split by speaker.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 8))
                .frame(minHeight: 300)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Import") {
                    onImport()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding()
        .frame(minWidth: 600, minHeight: 450)
    }
}
