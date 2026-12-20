import XCTest
import VMCore
@testable import VMStorage

final class ChatRetrievalTests: XCTestCase {
    func testKeywordsKeepTheContentWords() {
        XCTAssertEqual(ChatRetrieval.keywords(from: "What did we decide about the Acme budget last week?"), "decide acme budget")
        XCTAssertEqual(ChatRetrieval.keywords(from: "Who is responsible for Q3 hiring?"), "responsible q3 hiring")
        XCTAssertEqual(ChatRetrieval.keywords(from: "budget budget BUDGET"), "budget", "repeats collapse")
        XCTAssertEqual(ChatRetrieval.keywords(from: "what is it?"), "", "nothing left to search on")
    }

    func testKeywordsAreCapped() {
        let q = (1...30).map { "word\($0)x" }.joined(separator: " ")
        XCTAssertEqual(ChatRetrieval.keywords(from: q, limit: 5).split(separator: " ").count, 5)
    }

    func testRecentMeetingsAreFavouredButRelevanceStillWins() {
        let now = Date()
        func hit(_ days: Double, _ score: Double) -> SearchHit {
            SearchHit(meetingID: UUID(), startedAt: now.addingTimeInterval(-days * 86_400), score: score,
                      bestKind: .summary, snippets: [], transcriptMatches: 0)
        }
        let oldStrong = hit(400, 10), recentWeak = hit(2, 6), recentSame = hit(3, 10), oldSame = hit(500, 10)
        let ranked = ChatRetrieval.favouringRecent([oldStrong, recentWeak, oldSame, recentSame], now: now)
        XCTAssertEqual(ranked.first?.meetingID, recentSame.meetingID, "same strength: the recent one first")
        XCTAssertEqual(ranked.last?.meetingID, recentWeak.meetingID, "a much weaker match stays last even if recent")
    }

    func testHighlightMarkersAreStripped() {
        let marked = "the \(SearchSnippet.highlightStart)budget\(SearchSnippet.highlightEnd) is over"
        XCTAssertEqual(ChatRetrieval.plain(marked), "the budget is over")
    }
}
