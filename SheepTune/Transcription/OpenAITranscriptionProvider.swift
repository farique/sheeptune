import Foundation

/// Transcribes via `POST /v1/audio/transcriptions`.
struct OpenAITranscriptionProvider: TranscriptionProvider {
    let engineLabel = "openai"
    let model: String
    let apiKey: String?
    /// Injectable for tests.
    var session: URLSession = .sheepTune

    private static let endpoint = URL(string: "https://api.openai.com/v1/audio/transcriptions")!

    func transcribe(_ request: TranscriptionRequest) async throws -> String {
        guard let apiKey, !apiKey.isEmpty else {
            throw TranscriptionError.missingAPIKey(KeychainAccount.openAI.displayName)
        }

        let audio = WavEncoder.encode(samples: request.samples)
        var fields: [String: String] = ["model": model, "response_format": "json"]
        if let language = request.language {
            fields["language"] = language
        }
        if !request.vocabulary.isEmpty {
            // The prompt field biases the decoder toward these spellings.
            fields["prompt"] = request.vocabulary.joined(separator: ", ")
        }

        let body = MultipartBody(fields: fields, fileField: "file", fileName: "audio.wav", mimeType: "audio/wav", fileData: audio)

        var urlRequest = URLRequest(url: Self.endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = body.data

        let (data, response) = try await session.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse else { throw TranscriptionError.invalidResponse }
        guard http.isSuccess else {
            throw TranscriptionError.http(status: http.statusCode, body: OpenAIErrorBody.message(from: data))
        }

        struct Payload: Decodable { let text: String }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            throw TranscriptionError.invalidResponse
        }
        let text = payload.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw TranscriptionError.emptyResult }
        return text
    }
}

/// Minimal `multipart/form-data` builder.
struct MultipartBody {
    let boundary = "SheepTune-\(UUID().uuidString)"
    private(set) var data = Data()

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    init(fields: [String: String], fileField: String, fileName: String, mimeType: String, fileData: Data) {
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            append("\(value)\r\n")
        }
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(fileName)\"\r\n")
        append("Content-Type: \(mimeType)\r\n\r\n")
        data.append(fileData)
        append("\r\n--\(boundary)--\r\n")
    }

    private mutating func append(_ string: String) {
        data.append(Data(string.utf8))
    }
}

/// Both OpenAI endpoints we call share this error envelope.
enum OpenAIErrorBody {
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
