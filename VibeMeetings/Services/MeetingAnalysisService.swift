import Foundation
import Observation
import os
import VMCore

/// What the app may do by itself once a meeting has been analysed.
enum AutoFilingMode: String, CaseIterable, Identifiable {
    case off
    case suggest
    case confident

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .suggest: "Suggest only"
        case .confident: "File when confident"
        }
    }

    var detail: String {
        switch self {
        case .off:
            "Nothing is sent to the summary engine for filing. You file meetings yourself."
        case .suggest:
            "After each summary the engine proposes a folder, title and labels. Nothing moves until you accept it."
        case .confident:
            "Meetings in the Inbox that the engine is sure about are filed straight away, with an Undo. Anything less certain waits as a suggestion."
        }
    }
}

/// A short-lived "Filed … — Undo" message.
struct FilingNotice: Identifiable, Equatable {
    let id = UUID()
    let meetingID: UUID
    let meetingTitle: String
    let summary: String
}

/// What's waiting for the user's yes or no on a meeting.
struct FilingSuggestion: Equatable {
    let analysis: StoredAnalysis
    /// An existing folder the meeting isn't in, resolved in the current tree.
    let folderPath: String?
    let folderURL: URL?
    let newFolderPath: String?
    let title: String?
    let labels: [String]

    var reason: String { analysis.analysis.reason }
    var isRules: Bool { analysis.engine == "rules" }
}

/// Asks the summary engine where a finished meeting belongs, what it should be called and how
/// it should be labelled, and (in "File when confident" mode) acts on a confident answer.
///
/// One meeting at a time, so a local model isn't asked to do several jobs at once. The answer
/// is saved as `analysis.json` in the meeting's folder; if the engine can't be reached, the
/// folder scorer's best guess is saved instead (never acted on automatically).
@Observable
@MainActor
final class MeetingAnalysisService {
    private struct Job {
        let id: UUID
        /// Act on a confident answer (otherwise just record it).
        let apply: Bool
        /// The user asked, so a failure is worth telling them about.
        let userInitiated: Bool
    }

    private static let log = Logger(subsystem: "com.vibe.meetings", category: "Filing")

    @ObservationIgnored private unowned let env: AppEnvironment
    @ObservationIgnored private var queue: [Job] = []
    @ObservationIgnored private var worker: Task<Void, Never>?

    /// Meetings waiting for or being analysed.
    private(set) var workingIDs: Set<UUID> = []
    /// Bumped whenever an analysis or filing changed, so open pages re-read the meeting.
    private(set) var revision = 0
    /// The most recent automatic change, shown for a few seconds with an Undo.
    var notice: FilingNotice?

    init(env: AppEnvironment) {
        self.env = env
    }

    func isWorking(on id: UUID) -> Bool { workingIDs.contains(id) }

    // MARK: Requests

    /// After a summary is written: analyse unless filing help is off, and act if the mode says so.
    func requestAfterSummary(_ id: UUID) {
        let mode = env.autoFilingMode
        guard mode != .off else { return }
        enqueue(Job(id: id, apply: mode == .confident, userInitiated: false))
    }

    /// The meeting's ⋯ menu: propose, never act.
    func requestSuggestion(_ id: UUID) {
        enqueue(Job(id: id, apply: false, userInitiated: true))
    }

    /// Settings: every Inbox meeting that hasn't been filed by hand. Returns how many were queued.
    @discardableResult
    func organiseInbox() -> Int {
        guard let root = env.folderTree else { return 0 }
        let mode = env.autoFilingMode
        let ids = root.children.compactMap { $0.isMeeting ? $0.meeting : nil }
            .filter { FilingPolicy.mayAutoEdit($0) && $0.endedAt != nil }
            .map(\.id)
        for id in ids { enqueue(Job(id: id, apply: mode == .confident, userInitiated: false)) }
        return ids.count
    }

    private func enqueue(_ job: Job) {
        guard !workingIDs.contains(job.id) else { return }
        workingIDs.insert(job.id)
        queue.append(job)
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, let next = self.queue.first {
                self.queue.removeFirst()
                await self.process(next)
                self.workingIDs.remove(next.id)
                self.revision += 1
            }
            self?.worker = nil
        }
    }

    // MARK: Analysis

    private func process(_ job: Job) async {
        let store = env.meetingStore
        guard let handle = try? await store.openMeeting(id: job.id) else { return }
        let meeting = handle.meeting

        let summary = (try? await store.loadSummary(for: job.id))?.trimmingCharacters(in: .whitespacesAndNewlines)
        var excerpt: String?
        if summary?.isEmpty ?? true {
            let segments = (try? await store.loadTranscript(for: job.id)) ?? []
            let text = segments.prefix(300).map(\.text).joined(separator: " ")
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }   // nothing to go on
            excerpt = text
        }

        let tree = await store.currentTree()
        let profiles = FolderProfiler.profiles(from: tree, excluding: meeting.id)
        let candidates = FolderScorer.rank(meeting, in: profiles, limit: 5)
        let labelCounts = Self.labelCounts(in: tree)

        let engine = env.summarizationEngine
        let modelId = env.summarizationModelId
        let stored: StoredAnalysis
        do {
            let reply = try await ChatOutput.collect(engine.chat(
                messages: [
                    .system(AnalysisPrompt.system),
                    .user(AnalysisPrompt.user(
                        meeting: meeting, summary: summary, transcriptExcerpt: excerpt,
                        profiles: profiles, candidates: candidates, labelCounts: labelCounts
                    )),
                ],
                modelId: modelId,
                options: ChatOptions(json: true, temperature: 0.2)
            ))
            let analysis = try MeetingAnalysis.parse(
                reply: reply, validFolders: profiles.map(\.path), knownLabels: labelCounts.map(\.label)
            )
            stored = StoredAnalysis(engine: type(of: engine).kind, model: modelId, analysis: analysis)
        } catch {
            Self.log.notice("Analysis failed: \(error.localizedDescription, privacy: .public)")
            // Fall back to what the library itself says, but never act on it.
            guard let top = candidates.first else {
                if job.userInitiated { env.presentError(error, while: "suggest a folder for this meeting") }
                return
            }
            stored = StoredAnalysis(
                engine: "rules", model: "",
                analysis: MeetingAnalysis(folder: top.path, confidence: min(top.score, 0.7), reason: top.reason)
            )
            if job.userInitiated { env.presentError(error, while: "ask the summary engine about this meeting") }
        }

        do { try stored.save(to: handle.folderURL) }
        catch { Self.log.error("Couldn't save analysis: \(error.localizedDescription, privacy: .public)") }

        if job.apply, !(stored.engine == "rules") {
            await applyAutomatically(stored.analysis, candidates: candidates, meetingID: job.id, tree: tree)
        }
    }

    private static func labelCounts(in tree: FolderNode) -> [(label: String, count: Int)] {
        var counts: [String: (spelling: String, count: Int)] = [:]
        for meeting in tree.allMeetings {
            for label in meeting.labels ?? [] {
                let key = label.lowercased()
                counts[key] = (counts[key]?.spelling ?? label, (counts[key]?.count ?? 0) + 1)
            }
        }
        return counts.values.sorted { $0.count > $1.count }.map { ($0.spelling, $0.count) }
    }

    // MARK: Acting on it

    private func applyAutomatically(
        _ analysis: MeetingAnalysis, candidates: [FolderCandidate], meetingID: UUID, tree: FolderNode
    ) async {
        let store = env.meetingStore
        // Re-read: the meeting may have been filed or edited while the engine was thinking.
        guard let handle = try? await store.openMeeting(id: meetingID) else { return }
        var meeting = handle.meeting
        let root = env.rootURL.standardizedFileURL
        let parent = handle.folderURL.deletingLastPathComponent().standardizedFileURL
        let inInbox = parent == root

        var previousTitle: String?
        var previousLabels: [String]?
        var previousFolder: String?
        var destination: URL?

        if let title = FilingPolicy.titleReplacement(for: meeting, analysis: analysis) {
            previousTitle = meeting.title
            meeting.title = title
        }
        if let labels = FilingPolicy.labelsToAdd(for: meeting, analysis: analysis) {
            previousLabels = meeting.labels ?? []
            meeting.labels = labels
        }
        var movedTo: String?
        if FilingPolicy.mayAutoMove(meeting, inInbox: inInbox),
           FilingPolicy.isConfident(analysis, topCandidate: candidates.first),
           let path = analysis.folder,
           let folder = tree.allFolders.first(where: { $0.displayPath(relativeTo: root) == path }) {
            destination = folder.url
            previousFolder = ""   // the Inbox
            movedTo = path
        }

        guard previousTitle != nil || previousLabels != nil || destination != nil else { return }

        meeting.filing = FilingRecord(
            method: .ai, reason: analysis.reason, confidence: analysis.confidence,
            previousFolder: previousFolder, previousTitle: previousTitle, previousLabels: previousLabels
        )
        guard await env.attempt("save the meeting details", { try await store.updateMeeting(meeting) }) != nil else { return }
        if let destination {
            await env.attempt("file the meeting") {
                try await MeetingFiler(env: env).move(meetingID: meetingID, to: destination)
            }
        }
        await env.refreshFolderTree()

        let summary: String
        if let movedTo { summary = "Filed in \(movedTo)" }
        else if previousTitle != nil { summary = "Gave it a title" }
        else { summary = "Added labels" }
        notice = FilingNotice(meetingID: meetingID, meetingTitle: meeting.title, summary: summary)
    }

    /// Puts back what an automatic filing changed, and tells automatic filing to leave the meeting alone.
    func undo(meetingID: UUID) async {
        let store = env.meetingStore
        guard let handle = try? await store.openMeeting(id: meetingID),
              let record = handle.meeting.filing, record.method == .ai else { return }
        var meeting = handle.meeting
        if let title = record.previousTitle { meeting.title = title }
        if let labels = record.previousLabels { meeting.labels = labels.isEmpty ? nil : labels }
        meeting.filing = FilingRecord(method: .user, reason: "Undone")
        guard await env.attempt("undo the filing", { try await store.updateMeeting(meeting) }) != nil else { return }

        if let previous = record.previousFolder {
            let root = env.rootURL.standardizedFileURL
            let tree = await store.currentTree()
            let target = previous.isEmpty
                ? root
                : tree.allFolders.first(where: { $0.displayPath(relativeTo: root) == previous })?.url
            if let target {
                await env.attempt("move the meeting back") {
                    try await MeetingFiler(env: env).move(meetingID: meetingID, to: target)
                }
            }
        }
        if notice?.meetingID == meetingID { notice = nil }
        await env.refreshFolderTree()
        revision += 1
    }

    // MARK: Suggestions the user decides on

    /// The analysis on disk if it still has something to offer and the user hasn't acted since.
    func pendingSuggestion(for handle: MeetingHandle) -> FilingSuggestion? {
        guard let stored = StoredAnalysis.load(from: handle.folderURL) else { return nil }
        let meeting = handle.meeting
        if let acted = meeting.filing, acted.at >= stored.date { return nil }
        guard let root = env.folderTree else { return nil }
        let analysis = stored.analysis
        let rootURL = env.rootURL.standardizedFileURL
        let current = root.node(at: handle.folderURL.deletingLastPathComponent())?.displayPath(relativeTo: rootURL) ?? ""

        var folderPath: String?
        var folderURL: URL?
        if let path = analysis.folder, path.caseInsensitiveCompare(current) != .orderedSame,
           let node = root.allFolders.first(where: { $0.displayPath(relativeTo: rootURL) == path }) {
            folderPath = path
            folderURL = node.url
        }
        let newFolder = folderPath == nil ? analysis.newFolder : nil
        let title = analysis.title.flatMap { $0.caseInsensitiveCompare(meeting.title) == .orderedSame ? nil : $0 }
        let have = Set((meeting.labels ?? []).map { $0.lowercased() })
        let labels = analysis.labels.filter { !have.contains($0.lowercased()) }

        guard folderPath != nil || newFolder != nil || title != nil || !labels.isEmpty else { return nil }
        return FilingSuggestion(
            analysis: stored, folderPath: folderPath, folderURL: folderURL,
            newFolderPath: newFolder, title: title, labels: labels
        )
    }

    /// The user accepted some or all of a suggestion.
    func accept(
        _ suggestion: FilingSuggestion, meetingID: UUID,
        moveFolder: Bool, setTitle: Bool, addLabels: Bool
    ) async {
        let store = env.meetingStore
        guard let handle = try? await store.openMeeting(id: meetingID) else { return }
        var meeting = handle.meeting
        if setTitle, let title = suggestion.title { meeting.title = title }
        if addLabels {
            var labels = meeting.labels ?? []
            for l in suggestion.labels where !labels.contains(where: { $0.caseInsensitiveCompare(l) == .orderedSame }) { labels.append(l) }
            meeting.labels = labels
        }
        meeting.filing = FilingRecord(method: .user, reason: suggestion.reason)
        guard await env.attempt("save the meeting details", { try await store.updateMeeting(meeting) }) != nil else { return }

        if moveFolder {
            await env.attempt("file the meeting") {
                let filer = MeetingFiler(env: env)
                var target = suggestion.folderURL
                if target == nil, let path = suggestion.newFolderPath { target = try await filer.createNestedFolders(path: path) }
                if let target { try await filer.move(meetingID: meetingID, to: target) }
            }
        }
        await env.refreshFolderTree()
        revision += 1
    }

    /// "File" on Home: acts on the saved suggestion as it stands (folder and labels; the title only if
    /// the current one is a placeholder). Returns false if there was nothing left to apply.
    @discardableResult
    func fileSuggested(meetingID: UUID) async -> Bool {
        guard let handle = try? await env.meetingStore.openMeeting(id: meetingID),
              let suggestion = pendingSuggestion(for: handle) else { return false }
        await accept(
            suggestion, meetingID: meetingID,
            moveFolder: suggestion.folderPath != nil || suggestion.newFolderPath != nil,
            setTitle: TitleCheck.isGeneric(handle.meeting.title),
            addLabels: true
        )
        return true
    }

    /// "Not now": the suggestion goes away and automatic filing leaves this meeting alone.
    func dismiss(meetingID: UUID) async {
        let store = env.meetingStore
        guard let handle = try? await store.openMeeting(id: meetingID) else { return }
        var meeting = handle.meeting
        meeting.filing = FilingRecord(method: .user, reason: "Suggestion dismissed")
        await env.attempt("save the meeting details") { try await store.updateMeeting(meeting) }
        revision += 1
    }
}
