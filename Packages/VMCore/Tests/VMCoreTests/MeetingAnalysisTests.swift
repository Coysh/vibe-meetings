import XCTest
@testable import VMCore

final class MeetingAnalysisTests: XCTestCase {
    private let folders = ["Clients/Acme", "People/Sam Lee", "Internal"]
    private let labels = ["Finance", "hiring"]

    private func parse(_ json: String) throws -> MeetingAnalysis {
        try MeetingAnalysis.parse(reply: json, validFolders: folders, knownLabels: labels)
    }

    func testAValidFolderIsKeptWithItsExactSpelling() throws {
        let a = try parse(#"{"folder":"clients/acme/","confidence":0.9,"reason":"Same people","title":null,"labels":["finance","Budget"]}"#)
        XCTAssertEqual(a.folder, "Clients/Acme")
        XCTAssertEqual(a.confidence, 0.9)
        XCTAssertNil(a.title)
        XCTAssertEqual(a.labels, ["Finance", "Budget"], "existing spelling reused, new label kept")
    }

    func testAnInventedFolderBecomesAWeakNewFolderIdea() throws {
        let a = try parse(#"{"folder":"Clients/Globex","confidence":0.95,"reason":"x"}"#)
        XCTAssertNil(a.folder)
        XCTAssertEqual(a.newFolder, "Clients/Globex")
        XCTAssertLessThanOrEqual(a.confidence, 0.3)
    }

    func testNoFolderCapsConfidence() throws {
        XCTAssertLessThanOrEqual(try parse(#"{"folder":null,"confidence":0.99}"#).confidence, 0.5)
    }

    func testConfidenceAsAStringOrPercentage() throws {
        XCTAssertEqual(try parse(#"{"folder":"Internal","confidence":"0.85"}"#).confidence, 0.85, accuracy: 0.001)
        XCTAssertEqual(try parse(#"{"folder":"Internal","confidence":"90%"}"#).confidence, 0.9, accuracy: 0.001)
        XCTAssertEqual(try parse(#"{"folder":"Internal","confidence":7}"#).confidence, 1.0, "clamped")
    }

    func testNullishStringsAndOddTypesAreTolerated() throws {
        let a = try parse(#"{"folder":"None","title":"null","labels":"oops","type":"workshop","org":""}"#)
        XCTAssertNil(a.folder); XCTAssertNil(a.title); XCTAssertEqual(a.labels, []); XCTAssertNil(a.type); XCTAssertNil(a.org)
    }

    func testTypeIsOnlyOneOfTheTwoKnown() throws {
        XCTAssertEqual(try parse(#"{"type":"1-1"}"#).type, "1-1")
        XCTAssertEqual(try parse(#"{"type":"Meeting"}"#).type, "meeting")
    }

    func testReplyWrappedInFenceAndChatter() throws {
        let a = try parse("Here you go:\n```json\n{\"folder\":\"Internal\",\"confidence\":0.8}\n```")
        XCTAssertEqual(a.folder, "Internal")
    }

    func testLabelsAreLimitedAndDeduplicated() throws {
        let a = try parse(#"{"labels":["a","A","b","c","d","e"]}"#)
        XCTAssertEqual(a.labels, ["a", "b", "c", "d"])
    }

    func testNoJSONThrows() {
        XCTAssertThrowsError(try parse("I can't tell."))
    }

    // MARK: policy

    private func meeting(title: String = "Teams call 14:05", calendarTitle: String? = nil, labels: [String]? = nil, filing: FilingRecord? = nil) -> Meeting {
        Meeting(title: title, startedAt: Date(), folderRelativePath: "x", transcriptionEngine: EngineRef(kind: "t", version: "1"),
                modelId: "m", calendarTitle: calendarTitle, labels: labels, filing: filing)
    }

    private func candidate(_ path: String, _ strength: FolderCandidate.Strength) -> FolderCandidate {
        FolderCandidate(url: URL(fileURLWithPath: "/lib/\(path)"), path: path, score: 1, strength: strength, reason: "")
    }

    func testGenericTitles() {
        for t in ["Untitled", "Untitled 18 Dec", "Teams call 14:05", "Zoom call 9:30 AM", "Call 9.30", "Web call 14:05",
                  "New meeting", "voice memo 12.m4a", "Recording 3", "interview.mp3", ""] {
            XCTAssertTrue(TitleCheck.isGeneric(t), t)
        }
        for t in ["Budget review", "1:1 with Sam", "Call with Priya", "Acme kickoff"] {
            XCTAssertFalse(TitleCheck.isGeneric(t), t)
        }
    }

    func testConfidenceNeedsHighScoreAndAgreementWithStrongEvidence() {
        let high = MeetingAnalysis(folder: "Clients/Acme", confidence: 0.85)
        XCTAssertTrue(FilingPolicy.isConfident(high, topCandidate: nil))
        XCTAssertTrue(FilingPolicy.isConfident(high, topCandidate: candidate("Clients/Acme", .strong)))
        XCTAssertTrue(FilingPolicy.isConfident(high, topCandidate: candidate("Internal", .weak)))
        XCTAssertFalse(FilingPolicy.isConfident(high, topCandidate: candidate("Internal", .strong)), "disagrees with strong evidence")
        XCTAssertFalse(FilingPolicy.isConfident(MeetingAnalysis(folder: "Clients/Acme", confidence: 0.79), topCandidate: nil))
        XCTAssertFalse(FilingPolicy.isConfident(MeetingAnalysis(folder: nil, confidence: 0.95), topCandidate: nil))
    }

    func testOnlyInboxMeetingsNotTouchedByTheUserMove() {
        XCTAssertTrue(FilingPolicy.mayAutoMove(meeting(), inInbox: true))
        XCTAssertFalse(FilingPolicy.mayAutoMove(meeting(), inInbox: false))
        XCTAssertFalse(FilingPolicy.mayAutoMove(meeting(filing: FilingRecord(method: .user)), inInbox: true))
        XCTAssertTrue(FilingPolicy.mayAutoMove(meeting(filing: FilingRecord(method: .ai)), inInbox: true))
    }

    func testTitleOnlyReplacedWhenGenericAndNotFromACalendar() {
        let a = MeetingAnalysis(title: "Acme budget kickoff")
        XCTAssertEqual(FilingPolicy.titleReplacement(for: meeting(), analysis: a), "Acme budget kickoff")
        XCTAssertNil(FilingPolicy.titleReplacement(for: meeting(title: "Budget review"), analysis: a))
        XCTAssertNil(FilingPolicy.titleReplacement(for: meeting(calendarTitle: "Teams call 14:05"), analysis: a))
        XCTAssertNil(FilingPolicy.titleReplacement(for: meeting(filing: FilingRecord(method: .user)), analysis: a))
        XCTAssertNil(FilingPolicy.titleReplacement(for: meeting(), analysis: MeetingAnalysis()))
    }

    func testLabelsOnlyAddedToAMeetingWithNone() {
        let a = MeetingAnalysis(labels: ["finance"])
        XCTAssertEqual(FilingPolicy.labelsToAdd(for: meeting(), analysis: a), ["finance"])
        XCTAssertNil(FilingPolicy.labelsToAdd(for: meeting(labels: ["hiring"]), analysis: a))
    }

    func testPromptListsFoldersEvidenceAndLabels() {
        let m = meeting()
        let p = FolderProfile(url: URL(fileURLWithPath: "/lib/Clients/Acme"), path: "Clients/Acme", name: "Acme", meetingCount: 4,
                              attendees: ["priya shah": 4, "sam": 1], attendeesOneToOne: [:], attendeesGroup: [:], orgs: [:], labels: [:], seriesIDs: [:], titleWords: [:],
                              recentTitles: ["Budget", "Kickoff"])
        let text = AnalysisPrompt.user(meeting: m, summary: "We agreed the budget.", transcriptExcerpt: nil,
                                       profiles: [p], candidates: [candidate("Clients/Acme", .strong)], labelCounts: [("finance", 3)])
        XCTAssertTrue(text.contains("- Clients/Acme — 4 meetings; people: priya shah, sam; e.g. “Budget”, “Kickoff”"))
        XCTAssertTrue(text.contains("Clients/Acme (strong)"))
        XCTAssertTrue(text.contains("finance (3)"))
        XCTAssertTrue(text.contains("We agreed the budget."))
        XCTAssertTrue(text.hasSuffix("Return the JSON object now."))
    }
}
