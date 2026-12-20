import Foundation

/// What the AI pass proposes for a meeting: where to file it, a better title, labels.
public struct MeetingAnalysis: Codable, Sendable, Hashable {
    /// An existing folder, as a path relative to the library root. Nil when none fits.
    public var folder: String?
    /// A folder that doesn't exist yet. Only ever suggested, never created automatically.
    public var newFolder: String?
    /// 0…1.
    public var confidence: Double
    public var reason: String
    public var title: String?
    public var labels: [String]
    /// "1-1" or "meeting".
    public var type: String?
    public var org: String?

    public init(
        folder: String? = nil, newFolder: String? = nil, confidence: Double = 0, reason: String = "",
        title: String? = nil, labels: [String] = [], type: String? = nil, org: String? = nil
    ) {
        self.folder = folder
        self.newFolder = newFolder
        self.confidence = confidence
        self.reason = reason
        self.title = title
        self.labels = labels
        self.type = type
        self.org = org
    }
}

/// A saved analysis (`analysis.json` in the meeting's folder), with who produced it and when.
public struct StoredAnalysis: Codable, Sendable, Hashable {
    public var engine: String
    public var model: String
    public var date: Date
    public var analysis: MeetingAnalysis

    public init(engine: String, model: String, date: Date = Date(), analysis: MeetingAnalysis) {
        self.engine = engine
        self.model = model
        self.date = date
        self.analysis = analysis
    }

    public static let fileName = "analysis.json"

    public static func load(from meetingFolder: URL) -> StoredAnalysis? {
        let url = meetingFolder.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(StoredAnalysis.self, from: data)
    }

    public func save(to meetingFolder: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: meetingFolder.appendingPathComponent(Self.fileName), options: .atomic)
    }
}

// MARK: - Parsing the model's reply

public extension MeetingAnalysis {
    /// Reads the model's JSON reply and checks it against reality: a folder it invented is not
    /// a folder, labels are matched to the spelling already in use, and it can't be more sure
    /// than its answer deserves.
    static func parse(reply: String, validFolders: [String], knownLabels: [String]) throws -> MeetingAnalysis {
        let raw = try JSONExtraction.decode(Raw.self, from: reply)

        func clean(_ s: String?) -> String? {
            guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”")),
                  !t.isEmpty, t.lowercased() != "null", t.lowercased() != "none" else { return nil }
            return t
        }
        func normalisedPath(_ s: String) -> String {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")).lowercased()
        }

        var confidence = min(max(raw.confidence ?? 0.5, 0), 1)
        var folder: String?
        var newFolder = clean(raw.newFolder)
        if let claimed = clean(raw.folder) {
            if let match = validFolders.first(where: { normalisedPath($0) == normalisedPath(claimed) }) {
                folder = match
            } else {
                // Not a folder that exists: at best an idea for a new one, and not a confident one.
                if newFolder == nil { newFolder = claimed }
                confidence = min(confidence, 0.3)
            }
        }
        if folder == nil { confidence = min(confidence, 0.5) }

        var labels: [String] = []
        for label in raw.labels ?? [] {
            guard let t = clean(label), t.count <= 30 else { continue }
            let spelling = knownLabels.first(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) ?? t
            if !labels.contains(where: { $0.caseInsensitiveCompare(spelling) == .orderedSame }) { labels.append(spelling) }
        }

        var title = clean(raw.title)
        if let t = title, t.count > 100 { title = nil }
        let type = clean(raw.type).flatMap { ["1-1", "meeting"].contains($0.lowercased()) ? $0.lowercased() : nil }

        return MeetingAnalysis(
            folder: folder, newFolder: newFolder, confidence: confidence,
            reason: clean(raw.reason) ?? "", title: title, labels: Array(labels.prefix(4)),
            type: type, org: clean(raw.org)
        )
    }

    /// The reply as models actually write it: numbers as strings, fields missing, nulls everywhere.
    private struct Raw: Decodable {
        var folder: String?
        var newFolder: String?
        var confidence: Double?
        var reason: String?
        var title: String?
        var labels: [String]?
        var type: String?
        var org: String?

        enum CodingKeys: String, CodingKey { case folder, newFolder, confidence, reason, title, labels, type, org }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            folder = try? c.decodeIfPresent(String.self, forKey: .folder)
            newFolder = try? c.decodeIfPresent(String.self, forKey: .newFolder)
            if let d = try? c.decodeIfPresent(Double.self, forKey: .confidence) {
                confidence = d
            } else if let s = try? c.decodeIfPresent(String.self, forKey: .confidence) {
                confidence = Double(s.trimmingCharacters(in: CharacterSet(charactersIn: "% ")))
                    .map { $0 > 1 ? $0 / 100 : $0 }
            }
            reason = try? c.decodeIfPresent(String.self, forKey: .reason)
            title = try? c.decodeIfPresent(String.self, forKey: .title)
            labels = try? c.decodeIfPresent([String].self, forKey: .labels)
            type = try? c.decodeIfPresent(String.self, forKey: .type)
            org = try? c.decodeIfPresent(String.self, forKey: .org)
        }
    }
}

// MARK: - Deciding what may happen by itself

public enum FilingPolicy {
    /// An AI answer is "confident" at or above this.
    public static let confidentThreshold = 0.8

    /// Confident enough to move the meeting without asking, and not contradicting a strong rule-based match.
    public static func isConfident(_ analysis: MeetingAnalysis, topCandidate: FolderCandidate?) -> Bool {
        guard let folder = analysis.folder, analysis.confidence >= confidentThreshold else { return false }
        if let top = topCandidate, top.strength == .strong,
           top.path.caseInsensitiveCompare(folder) != .orderedSame {
            return false   // the AI and the evidence in the library disagree: let a person look
        }
        return true
    }

    /// Automatic changes leave a meeting alone once the user has filed it, kept it, or dismissed a suggestion.
    public static func mayAutoEdit(_ meeting: Meeting) -> Bool {
        meeting.filing?.method != .user
    }

    /// Only a meeting still in the Inbox is ever moved automatically.
    public static func mayAutoMove(_ meeting: Meeting, inInbox: Bool) -> Bool {
        inInbox && mayAutoEdit(meeting)
    }

    /// A better title, only for a meeting that never had a real one: a placeholder, no calendar
    /// event behind it. A title the user typed or a calendar supplied is theirs.
    public static func titleReplacement(for meeting: Meeting, analysis: MeetingAnalysis) -> String? {
        guard mayAutoEdit(meeting), meeting.calendarTitle == nil,
              let title = analysis.title, TitleCheck.isGeneric(meeting.title),
              title.caseInsensitiveCompare(meeting.title) != .orderedSame else { return nil }
        return title
    }

    /// Labels to add, only to a meeting that has none.
    public static func labelsToAdd(for meeting: Meeting, analysis: MeetingAnalysis) -> [String]? {
        guard mayAutoEdit(meeting), (meeting.labels ?? []).isEmpty, !analysis.labels.isEmpty else { return nil }
        return analysis.labels
    }
}

public enum TitleCheck {
    /// Placeholder titles the app (or a file import) makes up: "Untitled", "Teams call 14:05",
    /// "Call 9:30 am", "New meeting", a recording's file name.
    public static func isGeneric(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.isEmpty || t.hasPrefix("untitled") || t == "new meeting" || t == "meeting" { return true }
        if t.range(of: #"^([a-z]+ )?call \d{1,2}[:.]\d{2}(\s?[ap]\.?m\.?)?$"#, options: .regularExpression) != nil { return true }
        if t.range(of: #"\.(m4a|mp3|wav|aac|flac|mp4|mov|m4v|caf)$"#, options: .regularExpression) != nil { return true }
        if t.range(of: #"^(new )?(recording|audio|voice memo|voice note)\b"#, options: .regularExpression) != nil { return true }
        return false
    }
}

// MARK: - The prompt

public enum AnalysisPrompt {
    public static let system = """
    You organise a library of meeting recordings. For one meeting you decide where it belongs among the \
    existing folders, suggest a better title if the current one is a placeholder, and suggest labels.

    Reply with one JSON object and nothing else, with these keys:
    - "folder": the path of the best existing folder, copied exactly from the list you're given, or null if \
    none fits.
    - "newFolder": a path for a new folder only if no existing folder fits and one clearly should exist; \
    otherwise null.
    - "confidence": a number from 0 to 1 for the folder choice. Use 0.8 or more only when people, series or \
    subject clearly match what is already filed there; use 0.5 or less if you are guessing.
    - "reason": one short sentence saying why, naming the evidence (a person, a recurring meeting, a topic).
    - "title": a clear title of at most 8 words describing what the meeting was about, or null if the current \
    title is already good. Do not just repeat the date or the app name.
    - "labels": up to 3 short labels. Reuse labels from the existing list wherever one fits; invent a new one \
    only for a clear recurring theme.
    - "type": "1-1" for a conversation between two people, otherwise "meeting".
    - "org": the organisation the meeting was with, if clear from the summary, otherwise null.

    Judge by people and subject. Folders named after a person or a project hold meetings with or about that \
    person or project. Never invent a folder path for "folder". Use only facts in what you're given.
    """

    /// The user message: the meeting, what's already filed where, and the evidence so far.
    public static func user(
        meeting: Meeting,
        summary: String?,
        transcriptExcerpt: String?,
        profiles: [FolderProfile],
        candidates: [FolderCandidate],
        labelCounts: [(label: String, count: Int)]
    ) -> String {
        var out = "## The meeting\n"
        out += "- Title: \(meeting.title)\n"
        out += "- Date: \(meeting.startedAt.formatted(date: .abbreviated, time: .shortened))\n"
        if let d = meeting.duration { out += "- Length: \(Int(d / 60)) minutes\n" }
        if let a = meeting.attendees, !a.isEmpty { out += "- Attendees: \(a.joined(separator: ", "))\n" }
        if let o = meeting.org, !o.isEmpty { out += "- Organisation: \(o)\n" }
        if let t = meeting.meetingType { out += "- Type: \(t.rawValue)\n" }
        if let l = meeting.labels, !l.isEmpty { out += "- Labels: \(l.joined(separator: ", "))\n" }
        out += "- Recurring calendar event: \(meeting.calendarSeriesID == nil ? "no" : "yes")\n"

        if let summary, !summary.isEmpty {
            out += "\n## Summary\n\(String(summary.prefix(6_000)))\n"
        } else if let transcriptExcerpt, !transcriptExcerpt.isEmpty {
            out += "\n## Start of the transcript (there is no summary yet)\n\(String(transcriptExcerpt.prefix(6_000)))\n"
        }

        if !candidates.isEmpty {
            out += "\n## Folders the library's own evidence points to, best first\n"
            for c in candidates { out += "- \(c.path) (\(c.strength == .strong ? "strong" : "weak")): \(c.reason)\n" }
        }

        out += "\n## Existing folders\n"
        let listed = profiles.filter { $0.meetingCount > 0 }.sorted { $0.meetingCount > $1.meetingCount }.prefix(60)
        if listed.isEmpty { out += "(none have meetings yet)\n" }
        for p in listed {
            let people = p.attendees.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(3).map(\.key)
            out += "- \(p.path) — \(p.meetingCount) meetings"
            if !people.isEmpty { out += "; people: \(people.joined(separator: ", "))" }
            if !p.recentTitles.isEmpty { out += "; e.g. " + p.recentTitles.prefix(3).map { "“\($0)”" }.joined(separator: ", ") }
            out += "\n"
        }

        if !labelCounts.isEmpty {
            out += "\n## Labels already in use\n"
            out += labelCounts.prefix(30).map { "\($0.label) (\($0.count))" }.joined(separator: ", ") + "\n"
        }
        out += "\nReturn the JSON object now."
        return out
    }
}
