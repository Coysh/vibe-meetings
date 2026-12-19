import Foundation

struct OpenAIChatRequest: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }
    struct ResponseFormat: Encodable {
        let type: String
    }
    let model: String
    let messages: [Message]
    let stream: Bool
    let temperature: Double?
    /// `{"type": "json_object"}` switches on JSON mode.
    let response_format: ResponseFormat?
}

struct OpenAIChatStreamChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable {
            let content: String?
        }
        let delta: Delta
        let finish_reason: String?
    }
    let choices: [Choice]?
}

struct OpenAIModelsResponse: Decodable {
    struct Model: Decodable {
        let id: String
        let owned_by: String?
    }
    let data: [Model]
}
