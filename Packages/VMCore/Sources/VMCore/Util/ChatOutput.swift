import Foundation

/// Helpers for a model's streamed reply.
public enum ChatOutput {
    /// Waits for the whole reply and returns it as one string.
    public static func collect(_ stream: AsyncThrowingStream<String, Error>) async throws -> String {
        var text = ""
        for try await chunk in stream { text += chunk }
        return text
    }
}
