import Foundation

/// Turning a question typed to the chat into a search, and ordering what comes back.
public enum ChatRetrieval {
    /// The content words of a question, as a search for "any of these": "What did we decide about the
    /// Acme budget last week?" becomes "decide acme budget".
    public static func keywords(from question: String, limit: Int = 12) -> String {
        var seen = Set<String>()
        var out: [String] = []
        let words = question.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
        for word in words where isContentWord(word) && seen.insert(word).inserted {
            out.append(word)
            if out.count == limit { break }
        }
        return out.joined(separator: " ")
    }

    /// A search over every meeting for the words of a question.
    public static func query(for question: String, filters: SearchFilters = SearchFilters()) -> SearchQuery {
        SearchQuery(text: keywords(from: question), filters: filters, sort: .relevance, matchAny: true)
    }

    /// Relevance first, with a lean towards recent meetings: a month-old match counts about 15% more
    /// than a year-old one of the same strength.
    public static func favouringRecent(_ hits: [SearchHit], now: Date = .now) -> [SearchHit] {
        func adjusted(_ hit: SearchHit) -> Double {
            let days = max(0, now.timeIntervalSince(hit.startedAt) / 86_400)
            return hit.score * (1 + 0.3 * exp(-days / 120))
        }
        return hits.sorted { adjusted($0) != adjusted($1) ? adjusted($0) > adjusted($1) : $0.startedAt > $1.startedAt }
    }

    /// Search highlights are marked with private-use characters; the model shouldn't see them.
    public static func plain(_ snippet: String) -> String {
        snippet.filter { $0 != SearchSnippet.highlightStart && $0 != SearchSnippet.highlightEnd }
    }

    private static func isContentWord(_ w: String) -> Bool {
        guard w.count >= 3 || (w.count == 2 && w.contains(where: \.isNumber)) else { return false }
        return !stopWords.contains(w)
    }

    private static let stopWords: Set<String> = [
        "the", "and", "for", "are", "was", "were", "has", "have", "had", "did", "does", "can", "could", "would", "should",
        "will", "shall", "may", "might", "what", "when", "where", "who", "whom", "whose", "why", "how", "which", "that",
        "this", "these", "those", "with", "from", "about", "into", "over", "under", "than", "then", "there", "their", "them",
        "they", "she", "her", "his", "him", "its", "our", "ours", "you", "your", "yours", "mine", "any", "all", "some", "most",
        "much", "many", "more", "also", "just", "not", "but", "out", "off", "too", "very", "been", "being", "get", "got",
        "give", "tell", "show", "say", "said", "talk", "talked", "discuss", "discussed", "mention", "mentioned", "last",
        "week", "month", "year", "today", "yesterday", "ago", "meeting", "meetings", "call", "calls", "please", "need",
        "know", "want", "find", "list", "summary", "summarise", "summarize", "recent", "latest", "again", "still", "ever",
    ]
}
