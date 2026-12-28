import Foundation

/// Cleanup via OpenAI's chat completions endpoint.
struct OpenAIPolisher: TextPolisher {
    let model: String
    let apiKey: String?
    /// Injectable for tests.
    var session: URLSession = .sheepTune

    var modelLabel: String { "openai/\(model)" }

    private static let endpoint = URL(string: "https://api.openai.com/v1/chat/completions")!

    func polish(_ request: PolishRequest) async throws -> String {
        guard let apiKey, !apiKey.isEmpty else {
            throw PolishError.missingAPIKey(KeychainAccount.openAI.displayName)
        }

        let body: [String: Any] = [
            "model": model,
            "temperature": 0,
            "messages": [
                ["role": "system", "content": PolishPrompt.system(for: request)],
                ["role": "user", "content": PolishPrompt.user(for: request)],
            ],
        ]

        var urlRequest = URLRequest(url: Self.endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse else { throw PolishError.invalidResponse }
        guard http.isSuccess else {
            throw PolishError.http(status: http.statusCode, body: OpenAIErrorBody.message(from: data))
        }

        struct Payload: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
            }
            let choices: [Choice]
        }

        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let content = payload.choices.first?.message.content
        else { throw PolishError.invalidResponse }

        return content.strippingModelWrapping()
    }
}
