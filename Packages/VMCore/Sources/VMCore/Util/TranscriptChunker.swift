import Foundation

/// A rough token count, deliberately on the high side so a prompt that "fits" really does.
/// English runs near 4 characters a token; names, numbers and other languages run lower.
public enum TokenEstimate {
    public static func tokens(_ text: String) -> Int {
        (text.utf8.count + 2) / 3
    }
}

/// Splits a transcript into consecutive parts that each fit a token budget, cutting only
/// between segments so no line is split mid-sentence.
public enum TranscriptChunker {
    /// Per segment: the speaker/timestamp line it's rendered with.
    static let perSegmentOverhead = 12

    public static func tokens(for segment: TranscriptSegment) -> Int {
        TokenEstimate.tokens(segment.text) + perSegmentOverhead
    }

    public static func tokens(for segments: [TranscriptSegment]) -> Int {
        segments.reduce(0) { $0 + tokens(for: $1) }
    }

    /// Consecutive parts of at most `maxTokens` each. One segment longer than the budget
    /// still gets a part of its own rather than being dropped or cut.
    public static func chunk(_ segments: [TranscriptSegment], maxTokens: Int) -> [[TranscriptSegment]] {
        let budget = max(maxTokens, 1)
        var parts: [[TranscriptSegment]] = []
        var current: [TranscriptSegment] = []
        var used = 0
        for segment in segments {
            let cost = tokens(for: segment)
            if !current.isEmpty, used + cost > budget {
                parts.append(current)
                current = []
                used = 0
            }
            current.append(segment)
            used += cost
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }
}
