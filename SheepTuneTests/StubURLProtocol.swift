import Foundation

/// Serves canned responses to the provider tests so no network is touched.
///
/// `nonisolated` because `URLProtocol`'s overrides are called from the loading
/// system's own threads; the shared state below is guarded by a lock instead.
nonisolated final class StubURLProtocol: URLProtocol {
    struct Stub {
        var statusCode: Int
        var body: Data
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var stub: Stub?
    private nonisolated(unsafe) static var lastRequestBody: Data?
    private nonisolated(unsafe) static var lastRequest: URLRequest?

    static func set(statusCode: Int = 200, json: String) {
        lock.withLock {
            stub = Stub(statusCode: statusCode, body: Data(json.utf8))
            lastRequestBody = nil
            lastRequest = nil
        }
    }

    static func reset() {
        lock.withLock {
            stub = nil
            lastRequestBody = nil
            lastRequest = nil
        }
    }

    static var capturedRequest: URLRequest? {
        lock.withLock { lastRequest }
    }

    static var capturedBody: Data? {
        lock.withLock { lastRequestBody }
    }

    /// A session wired to this protocol. `URLSessionConfiguration` only honours
    /// `protocolClasses` on a non-shared configuration.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // `httpBody` is stripped by the loading system, so read the stream when
        // the body was set from `Data`.
        let body = request.httpBody ?? request.httpBodyStream.flatMap(Self.readAll)
        Self.lock.withLock {
            Self.lastRequest = request
            Self.lastRequestBody = body
        }

        let stub = Self.lock.withLock { Self.stub } ?? Stub(statusCode: 200, body: Data("{}".utf8))
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.invalid")!,
            statusCode: stub.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func readAll(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        let size = 4096
        var buffer = [UInt8](repeating: 0, count: size)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: size)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
