import Foundation

/// What a folder holds, summarised from the meetings filed directly in it.
public struct FolderProfile: Sendable, Hashable, Identifiable {
    public var id: String { path }
    public let url: URL
    /// Relative to the library root ("Clients/Acme").
    public let path: String
    public let name: String
    /// Meetings filed directly in this folder (not its subfolders).
    public let meetingCount: Int
    /// Lowercased attendee → how many of this folder's meetings they were in.
    public let attendees: [String: Int]
    /// The same, counting only 1:1s / only group meetings. Who you meet one-to-one says where a
    /// 1:1 goes; it says nothing about where a group meeting they're in goes.
    public let attendeesOneToOne: [String: Int]
    public let attendeesGroup: [String: Int]
    public let orgs: [String: Int]
    public let labels: [String: Int]
    public let seriesIDs: [String: Int]
    /// Lowercased title word → how many of this folder's meetings have it.
    public let titleWords: [String: Int]
    /// A few recent titles, newest first, to show the model what belongs here.
    public let recentTitles: [String]
}

public enum FolderProfiler {
    /// Folders a meeting can be filed into: not the library root (that's the Inbox), not
    /// `_templates`-style housekeeping folders, not archives.
    public static func isFilingTarget(name: String) -> Bool {
        !name.hasPrefix("_") && !name.lowercased().contains("archive")
    }

    /// A profile for every filing-target folder under `root`. `excluding` leaves one meeting
    /// out of the statistics, to ask "where would this have gone without itself to go on?".
    public static func profiles(from root: FolderNode, excluding meetingID: UUID? = nil) -> [FolderProfile] {
        var out: [FolderProfile] = []
        func visit(_ node: FolderNode) {
            for child in node.children where !child.isMeeting {
                guard isFilingTarget(name: child.name) else { continue }
                out.append(profile(of: child, root: root.url, excluding: meetingID))
                visit(child)
            }
        }
        visit(root)
        return out
    }

    private static func profile(of folder: FolderNode, root: URL, excluding meetingID: UUID?) -> FolderProfile {
        let meetings = folder.children.compactMap { $0.isMeeting ? $0.meeting : nil }
            .filter { $0.id != meetingID }
            .sorted { $0.startedAt > $1.startedAt }
        var attendees: [String: Int] = [:], oneToOne: [String: Int] = [:], group: [String: Int] = [:], orgs: [String: Int] = [:], labels: [String: Int] = [:]
        var series: [String: Int] = [:], words: [String: Int] = [:]
        for m in meetings {
            for a in Set(FolderScorer.people(of: m)) {
                attendees[a, default: 0] += 1
                if m.resolvedType == .oneOnOne { oneToOne[a, default: 0] += 1 } else { group[a, default: 0] += 1 }
            }
            if let o = m.org?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !o.isEmpty { orgs[o, default: 0] += 1 }
            for l in Set((m.labels ?? []).map { $0.lowercased() }) { labels[l, default: 0] += 1 }
            if let s = m.calendarSeriesID, !s.isEmpty { series[s, default: 0] += 1 }
            for w in Set(FolderScorer.words(in: m.title)) { words[w, default: 0] += 1 }
        }
        return FolderProfile(
            url: folder.url,
            path: folder.displayPath(relativeTo: root),
            name: folder.name,
            meetingCount: meetings.count,
            attendees: attendees, attendeesOneToOne: oneToOne, attendeesGroup: group, orgs: orgs, labels: labels, seriesIDs: series, titleWords: words,
            recentTitles: meetings.prefix(5).map(\.title)
        )
    }
}

/// A folder worth suggesting, and why.
public struct FolderCandidate: Sendable, Hashable, Identifiable {
    public enum Strength: Int, Sendable, Comparable {
        case weak = 0, strong = 1
        public static func < (a: Strength, b: Strength) -> Bool { a.rawValue < b.rawValue }
    }

    /// What pointed at this folder.
    public enum Signal: String, Sendable, Hashable, CaseIterable {
        case series, attendees, personFolder, organisation, titleWords
    }

    public var id: String { path }
    public let url: URL
    public let path: String
    public let score: Double
    public let strength: Strength
    public let reason: String
    public let signals: Set<Signal>

    public init(url: URL, path: String, score: Double, strength: Strength, reason: String, signals: Set<Signal> = []) {
        self.url = url
        self.path = path
        self.score = score
        self.strength = strength
        self.reason = reason
        self.signals = signals
    }
}

/// Ranks folders for a meeting by what's already filed there.
///
/// Everything is weighted by how *distinctive* it is: an organisation that is on nearly every
/// meeting, or a word like "weekly", says nothing about where one belongs; a person who only
/// ever appears in one folder says a lot.
public enum FolderScorer {
    static let minimumScore = 0.15
    static let strongScore = 0.9

    public static func rank(_ meeting: Meeting, in profiles: [FolderProfile], limit: Int = 5) -> [FolderCandidate] {
        let people = Array(Set(people(of: meeting)))
        let words = Array(Set(words(in: meeting.title)))
        let org = meeting.org?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let series = meeting.calendarSeriesID
        let isOneToOne = meeting.resolvedType == .oneOnOne
        let attendeeKeys: KeyPath<FolderProfile, [String: Int]> = isOneToOne ? \.attendeesOneToOne : \.attendeesGroup

        // How many meetings (and folders) each person / word / org turns up in, across the library.
        func spread(_ keyPath: KeyPath<FolderProfile, [String: Int]>, _ key: String) -> (meetings: Int, folders: Int) {
            var m = 0, f = 0
            for p in profiles { let n = p[keyPath: keyPath][key] ?? 0; if n > 0 { m += n; f += 1 } }
            return (m, f)
        }

        var candidates: [FolderCandidate] = []
        for p in profiles {
            var score = 0.0
            var reasons: [(weight: Double, text: String)] = []
            var strong = false
            var signals: Set<FolderCandidate.Signal> = []

            if let series, let n = p.seriesIDs[series], n > 0 {
                score += 1.0; strong = true; signals.insert(.series)
                reasons.append((1.0, n == 1 ? "Same recurring meeting as one filed here" : "Same recurring meeting as \(n) filed here"))
            }

            // People: what share of each person's meetings are here, weighted by how few folders they're in.
            var attendeeScore = 0.0
            var bestPerson: (name: String, here: Int, all: Int, weight: Double)?
            for person in people {
                let here = p[keyPath: attendeeKeys][person] ?? 0
                guard here > 0 else { continue }
                let (all, folders) = spread(attendeeKeys, person)
                let weight = (Double(here) / Double(all)) / Double(max(folders, 1))
                attendeeScore += weight
                if weight > (bestPerson?.weight ?? 0) { bestPerson = (person, here, all, weight) }
            }
            attendeeScore /= Double(max(people.count, 1))
            if attendeeScore > 0 {
                score += 0.8 * attendeeScore
                signals.insert(.attendees)
                if attendeeScore >= 0.5 { strong = true }
                if let b = bestPerson, b.weight >= 0.3 {
                    let who = display(b.name)
                    let text = b.here == b.all
                        ? (b.here == 1 ? "\(who)'s one filed meeting is here" : "All \(b.here) of \(who)'s filed meetings are here")
                        : "\(b.here) of \(who)'s \(b.all) filed meetings are here"
                    reasons.append((0.8 * attendeeScore, text))
                }
            }

            // A 1:1 with someone, and a folder named after them ("Sam Lee").
            let folderName = p.name.lowercased()
            if isOneToOne, people.contains(folderName) {
                score += 0.8; strong = true; signals.insert(.personFolder)
                reasons.append((0.8, "A folder for \(p.name)"))
            }

            // Organisation: only counts where it's distinctive.
            if let org, !org.isEmpty, let here = p.orgs[org], here > 0 {
                let (all, folders) = spread(\.orgs, org)
                let weight = (Double(here) / Double(all)) / Double(max(folders, 1))
                score += 0.3 * weight
                if weight >= 0.4 { signals.insert(.organisation) }
                if weight >= 0.4 { reasons.append((0.3 * weight, "\(here) meetings here are with \(meeting.org ?? "")")) }
            }

            // Title words, as whole words, against this folder's own meeting titles and its name.
            var titleScore = 0.0
            var bestWord: (word: String, here: Int, weight: Double)?
            let nameWords = Set(Self.words(in: p.name))
            for w in words {
                if let here = p.titleWords[w], here > 0 {
                    let (all, folders) = spread(\.titleWords, w)
                    let weight = (Double(here) / Double(all)) / Double(max(folders, 1))
                    titleScore += weight
                    if weight > (bestWord?.weight ?? 0) { bestWord = (w, here, weight) }
                }
                if nameWords.contains(w) {
                    titleScore += 0.6
                    reasons.append((0.5, "“\(w)” is in the folder's name"))
                }
            }
            titleScore /= Double(max(words.count, 1))
            score += 0.5 * titleScore
            if titleScore >= 0.3 { signals.insert(.titleWords) }
            if let b = bestWord, b.weight >= 0.4 {
                reasons.append((0.5 * titleScore, "\(b.here) meetings here have “\(b.word)” in the title"))
            }

            guard score >= minimumScore else { continue }
            if score >= strongScore { strong = true }
            let reason = reasons.max(by: { $0.weight < $1.weight })?.text ?? "Similar to meetings filed here"
            candidates.append(FolderCandidate(
                url: p.url, path: p.path, score: score,
                strength: strong ? .strong : .weak, reason: reason, signals: signals
            ))
        }
        candidates.sort { $0.score > $1.score }
        return Array(candidates.prefix(limit))
    }

    // MARK: Text helpers

    /// Lowercased attendee names, without "you".
    static func people(of meeting: Meeting) -> [String] {
        (meeting.attendees ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && $0 != "you" }
    }

    /// How many named people (other than "you") the meeting lists.
    public static func peopleCount(of meeting: Meeting) -> Int { people(of: meeting).count }

    /// Title words worth matching on: whole words of three letters or more that aren't filler.
    static func words(in text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 && !stopWords.contains($0) && $0.rangeOfCharacter(from: .letters) != nil }
    }

    private static func display(_ lowercasedName: String) -> String {
        lowercasedName.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    static let stopWords: Set<String> = [
        "the", "and", "for", "with", "from", "about", "into", "this", "that", "our", "your", "you", "are", "was", "has",
        "meeting", "meet", "call", "sync", "catch", "catchup", "chat", "weekly", "daily", "monthly", "fortnightly",
        "check", "update", "updates", "review", "session", "discussion", "touch", "base", "follow", "followup",
        "new", "week", "day", "team", "teams", "zoom", "web", "huddle", "quick", "regular", "one", "invite",
        "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
        "mon", "tue", "wed", "thu", "fri", "sat", "sun", "untitled", "recording",
    ]
}
