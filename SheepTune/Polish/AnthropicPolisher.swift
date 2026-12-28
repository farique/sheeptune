import Foundation

/// Cleanup via Anthropic's messages endpoint.
struct AnthropicPolisher: TextPolisher {
    let model: String
    let apiKey: String?
    /// Injectable for tests.
    var session: URLSession = .sheepTune

    var modelLabel: String { "anthropic/\(model)" }

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    private static let apiVersion = "2023-06-01"

    func polish(_ request: PolishRequest) async throws -> String {
        guard let apiKey, !apiKey.isEmpty else {
            throw PolishError.missingAPIKey(KeychainAccount.anthropic.displayName)
        }

        // Generous headroom over the input; dictation output is never longer
        // than the input by much.
        let maxTokens = min(8192, max(512, request.rawText.count / 2))

        let body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "temperature": 0,
            "system": PolishPrompt.system(for: request),
            "messages": [
                ["role": "user", "content": PolishPrompt.user(for: request)],
            ],
        ]

        var urlRequest = URLRequest(url: Self.endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        urlRequest.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse else { throw PolishError.invalidResponse }
        guard http.isSuccess else {
            throw PolishError.http(status: http.statusCode, body: AnthropicErrorBody.message(from: data))
        }

        struct Payload: Decodable {
            struct Block: Decodable {
                let type: String
                let text: String?
            }
            let content: [Block]
        }

        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            throw PolishError.invalidResponse
        }
        let text = payload.content
            .filter { $0.type == "text" }
            .compactMap(\.text)
            .joined()

        return text.strippingModelWrapping()
    }
}

enum AnthropicErrorBody {
    static func message(from data: Data) -> String {
        struct Envelope: Decodable {
            struct Detail: Decodable { let message: String? }
            let error: Detail?
        }
        if let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
           let message = envelope.error?.message {
            return message
        }
        return String(data: data.prefix(300), encoding: .utf8) ?? ""
    }
}
