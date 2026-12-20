import XCTest
@testable import VMCore

final class FolderScoringTests: XCTestCase {
    private let rootURL = URL(fileURLWithPath: "/lib")

    private func meeting(
        _ title: String, attendees: [String]? = nil, org: String? = nil,
        series: String? = nil, labels: [String]? = nil, day: Int = 1
    ) -> Meeting {
        Meeting(
            title: title,
            startedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(day) * 86_400),
            folderRelativePath: "x",
            transcriptionEngine: EngineRef(kind: "t", version: "1"),
            modelId: "m",
            calendarSeriesID: series,
            labels: labels, attendees: attendees, org: org
        )
    }

    private func meetingNode(_ m: Meeting, in parent: String) -> FolderNode {
        FolderNode(url: rootURL.appendingPathComponent(parent).appendingPathComponent(m.id.uuidString), name: m.title, isMeeting: true, meeting: m, children: [])
    }

    private func folder(_ path: String, _ meetings: [Meeting], children: [FolderNode] = []) -> FolderNode {
        FolderNode(
            url: rootURL.appendingPathComponent(path),
            name: (path as NSString).lastPathComponent,
            isMeeting: false, meeting: nil,
            children: meetings.map { meetingNode($0, in: path) } + children
        )
    }

    private func root(_ children: [FolderNode], inbox: [Meeting] = []) -> FolderNode {
        FolderNode(url: rootURL, name: "lib", isMeeting: false, meeting: nil,
                   children: children + inbox.map { meetingNode($0, in: "") })
    }

    private func top(_ m: Meeting, in tree: FolderNode) -> FolderCandidate? {
        FolderScorer.rank(m, in: FolderProfiler.profiles(from: tree)).first
    }

    func testRecurringSeriesIsAStrongMatch() {
        let tree = root([
            folder("Clients/Acme", [meeting("Acme sprint", series: "S1")]),
            folder("Internal", [meeting("Planning", series: "S2")]),
        ])
        let c = top(meeting("Whatever it's called today", series: "S1"), in: tree)
        XCTAssertEqual(c?.path, "Clients/Acme")
        XCTAssertEqual(c?.strength, .strong)
        XCTAssertTrue(c?.reason.contains("recurring") == true)
    }

    func testADistinctivePersonOutweighsTitleWords() {
        let tree = root([
            folder("People/Sam Lee", (1...4).map { meeting("Catch up \($0)", attendees: ["Sam Lee"], day: $0) }),
            folder("Clients/Weekly Review", (1...4).map { meeting("Weekly review \($0)", attendees: ["Priya Shah"], day: $0) }),
        ])
        let c = top(meeting("Weekly review with Sam", attendees: ["Sam Lee"]), in: tree)
        XCTAssertEqual(c?.path, "People/Sam Lee")
        XCTAssertEqual(c?.strength, .strong)
        XCTAssertTrue(c?.reason.contains("Sam Lee") == true, c?.reason ?? "")
    }

    func testFillerWordsDoNotFileAMeeting() {
        // The old rule filed this under the first folder whose name contained "with" or "week".
        let tree = root([
            folder("Weekend Projects", [meeting("Shed plans")]),
            folder("Partnerships With Schools", [meeting("School visit")]),
        ])
        XCTAssertNil(top(meeting("Weekly sync with the team"), in: tree))
    }

    func testAShortOrgDoesNotMatchLongerFolderNames() {
        let tree = root([
            folder("Team Leads", [meeting("Leads", org: "Leads Co")]),
            folder("Research", [meeting("Reading", org: "Other")]),
        ])
        XCTAssertNil(top(meeting("Kickoff", org: "EA"), in: tree))
    }

    func testAnOrgOnEveryMeetingSaysNothingButARareOneDoes() {
        let everywhere = (1...6).map { meeting("Item \($0)", org: "EA", day: $0) }
        let tree = root([
            folder("A", Array(everywhere[0..<3]) + [meeting("Rare", org: "Acme")]),
            folder("B", Array(everywhere[3...])),
        ])
        XCTAssertNil(top(meeting("New thing", org: "EA"), in: tree), "EA is everywhere, so it can't tell A from B")
        XCTAssertEqual(top(meeting("New thing", org: "Acme"), in: tree)?.path, "A")
    }

    func testAFolderNamedAfterAnAttendeeIsStrongEvenWhenEmpty() {
        let tree = root([folder("People/Jo Park", []), folder("Other", [meeting("x")])])
        let c = top(meeting("1:1", attendees: ["Jo Park"]), in: tree)
        XCTAssertEqual(c?.path, "People/Jo Park")
        XCTAssertEqual(c?.strength, .strong)
    }

    func testHousekeepingAndArchiveFoldersAreNeverTargetsAndInboxMeetingsDontCount() {
        let m = meeting("Budget", attendees: ["Priya Shah"])
        let tree = root([
            folder("_templates", [meeting("Budget", attendees: ["Priya Shah"])]),
            folder("99-Archive", [meeting("Budget", attendees: ["Priya Shah"])]),
            folder("Finance", [meeting("Budget", attendees: ["Priya Shah"])]),
        ], inbox: [meeting("Budget", attendees: ["Priya Shah"])])
        let profiles = FolderProfiler.profiles(from: tree)
        XCTAssertEqual(Set(profiles.map(\.path)), ["Finance"])
        XCTAssertEqual(FolderScorer.rank(m, in: profiles).map(\.path), ["Finance"])
    }

    func testExcludingAMeetingRemovesItFromItsOwnFolder() {
        let mine = meeting("Solo topic", attendees: ["Una Fox"])
        let tree = root([folder("Only", [mine])])
        XCTAssertEqual(top(mine, in: tree)?.path, "Only")
        let without = FolderProfiler.profiles(from: tree, excluding: mine.id)
        XCTAssertEqual(without.first?.meetingCount, 0)
        XCTAssertTrue(FolderScorer.rank(mine, in: without).isEmpty)
    }

    func testYouIsNeverAPerson() {
        let tree = root([folder("A", [meeting("x", attendees: ["You", "Sam Lee"])]), folder("B", [meeting("y", attendees: ["You"])])])
        XCTAssertNil(top(meeting("z", attendees: ["You"]), in: tree))
    }

    func testAGroupMeetingAnAttendeeIsInDoesNotGoToTheirOneToOneFolder() {
        // Found measuring a real library: a group meeting Sam attends was being filed in Sam's 1:1 folder.
        let tree = root([
            folder("People/Sam Lee", (1...5).map { meeting("1:1 Sam \($0)", attendees: ["Sam Lee"], day: $0) }),
            folder("Projects/Atlas", (1...3).map { meeting("Atlas planning \($0)", attendees: ["Priya Shah", "Tom Ng"], day: $0) }),
        ])
        let group = meeting("Atlas planning", attendees: ["Sam Lee", "Priya Shah", "Tom Ng"])
        XCTAssertEqual(top(group, in: tree)?.path, "Projects/Atlas")
        // ...while a 1:1 with Sam does.
        XCTAssertEqual(top(meeting("1:1 catch-up", attendees: ["Sam Lee"]), in: tree)?.path, "People/Sam Lee")
    }
}
