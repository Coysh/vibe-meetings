import Foundation
import VMCore
import VMStorage

// vm-filing-eval <library folder>
//
// Leave-one-out: for every meeting that is already filed in a folder, ask "if this one were
// new, where would filing put it?" using only the other meetings, and compare with where it is.
// Compares the old rules (series, person, organisation, first title word in a folder name)
// with FolderScorer. Prints counts, never titles, names or text from the library.

guard CommandLine.arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: vm-filing-eval <library folder>\n".utf8))
    exit(2)
}
let rootURL = URL(fileURLWithPath: (CommandLine.arguments[1] as NSString).expandingTildeInPath)
let tree = FolderTreeScanner.scan(root: rootURL)

struct Filed { let meeting: Meeting; let folder: FolderNode }

/// Meetings filed in a (non-housekeeping) folder, and how many sit in the Inbox.
func collect(_ node: FolderNode, root: URL) -> (filed: [Filed], inbox: Int) {
    var filed: [Filed] = []
    var inbox = 0
    for child in node.children {
        if child.isMeeting, let m = child.meeting {
            if node.url.standardizedFileURL == root.standardizedFileURL { inbox += 1 }
            else if FolderProfiler.isFilingTarget(name: node.name) { filed.append(Filed(meeting: m, folder: node)) }
        } else if !child.isMeeting {
            let sub = collect(child, root: root)
            filed += sub.filed
            inbox += sub.inbox
        }
    }
    return (filed, inbox)
}
let (filed, inbox) = collect(tree, root: rootURL)

let allFolders = tree.allFolders
func path(_ f: FolderNode) -> String { f.displayPath(relativeTo: rootURL) }

// MARK: the old rules (MeetingFiler.suggestFolder), without the meeting itself to lean on

func oldSuggestion(for m: Meeting, in node: FolderNode, others: [Filed]) -> String? {
    if let sid = m.calendarSeriesID,
       let hit = others.filter({ $0.meeting.calendarSeriesID == sid }).max(by: { $0.meeting.startedAt < $1.meeting.startedAt }) {
        return path(hit.folder)
    }
    func named(_ name: String) -> FolderNode? {
        let lower = name.lowercased()
        return allFolders.first(where: { $0.name.lowercased() == lower })
            ?? allFolders.first(where: { $0.name.lowercased().contains(lower) || lower.contains($0.name.lowercased()) })
    }
    if m.resolvedType == .oneOnOne,
       let person = m.person ?? m.attendees?.first(where: { $0.lowercased() != "you" }) {
        if let hit = others.filter({ $0.meeting.person?.lowercased() == person.lowercased() }).max(by: { $0.meeting.startedAt < $1.meeting.startedAt }) {
            return path(hit.folder)
        }
        if let f = named(person) { return path(f) }
    }
    if let org = m.org, !org.isEmpty, let f = named(org) { return path(f) }
    let words = m.title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 3 }
    for f in allFolders where words.contains(where: { f.name.lowercased().contains($0.lowercased()) }) { return path(f) }
    return nil
}

// MARK: run

struct Tally { var suggested = 0, correct = 0 }
var old = Tally(), new = Tally(), newStrong = Tally(), newWeak = Tally()
var agreeBoth = 0, onlyNewRight = 0, onlyOldRight = 0
var emptyTruth = 0
var top3 = 0, noAttendees = 0, noAttendeesRight = 0, hasAttendees = 0, hasAttendeesRight = 0
var parentOrChild = 0, siblingFolder = 0, otherTree = 0
var oneOnOne = 0, oneOnOneRight = 0
var bySignal: [String: Tally] = [:]

for item in filed {
    let truth = path(item.folder)
    let others = filed.filter { $0.meeting.id != item.meeting.id }
    let o = oldSuggestion(for: item.meeting, in: tree, others: others)
    let profiles = FolderProfiler.profiles(from: tree, excluding: item.meeting.id)
    let ranked = FolderScorer.rank(item.meeting, in: profiles, limit: 3)
    let n = ranked.first
    if ranked.contains(where: { $0.path == truth }) { top3 += 1 }

    let oldRight = o == truth
    let newRight = n?.path == truth
    if o != nil { old.suggested += 1; if oldRight { old.correct += 1 } }
    if let n {
        let key = n.signals.map(\.rawValue).sorted().joined(separator: "+")
        bySignal[key.isEmpty ? "(none)" : key, default: Tally()].suggested += 1
        if newRight { bySignal[key.isEmpty ? "(none)" : key, default: Tally()].correct += 1 }
        new.suggested += 1; if newRight { new.correct += 1 }
        if n.strength == .strong { newStrong.suggested += 1; if newRight { newStrong.correct += 1 } }
        else { newWeak.suggested += 1; if newRight { newWeak.correct += 1 } }
    }
    if FolderScorer.peopleCount(of: item.meeting) == 0 { noAttendees += 1; if newRight { noAttendeesRight += 1 } }
    else { hasAttendees += 1; if newRight { hasAttendeesRight += 1 } }
    if item.meeting.resolvedType == .oneOnOne { oneOnOne += 1; if newRight { oneOnOneRight += 1 } }
    if let n, !newRight {
        if n.path.hasPrefix(truth + "/") || truth.hasPrefix(n.path + "/") { parentOrChild += 1 }
        else if (n.path as NSString).deletingLastPathComponent == (truth as NSString).deletingLastPathComponent { siblingFolder += 1 }
        else { otherTree += 1 }
    }
    if oldRight && newRight { agreeBoth += 1 } else if newRight { onlyNewRight += 1 } else if oldRight { onlyOldRight += 1 }
    if profiles.first(where: { $0.path == truth })?.meetingCount == 0 { emptyTruth += 1 }
}

func pct(_ a: Int, _ b: Int) -> String { b == 0 ? "n/a" : String(format: "%.0f%%", Double(a) * 100 / Double(b)) }
let total = filed.count
print("meetings filed in a folder: \(total)   in the Inbox: \(inbox)")
print("(leave-one-out; a meeting alone in its folder can't be placed by either method: \(emptyTruth))")
print("")
print("                       suggests   right   of all   when it suggests")
print("old rules              \(pad(old.suggested))   \(pad(old.correct))   \(pad(pct(old.correct, total)))   \(pct(old.correct, old.suggested))")
print("new scorer, any        \(pad(new.suggested))   \(pad(new.correct))   \(pad(pct(new.correct, total)))   \(pct(new.correct, new.suggested))")
print("  strong matches       \(pad(newStrong.suggested))   \(pad(newStrong.correct))   \(pad(pct(newStrong.correct, total)))   \(pct(newStrong.correct, newStrong.suggested))")
print("  weak matches         \(pad(newWeak.suggested))   \(pad(newWeak.correct))   \(pad(pct(newWeak.correct, total)))   \(pct(newWeak.correct, newWeak.suggested))")
print("")
print("right within the top 3 candidates: \(top3) of \(total) (\(pct(top3, total)))")
print("with attendees on the meeting: \(hasAttendees), right \(hasAttendeesRight) (\(pct(hasAttendeesRight, hasAttendees)))   without: \(noAttendees), right \(noAttendeesRight) (\(pct(noAttendeesRight, noAttendees)))")
print("1:1s: \(oneOnOne), right \(oneOnOneRight) (\(pct(oneOnOneRight, oneOnOne)))")
print("when wrong: parent/child folder \(parentOrChild), sibling folder \(siblingFolder), elsewhere \(otherTree)")
print("by the signals behind the top candidate:")
for (k, t) in bySignal.sorted(by: { $0.value.suggested > $1.value.suggested }) {
    print("  \(k.padding(toLength: 34, withPad: " ", startingAt: 0)) \(pad(t.suggested)) suggested, \(pct(t.correct, t.suggested)) right")
}
print("right by both: \(agreeBoth)   only the new scorer: \(onlyNewRight)   only the old rules: \(onlyOldRight)")

func pad(_ s: String) -> String { String(repeating: " ", count: max(0, 6 - s.count)) + s }
func pad(_ n: Int) -> String { pad(String(n)) }
