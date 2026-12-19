import Foundation
import os
import VMCore

public final class OllamaEngine: SummarizationEngine, @unchecked Sendable {
    public static let kind = "ollama"
    public let displayName = "Ollama (local)"

    private static let log = Logger(subsystem: "com.vibe.meetings", category: "Ollama")

    private let client: OllamaClient
    private let promptBundle: Bundle?

    /// Advertised context length per model, remembered once the server has answered.
    private let knownLimits = OSAllocatedUnfairLock(initialState: [String: Int]())

    public init(baseURL: URL = URL(string: "http://127.0.0.1:11434")!, promptBundle: Bundle? = nil) {
        self.client = OllamaClient(baseURL: baseURL)
        self.promptBundle = promptBundle
    }

    public func isAvailable() async -> EngineHealth {
        await client.version()
    }

    public func availableModels() async throws -> [SummarizationModelInfo] {
        let entries = try await client.listModels()
        return entries.map { e in
            SummarizationModelInfo(id: e.name, displayName: e.name, sizeBytes: e.size, contextLength: nil)
        }
    }

    // MARK: Context

    /// The request window for `modelId`: what the model supports, capped (see `OllamaContext`).
    private func window(for modelId: String) async -> Int {
        let cached = knownLimits.withLock { $0[modelId] }
        if let cached { return OllamaContext.window(modelLimit: cached) }

        let limit: Int?
        do {
            limit = OllamaContext.modelLimit(from: try await client.show(name: modelId).model_info)
        } catch {
            Self.log.notice("Couldn't read the context length of \(modelId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            limit = nil
        }
        if let limit { knownLimits.withLock { $0[modelId] = limit } }
        return OllamaContext.window(modelLimit: limit)
    }

    // MARK: Chat

    public func chat(
        messages: [ChatMessage],
        modelId: String,
        options: ChatOptions
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let window = await self.window(for: modelId)
                    let promptTokens = messages.reduce(0) { $0 + TokenEstimate.tokens($1.content) + 4 }
                    let numCtx = OllamaContext.numCtx(promptTokens: promptTokens, window: window)
                    if OllamaContext.exceeds(promptTokens: promptTokens, window: window) {
                        Self.log.notice("Prompt of about \(promptTokens) tokens doesn't fit \(modelId, privacy: .public)'s \(window)-token window; the start will be cut")
                    }

                    let req = OllamaChatRequest(
                        model: modelId,
                        messages: messages.map { .init(role: $0.role.rawValue, content: $0.content) },
                        stream: true,
                        format: options.json ? "json" : nil,
                        options: .init(temperature: options.temperature ?? 0.2, num_ctx: numCtx)
                    )
                    for try await chunk in self.client.streamChat(req) {
                        if let content = chunk.message?.content, !content.isEmpty {
                            continuation.yield(content)
                        }
                        if chunk.done { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Summaries

    public func summarize(
        transcript: [TranscriptSegment],
        meeting: Meeting,
        modelId: String,
        style: SummaryStyle,
        userNotes: String? = nil,
        customPrompt: String? = nil
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let speakerNames = Dictionary(
                        meeting.participants.map { ($0.id, $0.displayName) },
                        uniquingKeysWith: { first, _ in first }
                    )
                    let system = PromptLoader.systemPrompt(style: style, bundle: self.promptBundle, customPrompt: customPrompt)
                    let body = PromptLoader.renderTranscript(transcript, speakerNames: speakerNames, meeting: meeting, userNotes: userNotes)

                    let window = await self.window(for: modelId)
                    let promptTokens = TokenEstimate.tokens(system) + TokenEstimate.tokens(body)

                    var userMessage = body
                    if OllamaContext.exceeds(promptTokens: promptTokens, window: window) {
                        Self.log.notice("Long meeting (about \(promptTokens) tokens, window \(window)): condensing in parts")
                        userMessage = try await self.condensed(
                            transcript: transcript, speakerNames: speakerNames, meeting: meeting,
                            modelId: modelId, window: window, userNotes: userNotes
                        )
                    }

                    for try await chunk in self.chat(
                        messages: [.system(system), .user(userMessage)],
                        modelId: modelId,
                        options: ChatOptions(temperature: 0.2)
                    ) {
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// A transcript too long for the model's window, condensed part by part into notes that
    /// the summary is then written from. Each part is cut between segments, never mid-line.
    private func condensed(
        transcript: [TranscriptSegment],
        speakerNames: [String: String],
        meeting: Meeting,
        modelId: String,
        window: Int,
        userNotes: String?
    ) async throws -> String {
        // The prompt around each part: its instructions and the meeting info repeated on top.
        let overhead = TokenEstimate.tokens(PromptLoader.chunkNotesPrompt(part: 99, of: 99))
            + TokenEstimate.tokens(PromptLoader.renderMeetingInfo(meeting)) + 200
        let budget = OllamaContext.transcriptBudget(window: window, overheadTokens: overhead)
        let parts = TranscriptChunker.chunk(transcript, maxTokens: budget)

        var notes: [(range: String, notes: String)] = []
        for (i, part) in parts.enumerated() {
            try Task.checkCancellation()
            let body = PromptLoader.renderTranscript(part, speakerNames: speakerNames, meeting: meeting, userNotes: nil)
            let reply = try await ChatOutput.collect(self.chat(
                messages: [.system(PromptLoader.chunkNotesPrompt(part: i + 1, of: parts.count)), .user(body)],
                modelId: modelId,
                options: ChatOptions(temperature: 0.2)
            ))
            let range = "\((part.first?.start ?? 0).formattedTimestamp)–\((part.last?.end ?? 0).formattedTimestamp)"
            notes.append((range, reply))
        }
        return PromptLoader.renderCondensedNotes(meeting: meeting, parts: notes, userNotes: userNotes)
    }
}
