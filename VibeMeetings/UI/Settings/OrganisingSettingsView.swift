import SwiftUI
import VMCore

/// How much the app files meetings for you.
struct OrganisingSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var queuedMessage: String?

    private var inboxCount: Int {
        env.folderTree?.children.filter { $0.isMeeting }.count ?? 0
    }

    var body: some View {
        @Bindable var env = env
        Form {
            Section {
                Picker("Automatic filing", selection: $env.autoFilingMode) {
                    ForEach(AutoFilingMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
                Text(env.autoFilingMode.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("After a summary is written")
            } footer: {
                Text("The engine is the one chosen under Engines. It reads the meeting's summary, details and the names of your folders, and is sent a short description of what's filed in each. With OpenAI or Claude Code that goes over the internet, like the transcript does for summaries.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("What it will and won't do") {
                bullet("Only meetings still in the Inbox are ever moved, and only into a folder that already exists. New folders are suggested, never created.")
                bullet("A meeting you've filed, kept in place or dismissed a suggestion for is left alone.")
                bullet("A title is replaced only if it's a placeholder like “Teams call 14:05”, never one you typed or a calendar supplied. Labels are added only to a meeting with none.")
                bullet("Every automatic change shows a message with Undo, and the meeting says “Filed by AI”.")
            }

            Section("Inbox") {
                HStack {
                    Button("Organise Inbox meetings now") {
                        let n = env.analysisService.organiseInbox()
                        queuedMessage = n == 0 ? "Nothing in the Inbox to organise." : "Looking at \(n) meeting\(n == 1 ? "" : "s")…"
                    }
                    .disabled(inboxCount == 0)
                    Text("\(inboxCount) in the Inbox")
                        .foregroundStyle(.secondary)
                }
                if let queuedMessage {
                    Text(queuedMessage).font(.caption).foregroundStyle(.secondary)
                }
                if env.autoFilingMode == .off {
                    Text("Filing is off, so this only records suggestions you can accept on each meeting.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func bullet(_ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}
