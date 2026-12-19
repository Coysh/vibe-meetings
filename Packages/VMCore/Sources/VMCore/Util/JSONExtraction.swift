import Foundation

public enum JSONExtractionError: Error, LocalizedError, Equatable {
    case noObject

    public var errorDescription: String? {
        "The model's reply didn't contain a JSON object."
    }
}

/// Pulls a JSON object out of a model's reply. Models wrap JSON in ```json fences, add a
/// sentence before it, or (reasoning models) think out loud in `<think>` tags first, so a
/// plain `JSONDecoder` call on the raw reply fails more often than it should.
public enum JSONExtraction {
    /// The first complete top-level `{ … }` in `text`, or nil if there isn't one.
    public static func extractObject(from text: String) -> String? {
        let cleaned = strippingThinking(text)
        let chars = Array(cleaned)
        var searchFrom = 0
        while let start = chars[searchFrom...].firstIndex(of: "{") {
            if let end = matchingBrace(in: chars, from: start) {
                return String(chars[start...end])
            }
            searchFrom = start + 1
        }
        return nil
    }

    public static func decode<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        guard let object = extractObject(from: text) else { throw JSONExtractionError.noObject }
        return try JSONDecoder().decode(type, from: Data(object.utf8))
    }

    /// Removes `<think>…</think>` blocks (and an unterminated one at the start), which can hold braces.
    static func strippingThinking(_ text: String) -> String {
        var result = text
        while let open = result.range(of: "<think>") {
            if let close = result.range(of: "</think>", range: open.upperBound..<result.endIndex) {
                result.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                result.removeSubrange(open.lowerBound..<result.endIndex)
            }
        }
        return result
    }

    /// Index of the `}` that closes the `{` at `start`, honouring strings and escapes.
    private static func matchingBrace(in chars: [Character], from start: Int) -> Int? {
        var depth = 0
        var inString = false
        var escaped = false
        var i = start
        while i < chars.count {
            let c = chars[i]
            if inString {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { inString = false }
            } else {
                switch c {
                case "\"": inString = true
                case "{": depth += 1
                case "}":
                    depth -= 1
                    if depth == 0 { return i }
                default: break
                }
            }
            i += 1
        }
        return nil
    }
}
