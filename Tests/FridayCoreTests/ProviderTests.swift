import XCTest
import Foundation
@testable import FridayCore

private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let model = request.value(forHTTPHeaderField: "X-Fixture") ?? "success"
        if model == "stall" { return }
        if model == "timeout" { client?.urlProtocol(self,didFailWithError:URLError(.timedOut)); return }
        let status = model == "limited" ? 429 : model == "unauthorized" ? 401 : 200
        let payload = model == "catalog" ? #"{"data":[{"id":"fixture-model"}]}"# : model == "stream" ? """
        data: {"choices":[{"delta":{"reasoning_content":"internal"}}]}

        data: {"choices":[{"delta":{"content":"Hello"}}]}

        data: {"choices":[{"delta":{"content":" there"}}]}

        data: [DONE]

        """ : model == "empty" ? #"{"choices":[]}"# : #"{"choices":[{"message":{"content":"Fixture answer"}}]}"#
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
final class ProviderTests: XCTestCase {
    private func provider(_ fixture: String) -> CloudProvider {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        config.httpAdditionalHeaders = ["X-Fixture": fixture]
        return CloudProvider(kind: .nvidia, model: "test-model", key: "test-fixture-not-a-real-key", session: URLSession(configuration: config))
    }
    func testContextAlternatesAndExcludesLocalHistory() {
        var history: [ChatMessage] = []
        for index in 0..<20 {
            history.append(ChatMessage(role: "user", content: "Question \(index)"))
            history.append(ChatMessage(role: "assistant", content: "Answer \(index)"))
        }
        history.append(ChatMessage(role: "user", content: "open finder", cloudEligible: false))
        history.append(ChatMessage(role: "user", content: "Interrupted request"))
        history.append(ChatMessage(role: "user", content: "Latest request"))
        let context = ConversationContext.messages(from: history)
        XCTAssertLessThanOrEqual(context.count, 16)
        XCTAssertEqual(context.first?.role, "user")
        XCTAssertEqual(context.last?.content, "Latest request")
        XCTAssertFalse(context.contains { $0.content == "open finder" || $0.content == "Interrupted request" })
        for pair in zip(context, context.dropFirst()) { XCTAssertNotEqual(pair.0.role, pair.1.role) }
    }
    func testCatalog() async throws {
        let models = try await provider("catalog").models()
        XCTAssertEqual(models,["fixture-model"])
    }
    func testStreamedContentOnly() async throws {
        let text = try await provider("stream").streamed(messages:[]) { _ in }
        XCTAssertEqual(text,"Hello there")
    }
    func testSuccessfulResponse() async throws {
        let reply = try await provider("success").reply(messages: [WireMessage(role: "user", content: "Test")])
        XCTAssertEqual(reply, "Fixture answer")
    }
    func testCancelStream() async throws {
        let service = provider("stall")
        let task = Task { try await service.streamed(messages:[]) { _ in } }
        try await Task.sleep(for:.milliseconds(60))
        task.cancel()
        do { _ = try await task.value; XCTFail("Unexpected result") }
        catch { XCTAssertTrue(error is CancellationError || (error as? URLError)?.code == .cancelled) }
    }
    func testStreamTimeout() async {
        do { _ = try await provider("timeout").streamed(messages:[]) { _ in }; XCTFail("Expected timeout") }
        catch { XCTAssertEqual((error as? URLError)?.code,.timedOut) }
    }
    func testRateLimit() async {
        do { _ = try await provider("limited").reply(messages: []); XCTFail("Expected rate limit") }
        catch { guard case ProviderError.http(429) = error else { return XCTFail("Wrong error") } }
    }
    func testCredentialRejection() async {
        do { _ = try await provider("unauthorized").reply(messages: []); XCTFail("Expected auth error") }
        catch { guard case ProviderError.http(401) = error else { return XCTFail("Wrong error") } }
    }
    func testEmptyAnswer() async {
        do { _ = try await provider("empty").reply(messages: []); XCTFail("Expected empty answer error") }
        catch { guard case ProviderError.empty = error else { return XCTFail("Wrong error") } }
    }
}
