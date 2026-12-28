import Foundation

struct TranscriptionRequest: Sendable {
    /// 16 kHz mono float samples.
    var samples: [Float]
    /// `nil` asks the engine to detect the language.
    var language: String?
    /// Terms from the personal dictionary, used as a decoding hint where the
    /// engine supports one.
    var vocabulary: [String]
}

protocol TranscriptionProvider: Sendable {
    var engineLabel: String { get }
    func transcribe(_ request: TranscriptionRequest) async throws -> String
}

enum TranscriptionError: LocalizedError {
    case missingAPIKey(String)
    case emptyResult
    case http(status: Int, body: String)
    case invalidResponse
    case modelNotReady

    var errorDescription: String? {
        switch self {
        case let .missingAPIKey(name):
            "Add your \(name) in SheepTune settings first."
        case .emptyResult:
            "Nothing was transcribed."
        case let .http(status, body):
            "Transcription failed (HTTP \(status)). \(body)"
        case .invalidResponse:
            "The transcription service returned something unexpected."
        case .modelNotReady:
            "The on-device model is still loading."
        }
    }
}

extension URLSession {
    /// Shared configuration for the cloud calls: no caching of audio or text,
    /// and a timeout short enough that a stalled request does not hang a
    /// dictation forever.
    static let sheepTune: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()
}

extension HTTPURLResponse {
    var isSuccess: Bool { (200 ..< 300).contains(statusCode) }
}
