import XCTest
import VMCore
@testable import VMSummarization

final class PromptLoaderTests: XCTestCase {
    private func meeting() -> Meeting {
        var m = Meeting(
            title: "Budget review",
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            endedAt: Date(timeIntervalSince1970: 1_700_003_600),
            folderRelativePath: "x",
            transcriptionEngine: EngineRef(kind: "t", version: "1"),
            modelId: "m",
            meetingType: .group,
            attendees: ["Priya", "Sam"],
            org: "Acme"
        )
        m.labels = ["finance"]
        return m
    }

    func testTranscriptStartsWithMeetingInfoThenTranscript() {
        let seg = TranscriptSegment(speakerId: "you", channel: .mic, start: 65, end: 70, text: "Hello there")
        let out = PromptLoader.renderTranscript([seg], speakerNames: ["you": "You"], meeting: meeting())
        XCTAssertTrue(out.hasPrefix(PromptLoader.renderMeetingInfo(meeting())))
        XCTAssertTrue(out.contains("- **Organisation:** Acme"))
        XCTAssertTrue(out.contains("- **Attendees:** Priya, Sam"))
        XCTAssertTrue(out.contains("## Transcript\n\n**[01:05] You**\nHello there"))
    }

    func testCondensedNotesCarryMeetingInfoPartsAndUserNotes() {
        let out = PromptLoader.renderCondensedNotes(
            meeting: meeting(),
            parts: [("00:00–30:00", "- decided X"), ("30:00–60:00", "- Priya owns Y")],
            userNotes: "  remember Z  "
        )
        XCTAssertTrue(out.hasPrefix("## Meeting info"))
        XCTAssertTrue(out.contains("### Part 1 of 2 (00:00–30:00)\n\n- decided X"))
        XCTAssertTrue(out.contains("### Part 2 of 2 (30:00–60:00)\n\n- Priya owns Y"))
        XCTAssertTrue(out.hasSuffix("## User's own notes\n\nremember Z\n"))
    }

    func testChunkNotesPromptSaysWhichPart() {
        XCTAssertTrue(PromptLoader.chunkNotesPrompt(part: 2, of: 5).contains("part 2 of 5"))
    }
}
