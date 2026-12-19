import XCTest
@testable import VMCore

final class JSONExtractionTests: XCTestCase {
    private struct Suggestion: Decodable, Equatable {
        let folder: String
        let confidence: Double
    }

    func testBareObject() throws {
        let s = try JSONExtraction.decode(Suggestion.self, from: #"{"folder":"Acme","confidence":0.9}"#)
        XCTAssertEqual(s, Suggestion(folder: "Acme", confidence: 0.9))
    }

    func testCodeFenceAndPreamble() throws {
        let reply = """
        Sure! Here is the result:
        ```json
        {"folder": "Acme", "confidence": 0.5}
        ```
        Let me know if you need anything else.
        """
        XCTAssertEqual(try JSONExtraction.decode(Suggestion.self, from: reply), Suggestion(folder: "Acme", confidence: 0.5))
    }

    func testBracesInsideStringsDoNotConfuseTheMatcher() throws {
        let reply = #"{"folder":"A } weird { name \" quote","confidence":1}"#
        XCTAssertEqual(try JSONExtraction.decode(Suggestion.self, from: reply).folder, #"A } weird { name " quote"#)
    }

    func testThinkingBlocksAreIgnored() throws {
        let reply = """
        <think>maybe {"folder": "Wrong", "confidence": 0.1} is the answer? hmm {</think>
        {"folder": "Right", "confidence": 0.8}
        """
        XCTAssertEqual(try JSONExtraction.decode(Suggestion.self, from: reply).folder, "Right")
    }

    func testUnterminatedThinkingHidesEverythingAfterIt() {
        XCTAssertNil(JSONExtraction.extractObject(from: #"<think>still going {"a":1}"#))
    }

    func testNestedObjectsComeBackWhole() {
        XCTAssertEqual(JSONExtraction.extractObject(from: #"x {"a":{"b":1},"c":[{"d":2}]} y"#), #"{"a":{"b":1},"c":[{"d":2}]}"#)
    }

    func testSkipsAnUnbalancedBraceBeforeTheRealObject() {
        XCTAssertEqual(JSONExtraction.extractObject(from: #"oops { then {"a":1}"#), #"{"a":1}"#)
    }

    func testNoObjectThrows() {
        XCTAssertThrowsError(try JSONExtraction.decode(Suggestion.self, from: "I couldn't decide.")) {
            XCTAssertEqual($0 as? JSONExtractionError, .noObject)
        }
        XCTAssertNil(JSONExtraction.extractObject(from: ""))
    }
}
