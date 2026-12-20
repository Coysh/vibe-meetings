import SwiftUI
import VMCore
import VMSummarization

/// Where a meeting is filed, when, how long, what type, who it was with and its labels: each a chip,
/// plus what's worth knowing about its transcript and a Details popover.
struct MeetingChipsRow<Details: View>: View {
    @Environment(AppEnvironment.self) private var env
    let meeting: Meeting
    let meetingID: UUID
    /// The folder it's in, with its icon, or "Inbox".
    let folderName: String
    let refinement: RefinementRecord?
    let hasLiveBackup: Bool
    /// The recording can be transcribed again with a larger model.
    let canImprove: Bool
    let onMoved: () -> Void
    let onCompare: () -> Void
    let onImprove: () -> Void
    @ViewBuilder let details: () -> Details

    @State private var showDetails = false

    var body: some View {
        FlowLayout(spacing: Tokens.Space.s) {
            MoveToFolderMenu(meetingID: meetingID, onMoved: onMoved) {
                Chip(text: folderName, systemImage: "folder", showsChevron: true)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Move to another folder")

            Chip(text: meeting.startedAt.formatted(.dateTime.day().month(.wide).year().hour().minute()), systemImage: "calendar")
            if let duration = meeting.duration {
                Chip(text: duration.formattedDuration, systemImage: "clock")
            }
            Chip(text: meeting.resolvedType == .oneOnOne ? "1:1" : "Group", systemImage: "person.2", tint: meeting.resolvedType.badgeColor)
            if let filing = meeting.filing, filing.method == .ai {
                FiledByAIChip(meetingID: meetingID, filing: filing)
            }
            if let org = meeting.org, !org.isEmpty {
                Chip(text: org, systemImage: "building.2")
            }
            transcriptChip
            ForEach(meeting.labels ?? [], id: \.self) { label in
                Chip(text: "#\(label)")
            }

            Button {
                showDetails.toggle()
            } label: {
                Chip(text: "Details", systemImage: "info.circle")
            }
            .buttonStyle(.plain)
            .help("How this meeting was recorded")
            .accessibilityLabel("Recording details")
            .popover(isPresented: $showDetails, arrowEdge: .bottom) { details() }
        }
    }

    /// "Improved transcript" (click to compare with the live one), or "Live transcript" (click to improve it).
    @ViewBuilder
    private var transcriptChip: some View {
        if let refinement {
            let improvedChip = Chip(text: "Improved transcript", systemImage: "sparkles", tint: Color.accentColor)
            let detail = "Transcribed again from the recording with \(refinement.model) — \(refinement.words) words, against \(refinement.liveWords) in the live transcript"
            if hasLiveBackup {
                Button(action: onCompare) { improvedChip }
                    .buttonStyle(.plain)
                    .help(detail + ". Click to compare the two.")
            } else {
                improvedChip.help(detail)
            }
        } else if meeting.endedAt != nil, meeting.hasAudio, canImprove, !env.refinementService.isActive(meetingID) {
            Button(action: onImprove) {
                Chip(text: "Live transcript", systemImage: "sparkles")
            }
            .buttonStyle(.plain)
            .help("Made while recording, so it may have missed words. Click to transcribe the recording again with a larger model.")
        }
    }
}

/// The popover behind a meeting's Details chip: how it was transcribed and summarised, and where it lives.
struct MeetingDetailsPopover: View {
    let meeting: Meeting
    let folderURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            Text("Recording details").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow { Text("Transcribed with").foregroundStyle(.secondary); Text(meeting.transcriptionEngine.kind) }
                GridRow { Text("Model").foregroundStyle(.secondary); Text(meeting.modelId) }
                if let writer = summaryWriterLabel {
                    GridRow { Text("Summary by").foregroundStyle(.secondary); Text(writer) }
                }
                if let folderURL {
                    GridRow {
                        Text("Folder").foregroundStyle(.secondary)
                        Text(folderURL.path).lineLimit(2).truncationMode(.middle)
                    }
                }
            }
            .font(.callout)
            Button("Show in Finder") {
                if let folderURL { NSWorkspace.shared.activateFileViewerSelecting([folderURL]) }
            }
            .buttonStyle(.capsule(.secondary))
        }
        .padding()
        .frame(width: 340)
    }

    /// "OpenAI · gpt-5-mini". Meetings made before this was recorded carry the placeholder
    /// `ollama` / `1`, which says nothing about who wrote the summary, so it's not shown.
    private var summaryWriterLabel: String? {
        guard let ref = meeting.summarizationEngine, ref.version != "1" else { return nil }
        let name: String
        switch ref.kind {
        case OpenAIEngine.kind: name = "OpenAI"
        case OllamaEngine.kind: name = "Ollama"
        case ClaudeCodeEngine.kind: name = "Claude Code"
        default: name = ref.kind
        }
        return "\(name) · \(ref.version)"
    }
}

/// Everyone who was at the meeting, from the avatar stack's popover.
struct MeetingPeopleList: View {
    let people: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            Text("Who was there").font(.headline)
            ForEach(people, id: \.self) { name in
                Label(name, systemImage: "person").font(.callout)
            }
        }
        .padding()
        .frame(minWidth: 200, alignment: .leading)
    }
}
