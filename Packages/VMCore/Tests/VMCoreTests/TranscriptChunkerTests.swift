import XCTest
@testable import VMCore

final class TranscriptChunkerTests: XCTestCase {
    private func seg(_ i: Int, words: Int) -> TranscriptSegment {
        TranscriptSegment(
            speakerId: i % 2 == 0 ? "you" : "others",
            channel: i % 2 == 0 ? .mic : .system,
            start: Double(i) * 10, end: Double(i) * 10 + 9,
            text: Array(repeating: "word", count: words).joined(separator: " ")
        )
    }

    func testEverythingFitsInOnePart() {
        let segments = (0..<5).map { seg($0, words: 10) }
        let parts = TranscriptChunker.chunk(segments, maxTokens: 10_000)
        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts[0].count, 5)
    }

    func testSplitsBetweenSegmentsInOrderWithNothingLostOrRepeated() {
        let segments = (0..<40).map { seg($0, words: 30) }
        let budget = TranscriptChunker.tokens(for: segments[0]) * 6
        let parts = TranscriptChunker.chunk(segments, maxTokens: budget)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(parts.flatMap { $0 }.map(\.id), segments.map(\.id))
        for part in parts { XCTAssertLessThanOrEqual(TranscriptChunker.tokens(for: part), budget) }
    }

    func testAnOversizedSegmentGetsAPartOfItsOwn() {
        let small = seg(0, words: 5)
        let huge = seg(1, words: 3000)
        let parts = TranscriptChunker.chunk([small, huge, seg(2, words: 5)], maxTokens: 200)
        XCTAssertEqual(parts.map(\.count), [1, 1, 1])
        XCTAssertEqual(parts[1][0].id, huge.id)
    }

    func testEmptyTranscriptAndTinyBudget() {
        XCTAssertTrue(TranscriptChunker.chunk([], maxTokens: 100).isEmpty)
        XCTAssertEqual(TranscriptChunker.chunk([seg(0, words: 3), seg(1, words: 3)], maxTokens: 0).count, 2)
    }

    func testEstimateErrsOnTheHighSide() {
        // 4 chars/token is typical English; the estimate must not undercount that.
        let text = String(repeating: "abcd ", count: 400)   // 2000 chars ≈ 500 real tokens
        XCTAssertGreaterThanOrEqual(TokenEstimate.tokens(text), 500)
    }
}
