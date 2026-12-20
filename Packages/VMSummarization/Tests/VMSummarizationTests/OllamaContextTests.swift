import XCTest
@testable import VMSummarization

final class OllamaContextTests: XCTestCase {
    func testReadsContextLengthFromModelInfoWhateverTheArchitecture() throws {
        let json = #"{"general.architecture":"qwen3","qwen3.context_length":262144,"qwen3.block_count":36}"#
        let info = try JSONDecoder().decode([String: AnyCodable].self, from: Data(json.utf8))
        XCTAssertEqual(OllamaContext.modelLimit(from: info), 262144)
        XCTAssertNil(OllamaContext.modelLimit(from: nil))
        XCTAssertNil(OllamaContext.modelLimit(from: [:]))
    }

    func testWindowIsCappedAndHasAFallback() {
        XCTAssertEqual(OllamaContext.window(modelLimit: 262_144), OllamaContext.ceiling)
        XCTAssertEqual(OllamaContext.window(modelLimit: 4_096), 4_096, "a small model keeps its own limit")
        XCTAssertEqual(OllamaContext.window(modelLimit: nil), OllamaContext.unknownModelLimit)
    }

    func testNumCtxGrowsWithThePromptWithinTheWindow() {
        let window = 32_768
        XCTAssertEqual(OllamaContext.numCtx(promptTokens: 500, window: window), 8_192, "never below the floor")
        XCTAssertEqual(OllamaContext.numCtx(promptTokens: 12_000, window: window), 15_000)
        XCTAssertEqual(OllamaContext.numCtx(promptTokens: 40_000, window: window), window, "never above the window")
        XCTAssertEqual(OllamaContext.numCtx(promptTokens: 500, window: 4_096), 4_096, "a small model isn't asked for more")
    }

    func testExceedsLeavesRoomForTheReply() {
        XCTAssertFalse(OllamaContext.exceeds(promptTokens: 29_000, window: 32_768))
        XCTAssertTrue(OllamaContext.exceeds(promptTokens: 30_000, window: 32_768))
    }

    func testTranscriptBudgetNeverCollapses() {
        XCTAssertEqual(OllamaContext.transcriptBudget(window: 32_768, overheadTokens: 800), 32_768 - 3_000 - 800)
        XCTAssertEqual(OllamaContext.transcriptBudget(window: 2_000, overheadTokens: 5_000), 1_000)
    }
}
