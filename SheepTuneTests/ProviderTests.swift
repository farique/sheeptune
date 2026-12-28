import Foundation
import Testing

@testable import SheepTune

struct TranscriptionProviderTests {
    private let samples: [Float] = Array(repeating: 0.1, count: 1_600)

    @Test func openAIReturnsTheTranscribedText() async throws {
        StubURLProtocol.set(json: #"{"text": "  Hello from OpenAI.  "}"#)
        defer { StubURLProtocol.reset() }

        let provider = OpenAITranscriptionProvider(
            model: "gpt-4o-transcribe",
            apiKey: "sk-test",
            session: StubURLProtocol.makeSession()
        )
        let text = try await provider.transcribe(
            TranscriptionRequest(samples: samples, language: "en", vocabulary: ["SheepTune"])
        )

        #expect(text == "Hello from OpenAI.")
    }

    @Test func openAISendsMultipartWithTheModelAndVocabulary() async throws {
        StubURLProtocol.set(json: #"{"text": "hi"}"#)
        defer { StubURLProtocol.reset() }

        let provider = OpenAITranscriptionProvider(
            model: "whisper-1",
            apiKey: "sk-test",
            session: StubURLProtocol.makeSession()
        )
        _ = try await provider.transcribe(
            TranscriptionRequest(samples: samples, language: "pt", vocabulary: ["SheepTune"])
        )

        let request = try #require(StubURLProtocol.capturedRequest)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/audio/transcriptions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)

        let body = try #require(StubURLProtocol.capturedBody)
        let text = String(decoding: body, as: UTF8.self)
        #expect(text.contains("name=\"model\""))
        #expect(text.contains("whisper-1"))
        #expect(text.contains("name=\"language\""))
        #expect(text.contains("pt"))
        #expect(text.contains("name=\"prompt\""))
        #expect(text.contains("SheepTune"))
        #expect(text.contains("filename=\"audio.wav\""))
        #expect(text.contains("RIFF"))
    }

    @Test func openAISurfacesTheServerErrorMessage() async {
        StubURLProtocol.set(statusCode: 401, json: #"{"error": {"message": "Incorrect API key"}}"#)
        defer { StubURLProtocol.reset() }

        let provider = OpenAITranscriptionProvider(
            model: "whisper-1",
            apiKey: "sk-bad",
            session: StubURLProtocol.makeSession()
        )

        await #expect(throws: TranscriptionError.self) {
            _ = try await provider.transcribe(
                TranscriptionRequest(samples: samples, language: nil, vocabulary: [])
            )
        }
    }

    @Test func missingKeyFailsBeforeAnyRequest() async {
        let provider = OpenAITranscriptionProvider(model: "whisper-1", apiKey: nil)

        await #expect(throws: TranscriptionError.self) {
            _ = try await provider.transcribe(
                TranscriptionRequest(samples: samples, language: nil, vocabulary: [])
            )
        }
    }

    @Test func deepgramJoinsChannelTranscripts() async throws {
        StubURLProtocol.set(json: #"""
        {"results": {"channels": [{"alternatives": [{"transcript": "Hello from Deepgram."}]}]}}
        """#)
        defer { StubURLProtocol.reset() }

        let provider = DeepgramProvider(
            model: "nova-3",
            apiKey: "dg-test",
            session: StubURLProtocol.makeSession()
        )
        let text = try await provider.transcribe(
            TranscriptionRequest(samples: samples, language: nil, vocabulary: ["SheepTune"])
        )

        #expect(text == "Hello from Deepgram.")

        let request = try #require(StubURLProtocol.capturedRequest)
        let query = try #require(request.url?.query)
        #expect(query.contains("model=nova-3"))
        #expect(query.contains("smart_format=true"))
        // No explicit language means Deepgram should detect it.
        #expect(query.contains("detect_language=true"))
        #expect(query.contains("keyterm=SheepTune"))
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Token dg-test")
    }

    @Test func deepgramPinsTheLanguageWhenTheUserPickedOne() async throws {
        StubURLProtocol.set(json: #"{"results": {"channels": [{"alternatives": [{"transcript": "hi"}]}]}}"#)
        defer { StubURLProtocol.reset() }

        let provider = DeepgramProvider(model: "nova-3", apiKey: "dg-test", session: StubURLProtocol.makeSession())
        _ = try await provider.transcribe(TranscriptionRequest(samples: samples, language: "de", vocabulary: []))

        let query = try #require(StubURLProtocol.capturedRequest?.query)
        #expect(query.contains("language=de"))
        #expect(!query.contains("detect_language"))
    }

    @Test func emptyTranscriptIsTreatedAsAFailure() async {
        StubURLProtocol.set(json: #"{"text": "   "}"#)
        defer { StubURLProtocol.reset() }

        let provider = OpenAITranscriptionProvider(model: "whisper-1", apiKey: "sk-test", session: StubURLProtocol.makeSession())

        await #expect(throws: TranscriptionError.self) {
            _ = try await provider.transcribe(TranscriptionRequest(samples: samples, language: nil, vocabulary: []))
        }
    }
}

struct PolisherTests {
    private let request = PolishRequest(
        rawText: "um so like send it friday no monday",
        tone: .casual,
        appName: "Slack",
        vocabulary: []
    )

    @Test func openAIReadsTheFirstChoice() async throws {
        StubURLProtocol.set(json: #"{"choices": [{"message": {"content": "Send it Monday."}}]}"#)
        defer { StubURLProtocol.reset() }

        let polisher = OpenAIPolisher(model: "gpt-4o-mini", apiKey: "sk-test", session: StubURLProtocol.makeSession())
        #expect(try await polisher.polish(request) == "Send it Monday.")
    }

    @Test func openAISendsSystemAndUserMessagesAtZeroTemperature() async throws {
        StubURLProtocol.set(json: #"{"choices": [{"message": {"content": "ok"}}]}"#)
        defer { StubURLProtocol.reset() }

        let polisher = OpenAIPolisher(model: "gpt-4o-mini", apiKey: "sk-test", session: StubURLProtocol.makeSession())
        _ = try await polisher.polish(request)

        let body = try #require(StubURLProtocol.capturedBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "gpt-4o-mini")
        #expect(json["temperature"] as? Int == 0)

        let messages = try #require(json["messages"] as? [[String: String]])
        #expect(messages.count == 2)
        #expect(messages[0]["role"] == "system")
        #expect(messages[0]["content"]?.contains("Tone: casual message.") == true)
        #expect(messages[1]["role"] == "user")
        #expect(messages[1]["content"] == request.rawText)
    }

    @Test func anthropicConcatenatesTextBlocksAndSkipsOthers() async throws {
        StubURLProtocol.set(json: #"""
        {"content": [{"type": "thinking", "text": "ignored"}, {"type": "text", "text": "Send it "}, {"type": "text", "text": "Monday."}]}
        """#)
        defer { StubURLProtocol.reset() }

        let polisher = AnthropicPolisher(
            model: "claude-3-5-haiku-latest",
            apiKey: "sk-ant",
            session: StubURLProtocol.makeSession()
        )
        #expect(try await polisher.polish(request) == "Send it Monday.")
    }

    @Test func anthropicSendsTheVersionHeaderAndSystemPrompt() async throws {
        StubURLProtocol.set(json: #"{"content": [{"type": "text", "text": "ok"}]}"#)
        defer { StubURLProtocol.reset() }

        let polisher = AnthropicPolisher(model: "claude-3-5-haiku-latest", apiKey: "sk-ant", session: StubURLProtocol.makeSession())
        _ = try await polisher.polish(request)

        let urlRequest = try #require(StubURLProtocol.capturedRequest)
        #expect(urlRequest.value(forHTTPHeaderField: "x-api-key") == "sk-ant")
        #expect(urlRequest.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")

        let body = try #require(StubURLProtocol.capturedBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect((json["system"] as? String)?.contains("Never answer") == true)
        #expect((json["max_tokens"] as? Int ?? 0) >= 512)
    }

    @Test func missingKeyFailsBeforeAnyRequest() async {
        let polisher = OpenAIPolisher(model: "gpt-4o-mini", apiKey: nil)

        await #expect(throws: PolishError.self) {
            _ = try await polisher.polish(request)
        }
    }
}

extension URLRequest {
    fileprivate var query: String? { url?.query }
}
