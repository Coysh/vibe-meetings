import SwiftUI
import VMCore

struct TranscriptView: View {
    @Binding var segments: [TranscriptSegment]
    let participants: [Speaker]
    var meeting: Meeting?
    @Binding var isSearching: Bool
    var isEditable: Bool = false
    var onSave: (([TranscriptSegment]) -> Void)? = nil
    /// Rename a speaker for this meeting (e.g. "Others" → "Priya").
    var onRenameSpeaker: ((_ speakerID: String, _ newName: String) -> Void)? = nil
    /// A search hit to open at: scrolls to that line and fills the find bar. Used once.
    var jump: TranscriptJump? = nil
    @State private var copied = false
    @State private var pendingDeleteID: UUID?
    @State private var renameSpeakerID: String?
    @State private var renameText = ""
    @State private var isNearBottom = true
    @State private var matchOrder: [UUID] = []
    @State private var matchCursor = 0
    @State private var searchText = ""
    @State private var didJump = false
    /// The line `jump` resolved to, for the find bar to start at instead of the first match.
    @State private var jumpTarget: UUID?
    @State private var isEditing = false
    @State private var editingSegmentID: UUID? = nil
    @State private var editText = ""
    @State private var showTrimConfirm = false
    @State private var trimAfterSegmentID: UUID? = nil
    @State private var selectedSegmentIDs: Set<UUID> = []
    @State private var showDeleteSelectedConfirm = false
    @FocusState private var searchFocused: Bool
    @FocusState private var editFocused: Bool

    /// (A crash here when two participants shared an id is why this tolerates duplicates.)
    private var nameByID: [String: String] {
        Dictionary(participants.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
    }

    /// Segment IDs matching the current search (kept in sync by `recomputeMatches`,
    /// rather than recomputed once per visible row on every render).
    private var matchingIDs: Set<UUID> { Set(matchOrder) }
    private var matchCount: Int { matchOrder.count }

    private func recomputeMatches() {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard isSearching, !query.isEmpty else {
            matchOrder = []
            matchCursor = 0
            return
        }
        let names = nameByID
        matchOrder = segments.filter {
            $0.text.lowercased().contains(query)
                || (names[$0.speakerId] ?? $0.speakerId).lowercased().contains(query)
        }.map(\.id)
        matchCursor = min(matchCursor, max(0, matchOrder.count - 1))
    }

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar with copy button
            if !segments.isEmpty {
                HStack {
                    if isSearching {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                            TextField("Search transcript…", text: $searchText)
                                .textFieldStyle(.plain)
                                .font(.callout)
                                .focused($searchFocused)
                                .onSubmit { stepMatch(1) }
                                .onExitCommand { isSearching = false; searchText = "" }
                            if !searchText.isEmpty {
                                Text(matchCount == 0 ? "No matches" : "\(matchCursor + 1) of \(matchCount)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Button { stepMatch(-1) } label: { Image(systemName: "chevron.up") }
                                    .buttonStyle(.borderless)
                                    .disabled(matchCount < 2)
                                    .keyboardShortcut("g", modifiers: [.command, .shift])
                                    .help("Previous match (⇧⌘G)")
                                    .accessibilityLabel("Previous match")
                                Button { stepMatch(1) } label: { Image(systemName: "chevron.down") }
                                    .buttonStyle(.borderless)
                                    .disabled(matchCount < 2)
                                    .keyboardShortcut("g", modifiers: .command)
                                    .help("Next match (⌘G)")
                                    .accessibilityLabel("Next match")
                                Button {
                                    searchText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Clear search")
                            }
                            Button {
                                isSearching = false
                                searchText = ""
                            } label: {
                                Text("Done")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.bar)
                    }
                    Spacer()
                    if isEditable && isEditing {
                        // Bulk selection controls
                        HStack(spacing: 6) {
                            Button {
                                if selectedSegmentIDs.count == segments.count {
                                    selectedSegmentIDs.removeAll()
                                } else {
                                    selectedSegmentIDs = Set(segments.map(\.id))
                                }
                            } label: {
                                Text(selectedSegmentIDs.count == segments.count ? "Deselect All" : "Select All")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            if !selectedSegmentIDs.isEmpty {
                                Button(role: .destructive) {
                                    showDeleteSelectedConfirm = true
                                } label: {
                                    Label("Delete \(selectedSegmentIDs.count)", systemImage: "trash")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                    if isEditable {
                        Button {
                            if isEditing {
                                commitEdit()
                                isEditing = false
                                selectedSegmentIDs.removeAll()
                            } else {
                                isEditing = true
                            }
                        } label: {
                            Label(
                                isEditing ? "Done Editing" : "Edit",
                                systemImage: isEditing ? "checkmark.circle" : "pencil"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Button {
                        let text = formattedTranscript()
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    } label: {
                        Label(
                            copied ? "Copied" : "Copy Transcript",
                            systemImage: copied ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.vertical, 6)
                }
                .readableWidth()
                .padding(.horizontal, Tokens.Space.xl)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if segments.isEmpty {
                            Text(isEditable
                                 ? "There's no transcript for this meeting. Record into it with Resume, or paste one in with Import transcript."
                                 : "Listening… captions appear here as people speak.")
                                .foregroundStyle(.secondary)
                                .padding()
                        }
                        // Consecutive segments from one speaker render as a
                        // single paragraph block under one header, so the
                        // transcript reads like a conversation instead of a
                        // wall of timestamped fragments.
                        ForEach(groupedSegments) { group in
                            VStack(alignment: .leading, spacing: 3) {
                                groupHeader(group)
                                ForEach(group.segments) { seg in
                                    segmentRow(seg)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 12)
                    .readableWidth()
                    .padding(.horizontal, Tokens.Space.xl)
                    .textSelection(.enabled)
                }
                // Track whether the reader is at the bottom: new live captions follow
                // them there, but never yank them away from something they scrolled
                // up to read.
                .onScrollGeometryChange(for: Bool.self) { geo in
                    geo.contentOffset.y + geo.containerSize.height >= geo.contentSize.height - 80
                } action: { _, nearBottom in
                    isNearBottom = nearBottom
                }
                .onChange(of: segments.last?.id) { _, newID in
                    if let newID, !isSearching, isNearBottom { withAnimation { proxy.scrollTo(newID, anchor: .bottom) } }
                }
                .onChange(of: searchText) {
                    recomputeMatches()
                    if let target = jumpTarget {
                        jumpTarget = nil
                        matchCursor = matchOrder.firstIndex(of: target) ?? 0
                        proxy.scrollTo(target, anchor: .center)
                    } else {
                        matchCursor = 0
                        if let first = matchOrder.first { withAnimation { proxy.scrollTo(first, anchor: .center) } }
                    }
                }
                .task(id: segments.isEmpty) {
                    guard let jump, !didJump, let target = segmentID(for: jump) else { return }
                    didJump = true
                    if jump.find.isEmpty {
                        proxy.scrollTo(target, anchor: .center)
                    } else {
                        jumpTarget = target
                        isSearching = true
                        searchText = jump.find
                    }
                }
                .onChange(of: segments) { if isSearching { recomputeMatches() } }
                .onChange(of: matchCursor) {
                    if matchOrder.indices.contains(matchCursor) {
                        withAnimation { proxy.scrollTo(matchOrder[matchCursor], anchor: .center) }
                    }
                }
            }
        }
        .onChange(of: isSearching) {
            if isSearching {
                searchFocused = true
            } else {
                searchText = ""
            }
        }
        .alert("Trim Transcript", isPresented: $showTrimConfirm) {
            Button("Cancel", role: .cancel) {
                trimAfterSegmentID = nil
            }
            Button("Trim", role: .destructive) {
                if let trimID = trimAfterSegmentID {
                    trimAfterSegment(trimID)
                    trimAfterSegmentID = nil
                }
            }
        } message: {
            if let trimID = trimAfterSegmentID,
               let idx = segments.firstIndex(where: { $0.id == trimID }) {
                let count = segments.count - idx - 1
                Text("This will remove \(count) segment\(count == 1 ? "" : "s") after this point. This cannot be undone.")
            } else {
                Text("Remove all segments after this point?")
            }
        }
        .alert("Delete this segment?", isPresented: Binding(
            get: { pendingDeleteID != nil },
            set: { if !$0 { pendingDeleteID = nil } }
        )) {
            Button("Cancel", role: .cancel) { pendingDeleteID = nil }
            Button("Delete", role: .destructive) {
                if let id = pendingDeleteID { deleteSegment(id) }
                pendingDeleteID = nil
            }
        } message: {
            Text("It's removed from this meeting's transcript. This can't be undone.")
        }
        .alert("Rename speaker", isPresented: Binding(
            get: { renameSpeakerID != nil },
            set: { if !$0 { renameSpeakerID = nil } }
        )) {
            TextField("Name", text: $renameText)
            // One-click names from the calendar invite (people not already used).
            ForEach(renameSuggestions, id: \.self) { name in
                Button(name) {
                    if let id = renameSpeakerID { onRenameSpeaker?(id, name) }
                    renameSpeakerID = nil
                }
            }
            Button("Cancel", role: .cancel) { renameSpeakerID = nil }
            Button("Rename") {
                let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if let id = renameSpeakerID, !name.isEmpty { onRenameSpeaker?(id, name) }
                renameSpeakerID = nil
            }
        } message: {
            Text("Used throughout this meeting's transcript, copies and summaries.")
        }
        .alert("Delete Selected Segments", isPresented: $showDeleteSelectedConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete \(selectedSegmentIDs.count) Segments", role: .destructive) {
                deleteSelected()
            }
        } message: {
            Text("This will remove \(selectedSegmentIDs.count) segment\(selectedSegmentIDs.count == 1 ? "" : "s"). This cannot be undone.")
        }
    }

    // MARK: - Grouping & rows

    /// A maximal run of consecutive segments from one speaker.
    private struct SpeakerGroup: Identifiable {
        /// Distinct from any segment id so the group's ForEach identity never
        /// collides with a child row's `.id(seg.id)` in the ScrollViewReader
        /// namespace (which would make `scrollTo` undefined).
        let id: String
        let speakerId: String
        let channel: AudioChannel
        let start: TimeInterval
        let segments: [TranscriptSegment]
    }

    private var groupedSegments: [SpeakerGroup] {
        var result: [SpeakerGroup] = []
        var bucket: [TranscriptSegment] = []
        func flush() {
            guard let first = bucket.first else { return }
            result.append(SpeakerGroup(
                id: "grp-\(first.id.uuidString)",
                speakerId: first.speakerId,
                channel: first.channel,
                start: first.start,
                segments: bucket
            ))
            bucket.removeAll()
        }
        for seg in segments {
            if let last = bucket.last, last.speakerId != seg.speakerId { flush() }
            bucket.append(seg)
        }
        flush()
        return result
    }

    @ViewBuilder
    private func groupHeader(_ group: SpeakerGroup) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Self.speakerColor(speakerId: group.speakerId, channel: group.channel))
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            speakerName(group)
            Text(group.start.formattedTimestamp)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contextMenu {
            if onRenameSpeaker != nil {
                Button("Rename “\(nameByID[group.speakerId] ?? group.speakerId.capitalized)”…") {
                    renameText = nameByID[group.speakerId] ?? ""
                    renameSpeakerID = group.speakerId
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The speaker's name — with a dropdown to rename them, where renaming is allowed.
    @ViewBuilder
    private func speakerName(_ group: SpeakerGroup) -> some View {
        let name = nameByID[group.speakerId] ?? group.speakerId.capitalized
        if onRenameSpeaker != nil {
            Menu {
                Button("Rename “\(name)”…") {
                    renameText = nameByID[group.speakerId] ?? ""
                    renameSpeakerID = group.speakerId
                }
            } label: {
                HStack(spacing: 3) {
                    Text(name).font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Rename this speaker")
        } else {
            Text(name).font(.subheadline.weight(.semibold))
        }
    }

    /// Attendees from the calendar invite who aren't already a named speaker (max 3).
    private var renameSuggestions: [String] {
        let used = Set(participants.map { $0.displayName.lowercased() })
        return (meeting?.attendees ?? [])
            .filter { !$0.isEmpty && $0.lowercased() != "you" && !used.contains($0.lowercased()) }
            .prefix(3)
            .map { $0 }
    }

    /// The line a search hit points at: the segment holding the matched words, from the
    /// hit's line (which may span several segments) on; else the closest start time.
    private func segmentID(for jump: TranscriptJump) -> UUID? {
        guard !segments.isEmpty else { return nil }
        let startIndex = jump.segmentID.flatMap { id in segments.firstIndex { $0.id == id } }
            ?? jump.start.flatMap { start in
                segments.indices.min { abs(segments[$0].start - start) < abs(segments[$1].start - start) }
            }
        guard let startIndex else { return nil }
        let find = jump.find.lowercased()
        let line = segments[startIndex...].prefix(40)
        return (find.isEmpty ? nil : line.first { $0.text.lowercased().contains(find) }?.id) ?? segments[startIndex].id
    }

    private func stepMatch(_ delta: Int) {
        guard !matchOrder.isEmpty else { return }
        matchCursor = (matchCursor + delta + matchOrder.count) % matchOrder.count
    }

    @ViewBuilder
    private func segmentRow(_ seg: TranscriptSegment) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if isEditing {
                // Selection checkbox for bulk operations.
                Button {
                    if selectedSegmentIDs.contains(seg.id) {
                        selectedSegmentIDs.remove(seg.id)
                    } else {
                        selectedSegmentIDs.insert(seg.id)
                    }
                } label: {
                    Image(systemName: selectedSegmentIDs.contains(seg.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selectedSegmentIDs.contains(seg.id) ? Color.accentColor : .secondary)
                }
                .buttonStyle(.borderless)
                .help("Select this segment")
                .accessibilityLabel(selectedSegmentIDs.contains(seg.id) ? "Deselect segment" : "Select segment")
            }

            if isEditing && editingSegmentID == seg.id {
                inlineEditor(seg)
            } else {
                TranscriptSegmentRow(
                    segment: seg,
                    searchQuery: isSearching ? searchText : "",
                    isMatch: matchingIDs.contains(seg.id)
                )
                .onTapGesture {
                    if isEditing {
                        commitEdit()
                        editingSegmentID = seg.id
                        editText = seg.text
                        editFocused = true
                    }
                }
            }
        }
        .id(seg.id)
        .contextMenu { segmentContextMenu(seg) }
    }

    @ViewBuilder
    private func inlineEditor(_ seg: TranscriptSegment) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(seg.start.formattedTimestamp)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
            TextField("Segment text", text: $editText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($editFocused)
                .onSubmit { commitEdit() }
                .padding(6)
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 4))
            HStack(spacing: 8) {
                Button("Save") { commitEdit() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Cancel") {
                    editingSegmentID = nil
                    editText = ""
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func segmentContextMenu(_ seg: TranscriptSegment) -> some View {
        if isEditable {
            Button {
                if !isEditing { isEditing = true }
                commitEdit()
                editingSegmentID = seg.id
                editText = seg.text
                editFocused = true
            } label: {
                Label("Edit Segment", systemImage: "pencil")
            }
            Button(role: .destructive) {
                pendingDeleteID = seg.id          // confirm first; no hidden switch into edit mode
            } label: {
                Label("Delete Segment", systemImage: "trash")
            }
            Divider()
            Button {
                if !isEditing { isEditing = true }
                selectFromHereToEnd(seg.id)
            } label: {
                Label("Select From Here to End", systemImage: "arrow.down.to.line")
            }
            Button {
                if !isEditing { isEditing = true }
                selectFromStartToHere(seg.id)
            } label: {
                Label("Select From Start to Here", systemImage: "arrow.up.to.line")
            }
            Divider()
            Button(role: .destructive) {
                trimAfterSegmentID = seg.id
                showTrimConfirm = true
            } label: {
                Label("Trim After This Segment", systemImage: "scissors")
            }
        }
    }

    /// You are blue; each remote speaker gets their own colour ("others" stays
    /// purple; "others-N" cycle through a palette), so a group call reads at a glance.
    static func speakerColor(speakerId: String, channel: AudioChannel) -> Color {
        switch channel {
        case .mic: return .blue
        case .mixed: return .secondary
        case .system:
            let palette: [Color] = [.purple, .teal, .orange, .pink, .indigo, .brown, .mint]
            guard speakerId.hasPrefix("others-"), let n = Int(speakerId.dropFirst("others-".count)), n > 0 else {
                return .purple
            }
            return palette[(n - 1) % palette.count]
        }
    }

    // MARK: - Editing helpers

    private func commitEdit() {
        guard let editID = editingSegmentID else { return }
        let trimmed = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let idx = segments.firstIndex(where: { $0.id == editID }) {
            segments[idx].text = trimmed
            onSave?(segments)
        }
        editingSegmentID = nil
        editText = ""
    }

    private func deleteSegment(_ id: UUID) {
        segments.removeAll { $0.id == id }
        selectedSegmentIDs.remove(id)
        if editingSegmentID == id {
            editingSegmentID = nil
            editText = ""
        }
        onSave?(segments)
    }

    private func trimAfterSegment(_ id: UUID) {
        guard let idx = segments.firstIndex(where: { $0.id == id }) else { return }
        segments = Array(segments.prefix(through: idx))
        editingSegmentID = nil
        editText = ""
        selectedSegmentIDs.removeAll()
        onSave?(segments)
    }

    private func deleteSelected() {
        segments.removeAll { selectedSegmentIDs.contains($0.id) }
        editingSegmentID = nil
        editText = ""
        selectedSegmentIDs.removeAll()
        onSave?(segments)
    }

    private func selectFromHereToEnd(_ id: UUID) {
        guard let idx = segments.firstIndex(where: { $0.id == id }) else { return }
        let ids = segments[idx...].map(\.id)
        selectedSegmentIDs.formUnion(ids)
    }

    private func selectFromStartToHere(_ id: UUID) {
        guard let idx = segments.firstIndex(where: { $0.id == id }) else { return }
        let ids = segments[...idx].map(\.id)
        selectedSegmentIDs.formUnion(ids)
    }

    /// Formats the transcript as clean plain text suitable for pasting into an LLM.
    private func formattedTranscript() -> String {
        var lines: [String] = []

        // Header with meeting context
        if let meeting {
            lines.append("# \(meeting.title)")
            lines.append("Date: \(meeting.startedAt.formatted(date: .abbreviated, time: .shortened))")
            if let dur = meeting.duration {
                lines.append("Duration: \(dur.formattedDuration)")
            }
            if let attendees = meeting.attendees, !attendees.isEmpty {
                lines.append("Attendees: \(attendees.joined(separator: ", "))")
            }
            lines.append("")
            lines.append("---")
            lines.append("")
        }

        // Transcript body — group consecutive segments by the same speaker,
        // filtering out noise artifacts that add no value for an LLM.
        var currentSpeaker = ""
        for seg in segments where !seg.isPartial {
            let trimmed = seg.text.trimmingCharacters(in: .whitespaces)
            if TranscriptNoiseFilter.isNoise(trimmed, confidence: seg.confidence) { continue }

            let name = nameByID[seg.speakerId] ?? seg.speakerId.capitalized
            let timestamp = "[\(seg.start.formattedTimestamp)]"

            if name != currentSpeaker {
                if !currentSpeaker.isEmpty { lines.append("") }
                lines.append("**\(name)** \(timestamp)")
                currentSpeaker = name
            }
            lines.append(trimmed)
        }

        return lines.joined(separator: "\n")
    }

}

struct TranscriptSegmentRow: View {
    let segment: TranscriptSegment
    var searchQuery: String = ""
    var isMatch: Bool = false

    var body: some View {
        // The speaker + timestamp live in the group header; each row is just
        // the spoken text, at body size for readability. Still-partial live
        // segments are dimmed to read as "in progress".
        highlightedText(segment.text)
            .font(.body)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(segment.isPartial ? 0.55 : 1)
            .padding(.vertical, isMatch ? 2 : 0)
            .padding(.horizontal, isMatch ? 4 : 0)
            .background(isMatch ? Color.yellow.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
    }

    @ViewBuilder
    private func highlightedText(_ text: String) -> some View {
        let query = searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        if query.isEmpty || !isMatch {
            Text(text)
        } else {
            Text(buildHighlightedAttributedString(text: text, query: query))
        }
    }

    private func buildHighlightedAttributedString(text: String, query: String) -> AttributedString {
        var attributed = AttributedString(text)
        let lower = text.lowercased()
        var searchStart = lower.startIndex
        while let range = lower.range(of: query, range: searchStart..<lower.endIndex) {
            let attrStart = AttributedString.Index(range.lowerBound, within: attributed)
            let attrEnd = AttributedString.Index(range.upperBound, within: attributed)
            if let attrStart, let attrEnd {
                attributed[attrStart..<attrEnd].backgroundColor = .yellow.opacity(0.4)
                attributed[attrStart..<attrEnd].foregroundColor = .black
            }
            searchStart = range.upperBound
        }
        return attributed
    }
}
