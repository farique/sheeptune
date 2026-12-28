import Foundation

/// Transcribes via Deepgram's pre-recorded endpoint, posting the WAV directly.
struct DeepgramProvider: TranscriptionProvider {
    let engineLabel = "deepgram"
    let model: String
    let apiKey: String?
    /// Injectable for tests.
    var session: URLSession = .sheepTune

    func transcribe(_ request: TranscriptionRequest) async throws -> String {
        guard let apiKey, !apiKey.isEmpty else {
            throw TranscriptionError.missingAPIKey(KeychainAccount.deepgram.displayName)
        }

        var components = URLComponents(string: "https://api.deepgram.com/v1/listen")!
        var query: [URLQueryItem] = [
            URLQueryItem(name: "model", value: model),
            URLQueryItem(name: "smart_format", value: "true"),
            URLQueryItem(name: "punctuate", value: "true"),
        ]
        if let language = request.language {
            query.append(URLQueryItem(name: "language", value: language))
        } else {
            query.append(URLQueryItem(name: "detect_language", value: "true"))
        }
        for term in request.vocabulary.prefix(50) {
            query.append(URLQueryItem(name: "keyterm", value: term))
        }
        components.queryItems = query

        guard let url = components.url else { throw TranscriptionError.invalidResponse }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = WavEncoder.encode(samples: request.samples)

        let (data, response) = try await session.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse else { throw TranscriptionError.invalidResponse }
        guard http.isSuccess else {
            let body = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw TranscriptionError.http(status: http.statusCode, body: body)
        }

        struct Payload: Decodable {
            struct Results: Decodable {
                struct Channel: Decodable {
                    struct Alternative: Decodable { let transcript: String }
                    let alternatives: [Alternative]
                }
                let channels: [Channel]
            }
            let results: Results
        }

        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            throw TranscriptionError.invalidResponse
        }
        let text = payload.results.channels
            .compactMap { $0.alternatives.first?.transcript }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw TranscriptionError.emptyResult }
        return text
    }
}
