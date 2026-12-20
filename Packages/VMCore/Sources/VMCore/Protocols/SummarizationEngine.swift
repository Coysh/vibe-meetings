import Foundation

/// One turn of a conversation sent to a model.
public struct ChatMessage: Sendable, Hashable {
    public enum Role: String, Sendable, Hashable {
        case system, user, assistant
    }

    public let role: Role
    public let content: String

    public init(_ role: Role, _ content: String) {
        self.role = role
        self.content = content
    }

    public static func system(_ content: String) -> ChatMessage { .init(.system, content) }
    public static func user(_ content: String) -> ChatMessage { .init(.user, content) }
    public static func assistant(_ content: String) -> ChatMessage { .init(.assistant, content) }
}

/// Knobs for a single `chat` call.
public struct ChatOptions: Sendable, Hashable {
    /// Ask for one JSON object and nothing else. Engines with a JSON mode switch it on;
    /// the prompt should still describe the shape wanted (OpenAI requires the word "JSON" there).
    public var json: Bool
    /// Sampling temperature. Engines whose models only allow the default ignore it.
    public var temperature: Double?

    public init(json: Bool = false, temperature: Double? = nil) {
        self.json = json
        self.temperature = temperature
    }
}

public protocol SummarizationEngine: Sendable {
    static var kind: String { get }
    var displayName: String { get }

    func isAvailable() async -> EngineHealth
    func availableModels() async throws -> [SummarizationModelInfo]

    /// Sends a conversation and streams the reply text. This is the one primitive every
    /// engine implements; `summarize` is built on it, and so are filing, titles and chat.
    func chat(
        messages: [ChatMessage],
        modelId: String,
        options: ChatOptions
    ) -> AsyncThrowingStream<String, Error>

    /// Streams Markdown chunks. Caller appends to `summary.md` as they arrive.
    /// The stream finishes when the model emits its end-of-response token.
    /// `customPrompt` overrides the bundled system prompt when non-empty.
    func summarize(
        transcript: [TranscriptSegment],
        meeting: Meeting,
        modelId: String,
        style: SummaryStyle,
        userNotes: String?,
        customPrompt: String?
    ) -> AsyncThrowingStream<String, Error>
}

public enum SummarizationEngineError: Error, Sendable, Equatable, LocalizedError {
    case engineNotRunning
    case modelMissing(String)
    case requestFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .engineNotRunning: return "Summarization engine is not running"
        case .modelMissing(let name): return "Model not found: \(name)"
        case .requestFailed(let msg): return "Request failed: \(msg)"
        case .cancelled: return "Summarization was cancelled"
        }
    }
}
