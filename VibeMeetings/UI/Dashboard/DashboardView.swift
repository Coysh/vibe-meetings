import EventKit
import SwiftUI
import VMCalendar
import VMCore
import VMStorage
import VMSummarization

/// Home: a greeting, what's coming up on the calendar, the last few meetings and
/// a quiet row of this week's numbers.
struct DashboardView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var calendarStatus: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    @State private var stats = Stats()
    @State private var confirmWriteSummaries = false
    @State private var summaryRun: (done: Int, total: Int)?
    @State private var summaryTask: Task<Void, Never>?
    /// From `RootView`, which refreshes the calendar once for every page.
    let upcoming: [CalendarEvent]
    let onSelectMeeting: (UUID) -> Void

    /// Derived from the library once per change, not on every render. (It used to
    /// walk the whole tree and `stat()` a file per meeting inside `body`, several times.)
    private struct Stats {
        var recent: [MeetingItem] = []
        var meetingsThisWeek = 0
        var hoursThisWeek = 0.0
        var oneOnOnesThisWeek = 0
        var withoutSummary = 0
        var summaryIDs: Set<UUID> = []
        /// Finished meetings with a transcript but no summary, oldest first.
        var missingSummaryIDs: [UUID] = []
        /// Meetings still in the Inbox, newest first, with what the summary engine suggested.
        var inbox: [InboxEntry] = []
        var inboxCount = 0
        /// The last seven days, oldest first.
        var days: [DayStat] = []
    }

    struct InboxEntry: Identifiable {
        let item: MeetingItem
        let analysis: StoredAnalysis?
        var id: UUID { item.id }
    }

    struct DayStat: Identifiable {
        let day: Date
        var count = 0
        var hours = 0.0
        var id: Date { day }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.xxl) {
                headerSection
                if !stats.inbox.isEmpty { needsFilingSection }
                comingUpSection
                recentMeetingsSection
                if !stats.missingSummaryIDs.isEmpty { missingSummariesSection }
                weekSection
                quickStatsSection
            }
            .padding(.top, Tokens.Space.xl)
            .padding(.bottom, Tokens.Space.xxl)
            .readableWidth()
            .padding(.horizontal, Tokens.Space.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.surface)
        .floatingActionBar()
        .task {
            // Keep the access state current (the "Allow calendar access" prompt goes stale otherwise).
            while !Task.isCancelled {
                calendarStatus = env.calendarService.authorizationStatus()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .task(id: env.folderTree.map { ObjectIdentifier($0) }) { await recomputeStats() }
    }

    // MARK: - Header

    private var headerSection: some View {
        PageHeader(
            title: greeting,
            subtitle: Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day())
        ) {
            HStack(spacing: Tokens.Space.m) {
                RecordingQuickSettingsButton()
                Button {
                    env.appRouter.requestNewMeeting()
                } label: {
                    Label("Start Recording", systemImage: "mic.fill")
                }
                .buttonStyle(.capsule(.primary))
                .help("Start a new meeting (⌘N)")
            }
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        switch hour {
        case 0..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    // MARK: - Coming up

    /// Events that haven't finished, soonest first.
    private var comingUp: [CalendarEvent] {
        upcoming
            .filter { $0.endDate > .now }
            .sorted { $0.startDate < $1.startDate }
    }

    private var calendarAccessGranted: Bool {
        calendarStatus == .fullAccess || calendarStatus == .authorized
    }

    private var comingUpSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            SectionHeader(title: "Coming up")

            if !calendarAccessGranted {
                placeholder(
                    symbol: "calendar.badge.exclamationmark",
                    text: "Calendar access is off, so meetings can't be shown here."
                ) {
                    if calendarStatus == .notDetermined {
                        Button("Allow calendar access") {
                            Task { calendarStatus = await env.calendarService.requestAccess() }
                        }
                        .buttonStyle(.capsule(.secondary))
                    } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                        Button("Open Calendar settings…") { NSWorkspace.shared.open(url) }
                            .buttonStyle(.capsule(.secondary))
                    }
                }
            } else if comingUp.isEmpty {
                placeholder(symbol: "calendar.badge.checkmark", text: "Nothing coming up on your calendar") { EmptyView() }
            } else {
                ForEach(comingUp.prefix(3)) { event in
                    UpcomingEventCard(event: event)
                }
            }
        }
    }

    private func placeholder<Actions: View>(symbol: String, text: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: Tokens.Space.s) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(.secondary)
            actions()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Tokens.Space.l)
        .card()
    }

    // MARK: - Recent meetings

    private var recentMeetingsSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            SectionHeader(title: "Recent")

            if stats.recent.isEmpty {
                placeholder(symbol: "waveform.badge.mic", text: "No meetings yet") {
                    Button("Start a meeting") { env.appRouter.requestNewMeeting() }
                        .buttonStyle(.capsule(.secondary))
                }
            } else {
                VStack(spacing: 2) {
                    ForEach(stats.recent) { item in
                        Button {
                            onSelectMeeting(item.id)
                        } label: {
                            MeetingRow(
                                item: item,
                                showsDate: true,
                                flag: stats.summaryIDs.contains(item.id) ? nil : "No summary",
                                showsFolder: true
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Needs filing

    private var confidentEntries: [InboxEntry] {
        stats.inbox.filter {
            guard let a = $0.analysis?.analysis, a.folder != nil else { return false }
            return a.confidence >= FilingPolicy.confidentThreshold
        }
    }

    private var needsFilingSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            HStack {
                SectionHeader(title: stats.inboxCount == 1 ? "Needs filing" : "Needs filing (\(stats.inboxCount))")
                if confidentEntries.count > 1 {
                    Button("File \(confidentEntries.count) confident matches") {
                        let ids = confidentEntries.map(\.id)
                        Task {
                            for id in ids { await env.analysisService.fileSuggested(meetingID: id) }
                            await recomputeStats()
                        }
                    }
                    .buttonStyle(.capsule(.secondary))
                }
            }
            VStack(spacing: 2) {
                ForEach(stats.inbox) { entry in
                    HStack(alignment: .center, spacing: Tokens.Space.m) {
                        Button { onSelectMeeting(entry.id) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.item.meeting.title).font(Tokens.rowTitle).lineLimit(1)
                                Text(suggestionLine(entry))
                                    .font(Tokens.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if let folder = entry.analysis?.analysis.folder {
                            Button("File in \((folder as NSString).lastPathComponent)") {
                                Task {
                                    await env.analysisService.fileSuggested(meetingID: entry.id)
                                    await recomputeStats()
                                }
                            }
                            .buttonStyle(.capsule(.secondary))
                            .help("File in \(folder)")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .hoverHighlight()
                }
            }
        }
    }

    private func suggestionLine(_ entry: InboxEntry) -> String {
        guard let stored = entry.analysis else { return "Not looked at yet — it's suggested once the summary is written" }
        let a = stored.analysis
        if let folder = a.folder { return "\(folder) — \(a.reason)" }
        if let new = a.newFolder { return "Maybe a new folder, \(new) — \(a.reason)" }
        return a.reason.isEmpty ? "No folder fits yet" : a.reason
    }

    // MARK: - Missing summaries

    private var engineDescription: String {
        let model = env.summarizationModelId
        switch env.activeSummarizationKind {
        case OpenAIEngine.kind: return "OpenAI (\(model))"
        case ClaudeCodeEngine.kind: return "Claude (\(model))"
        default: return "Ollama (\(model))"
        }
    }

    private var missingSummariesSection: some View {
        let count = stats.missingSummaryIDs.count
        return HStack(spacing: Tokens.Space.m) {
            Image(systemName: "text.document")
                .font(.title3)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if let run = summaryRun {
                    Text("Writing summary \(min(run.done + 1, run.total)) of \(run.total)").font(Tokens.rowTitle)
                    ProgressView(value: Double(run.done), total: Double(max(run.total, 1)))
                } else {
                    Text("\(count) meeting\(count == 1 ? " has" : "s have") no summary").font(Tokens.rowTitle)
                    Text("They can all be written up now, one after another.")
                        .font(Tokens.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Tokens.Space.m)
            if summaryRun != nil {
                Button("Stop") { summaryTask?.cancel() }.buttonStyle(.capsule(.secondary))
            } else {
                Button("Write them…") { confirmWriteSummaries = true }.buttonStyle(.capsule(.secondary))
            }
        }
        .card()
        .confirmationDialog(
            "Write \(count) summar\(count == 1 ? "y" : "ies")?",
            isPresented: $confirmWriteSummaries,
            titleVisibility: .visible
        ) {
            Button("Write \(count) summar\(count == 1 ? "y" : "ies")") { writeMissingSummaries() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each meeting's transcript is sent to \(engineDescription), one at a time. This can take a while and, with OpenAI or Claude, costs a little each.")
        }
    }

    private func writeMissingSummaries() {
        let ids = stats.missingSummaryIDs
        summaryRun = (0, ids.count)
        summaryTask = Task {
            for (index, id) in ids.enumerated() {
                if Task.isCancelled { break }
                summaryRun = (index, ids.count)
                await env.writeUps(for: id, includeDefaults: false)
            }
            summaryRun = nil
            summaryTask = nil
            await recomputeStats()
        }
    }

    // MARK: - The week

    private var weekSection: some View {
        let maxHours = max(stats.days.map(\.hours).max() ?? 0, 0.5)
        return VStack(alignment: .leading, spacing: Tokens.Space.s) {
            SectionHeader(title: "Last 7 days")
            HStack(alignment: .bottom, spacing: Tokens.Space.m) {
                ForEach(stats.days) { day in
                    let isToday = Calendar.current.isDateInToday(day.day)
                    VStack(spacing: 4) {
                        Text(day.count > 0 ? "\(day.count)" : " ")
                            .font(Tokens.caption)
                            .foregroundStyle(.secondary)
                            .frame(height: 14)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(day.count > 0 ? Color.accentColor.opacity(isToday ? 1 : 0.7) : Tokens.stroke)
                            .frame(height: max(4, CGFloat(day.hours / maxHours) * 56))
                        Text(day.day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption2)
                            .foregroundStyle(isToday ? Color.accentColor : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.day.formatted(.dateTime.weekday(.wide))): \(day.count) meeting\(day.count == 1 ? "" : "s"), \(String(format: "%.1f", day.hours)) hours")
                    .help("\(day.count) meeting\(day.count == 1 ? "" : "s"), \(String(format: "%.1f", day.hours)) h")
                }
            }
            .frame(height: 96, alignment: .bottom)
            .card()
        }
    }

    // MARK: - Quick stats

    private var quickStatsSection: some View {
        HStack(spacing: 0) {
            statCell(value: "\(stats.meetingsThisWeek)", label: "meetings this week")
            statDivider
            statCell(value: String(format: "%.1f", stats.hoursThisWeek), label: "hours this week")
            statDivider
            statCell(value: "\(stats.oneOnOnesThisWeek)", label: "1:1s this week")
            statDivider
            statCell(
                value: "\(stats.withoutSummary)",
                label: "without a summary",
                tint: stats.withoutSummary > 0 ? .orange : nil
            )
        }
        .padding(.vertical, Tokens.Space.m)
        .overlay(alignment: .top) { Rectangle().fill(Tokens.stroke).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Tokens.stroke).frame(height: 1) }
    }

    private var statDivider: some View {
        Rectangle().fill(Tokens.stroke).frame(width: 1, height: 28)
    }

    private func statCell(value: String, label: String, tint: Color? = nil) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(.title2, design: .serif).weight(.semibold))
                .foregroundStyle(tint ?? .primary)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Derived data

    private func recomputeStats() async {
        guard let root = env.folderTree else { stats = Stats(); return }
        let nodes = root.allMeetingNodes
        let rootName = root.name
        let rootURL = env.rootURL
        // Disk checks off the main actor.
        let result: Stats = await Task.detached(priority: .userInitiated) {
            let startOfWeek = Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
            var s = Stats()
            let sorted = nodes.compactMap { node in node.meeting.map { ($0, node.url) } }
                .sorted { $0.0.startedAt > $1.0.startedAt }
            let fm = FileManager.default
            for (meeting, url) in sorted {
                if fm.fileExists(atPath: url.appendingPathComponent(MeetingFolder.summaryFilename).path) {
                    s.summaryIDs.insert(meeting.id)
                }
            }
            s.recent = sorted.prefix(5).map { meeting, url in
                let folderName = url.deletingLastPathComponent().lastPathComponent
                return MeetingItem(meeting: meeting, folderURL: url, folderName: folderName.isEmpty ? rootName : folderName)
            }
            let week = sorted.map(\.0).filter { $0.startedAt >= startOfWeek }
            s.meetingsThisWeek = week.count
            s.hoursThisWeek = week.compactMap(\.duration).reduce(0, +) / 3600
            s.oneOnOnesThisWeek = week.filter { $0.resolvedType == .oneOnOne }.count
            s.withoutSummary = sorted.count - s.summaryIDs.count

            // Finished meetings with something to write up but no summary.
            for (meeting, url) in sorted.reversed() where meeting.endedAt != nil && !s.summaryIDs.contains(meeting.id) {
                let segments = url.appendingPathComponent(MeetingFolder.segmentsFilename).path
                let size = (try? fm.attributesOfItem(atPath: segments)[.size] as? Int) ?? 0
                if size > 40 { s.missingSummaryIDs.append(meeting.id) }
            }

            // The Inbox, with what the engine has said about each.
            let inboxMeetings = sorted.filter { $0.1.deletingLastPathComponent().standardizedFileURL == rootURL.standardizedFileURL }
            s.inboxCount = inboxMeetings.count
            s.inbox = inboxMeetings.prefix(4).map { meeting, url in
                var stored = StoredAnalysis.load(from: url)
                if let acted = meeting.filing, let a = stored, acted.at >= a.date { stored = nil }
                return InboxEntry(item: MeetingItem(meeting: meeting, folderURL: url, folderName: "Inbox"), analysis: stored)
            }

            // Seven days, ending today.
            let cal = Calendar.current
            let today = cal.startOfDay(for: .now)
            s.days = (0..<7).reversed().compactMap { back in
                guard let day = cal.date(byAdding: .day, value: -back, to: today) else { return nil }
                var d = DayStat(day: day)
                for m in sorted.map(\.0) where cal.isDate(m.startedAt, inSameDayAs: day) {
                    d.count += 1
                    d.hours += (m.duration ?? 0) / 3600
                }
                return d
            }
            return s
        }.value
        stats = result
    }
}
