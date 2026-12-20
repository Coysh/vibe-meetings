import XCTest
@testable import VMSummarization

final class OpenAIModelFilterTests: XCTestCase {
    func testKeepsChatAndReasoningModels() {
        for id in ["gpt-5", "gpt-5-mini", "gpt-4o", "gpt-4o-mini", "gpt-4.1", "o1", "o3-mini", "o4-mini"] {
            XCTAssertTrue(OpenAIEngine.isChatModel(id), id)
        }
    }

    func testDropsModelsThatCantAnswerChat() {
        for id in ["whisper-1", "tts-1", "text-embedding-3-small", "dall-e-3", "omni-moderation-latest",
                   "gpt-4o-realtime-preview", "gpt-4o-audio-preview", "gpt-4o-transcribe", "gpt-image-1",
                   "gpt-4o-search-preview", "gpt-3.5-turbo-instruct", "babbage-002", "omni-something"] {
            XCTAssertFalse(OpenAIEngine.isChatModel(id), id)
        }
    }
}
