import SwiftUI
import VMCore

/// Destination picker shared by the post-recording and Organise sheets.
///
/// Three explicit behaviours instead of one ambiguous "(keep in current
/// location)": file automatically, keep where it is, or pick a folder — plus a
/// field to create a new (optionally nested) folder.
struct FolderChoicePicker: View {
    @Binding var choice: FolderChoice
    @Binding var newFolderPath: String
    let folders: [FolderNode]
    let rootURL: URL
    /// Folders the meeting probably belongs in, best first, each with its reason.
    let candidates: [FolderCandidate]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Folder", selection: $choice) {
                Text("Automatic — best match, or tidied up after the summary").tag(FolderChoice.automatic)
                Text("Keep where it is").tag(FolderChoice.keep)
                Divider()
                ForEach(folders, id: \.url) { folder in
                    Text(folder.displayPath(relativeTo: rootURL)).tag(FolderChoice.folder(folder.url))
                }
            }
            .labelsHidden()
            .disabled(hasNewFolder)

            if hasNewFolder {
                Text("A new folder will be created and the meeting moved into it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if choice == .automatic {
                Text("Uses the best match if it's clear. Otherwise the meeting stays in the Inbox until its summary is written, then it's filed (or a folder is suggested).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !candidates.isEmpty, !hasNewFolder {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(candidates.prefix(3)) { candidate in
                        candidateRow(candidate)
                    }
                }
                .padding(.vertical, 2)
            }

            TextField("Or create a new folder, e.g. Clients/Acme", text: $newFolderPath)
                .textFieldStyle(.roundedBorder)
            Text("Use / to create nested folders.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func candidateRow(_ candidate: FolderCandidate) -> some View {
        let selected = choice == .folder(candidate.url)
        return Button {
            choice = .folder(candidate.url)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: selected ? "checkmark.circle.fill" : (candidate.strength == .strong ? "sparkles" : "circle.dotted"))
                    .foregroundStyle(selected || candidate.strength == .strong ? Color.accentColor : .secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 0) {
                    Text(candidate.path).font(.callout)
                    Text(candidate.reason + (candidate.strength == .weak ? " — a guess" : ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("File in \(candidate.path). \(candidate.reason)")
    }

    private var hasNewFolder: Bool {
        !newFolderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
