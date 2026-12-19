import XCTest
import VMCore
@testable import VMStorage

/// Saving a meeting's details must never move it between folders: filing is
/// decided by `MeetingFiler` or the user, not as a side effect of an edit.
/// Runs against a synthetic library in a temp directory.
final class UpdateMeetingTests: XCTestCase {
    private var root: URL!
    private var store: FilesystemMeetingStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vmupdate-\(UUID().uuidString)", isDirectory: true)
        store = try FilesystemMeetingStore(rootURL: root)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func draft(_ title: String, type: MeetingType = .group, attendees: [String]? = nil, org: String? = nil) -> MeetingDraft {
        MeetingDraft(
            title: title,
            transcriptionEngine: EngineRef(kind: "test", version: "1"),
            modelId: "test",
            meetingType: type,
            attendees: attendees,
            org: org
        )
    }

    func testOrgEditDoesNotMoveMeetingOutOfTheInbox() async throws {
        let rootNode = await store.currentTree()
        _ = try await store.createFolder(at: rootNode, name: "Acme")
        let handle = try await store.createMeeting(in: await store.currentTree(), draft: draft("Kickoff"))

        var meeting = handle.meeting
        meeting.org = "Acme"
        try await store.updateMeeting(meeting)

        let after = try await store.openMeeting(id: meeting.id)
        XCTAssertEqual(
            after.folderURL.deletingLastPathComponent().standardizedFileURL.path,
            root.standardizedFileURL.path,
            "setting the org must not file the meeting"
        )
    }

    func testPersonEditDoesNotMoveOneToOne() async throws {
        let rootNode = await store.currentTree()
        _ = try await store.createFolder(at: rootNode, name: "Sam Lee")
        let handle = try await store.createMeeting(
            in: await store.currentTree(),
            draft: draft("1:1 catch-up", type: .oneOnOne)
        )

        var meeting = handle.meeting
        meeting.attendees = ["Sam Lee"]
        try await store.updateMeeting(meeting)

        let after = try await store.openMeeting(id: meeting.id)
        XCTAssertEqual(
            after.folderURL.deletingLastPathComponent().standardizedFileURL.path,
            root.standardizedFileURL.path,
            "adding the attendee must not file the meeting"
        )
    }

    func testRetitlingStillRenamesTheFolderInPlace() async throws {
        let handle = try await store.createMeeting(in: await store.currentTree(), draft: draft("Old name"))
        var meeting = handle.meeting
        meeting.title = "New name"
        try await store.updateMeeting(meeting)

        let after = try await store.openMeeting(id: meeting.id)
        XCTAssertTrue(after.folderURL.lastPathComponent.contains("New-name") || after.folderURL.lastPathComponent.lowercased().contains("new"),
                      "folder follows the title: \(after.folderURL.lastPathComponent)")
        XCTAssertEqual(after.folderURL.deletingLastPathComponent().standardizedFileURL.path, root.standardizedFileURL.path)
    }
}
