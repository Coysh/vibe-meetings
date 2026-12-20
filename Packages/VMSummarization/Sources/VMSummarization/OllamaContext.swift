import Foundation

/// Sizing of Ollama's context window.
///
/// Ollama silently cuts a prompt that doesn't fit `num_ctx` (and its default is only a few
/// thousand tokens), so a long meeting used to be summarised from just its tail. Every
/// request now sets `num_ctx` explicitly, and a transcript that can't fit the model at all
/// is condensed in parts first (see `OllamaEngine.summarize`).
enum OllamaContext {
    /// Never ask for less than this (when the model allows it).
    static let floor = 8_192
    /// Never ask for more than this: a model may advertise 256k tokens, but a context that
    /// size makes the server allocate gigabytes for one summary.
    static let ceiling = 32_768
    /// Assumed when the server won't say what the model supports.
    static let unknownModelLimit = 16_384
    /// Room left for the reply.
    static let replyReserve = 3_000

    /// The context the model advertises, from `/api/show`'s `model_info` (key `<arch>.context_length`).
    static func modelLimit(from modelInfo: [String: AnyCodable]?) -> Int? {
        guard let modelInfo else { return nil }
        for (key, value) in modelInfo where key.hasSuffix(".context_length") {
            if let n = value.value as? Int, n > 0 { return n }
        }
        return nil
    }

    /// The most tokens a single request may use (prompt and reply together).
    static func window(modelLimit: Int?) -> Int {
        min(modelLimit ?? unknownModelLimit, ceiling)
    }

    /// The `num_ctx` to send for a prompt of this size.
    static func numCtx(promptTokens: Int, window: Int) -> Int {
        min(window, max(floor, promptTokens + replyReserve))
    }

    /// True when the prompt and a reply can't both fit the window.
    static func exceeds(promptTokens: Int, window: Int) -> Bool {
        promptTokens + replyReserve > window
    }

    /// Tokens available for transcript text in one condensing step, after the prompt around it.
    static func transcriptBudget(window: Int, overheadTokens: Int) -> Int {
        max(1_000, window - replyReserve - overheadTokens)
    }
}
