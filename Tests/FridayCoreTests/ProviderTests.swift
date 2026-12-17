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
        let payload:String
        if model == "reasoningOnly" || model == "twiceEmpty" {
            let stream = request.value(forHTTPHeaderField:"Accept") == "text/event-stream"
            if stream { payload = #"data: {"choices":[{"delta":{"reasoning_content":"hidden"},"finish_reason":"length"}]}"# + "\n\ndata: [DONE]\n" }
            else if model == "twiceEmpty" { payload = #"{"choices":[]}"# }
            else { payload = #"{"choices":[{"message":{"content":"Visible"}}]}"# }
        } else if model == "visibleLimit" {
            payload = #"data: {"choices":[{"delta":{"content":"partial"},"finish_reason":"length"}]}"# + "\n"
        } else if model == "malformed" { payload = "data: broken\n" }
        else { payload = model == "catalog" ? #"{"data":[{"id":"fixture-model"}]}"# : model == "stream" ? """
        data: {"choices":[{"delta":{"reasoning_content":"internal"}}]}

        data: {"choices":[{"delta":{"content":"Hello"}}]}

        data: {"choices":[{"delta":{"content":" there"}}]}

        data: [DONE]

        """ : model == "empty" ? #"{"choices":[]}"# : #"{"choices":[{"message":{"content":"Fixture answer"}}]}"#
        }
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

private final class Attempts:@unchecked Sendable {
    private let lock = NSLock()
    private var records:[AttemptMetrics] = []
    func append(_ item:AttemptMetrics) { lock.withLock { records.append(item) } }
    var all:[AttemptMetrics] { lock.withLock { records } }
}

extension ProviderTests {
    func testLightningDirectAndConfigurableBudget() throws {
        XCTAssertEqual(ProviderKind.nvidia.defaultModel,"nvidia/nemotron-3.5-lightning-30b-a3b")
        for model in [ProviderKind.nvidia.defaultModel,"another"] {
            let client = CloudProvider(kind:.nvidia,model:model,key:"fixture",budget:8192)
            for stream in [false,true] {
                let request = try client.request(messages:[],streaming:stream)
                let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with:XCTUnwrap(request.httpBody)) as? [String:Any])
                XCTAssertEqual(obj["max_tokens"] as? Int,8192)
                XCTAssertNil(obj["reasoning_budget"])
                let options = obj["chat_template_kwargs"] as? [String:Bool]
                if model == "another" { XCTAssertNil(options) }
                else { XCTAssertEqual(options?["enable_thinking"],false) }
            }
        }
    }
    func testOnlyCompletePairs() {
        let user = ChatMessage(role:"user",content:"question")
        let answer = ChatMessage(role:"assistant",content:"ok")
        let history = [user,user,answer,answer,ChatMessage(role:"user",content:"failed"),
                       ChatMessage(role:"assistant",content:"provider error",cloudEligible:false),
                       ChatMessage(role:"user",content:"wrong destination",destination:.openRouter),
                       ChatMessage(role:"assistant",content:"other",destination:.openRouter),
                       ChatMessage(role:"user",content:"now")]
        XCTAssertEqual(ConversationContext.messages(from:history).map(\.content),["question","ok","now"])
    }
    func testNullReasoningMessageAndUsage() throws {
        var parser = AnswerParser()
        for line in [
            #": keep-alive"#,
            #"data: {"choices":[{"delta":{"content":null,"reasoning_content":"never expose"}}]}"#,
            #"data: {"choices":[{"delta":null,"message":{"content":"Visible","reasoning":"private"},"finish_reason":"stop"}]}"#,
            #"data: {"choices":[],"usage":{"completion_tokens":15,"completion_tokens_details":{"reasoning_tokens":8}}}"#,
            "data: [DONE]"
        ] { _ = try parser.line(line) }
        XCTAssertEqual(try parser.answer(),"Visible")
        XCTAssertEqual(parser.events,3)
        XCTAssertEqual(parser.usage.reasoning,8)
    }
    func testNoSplitReasoningLeak() throws {
        var parser = AnswerParser()
        for bit in ["<thi","nk>hidden","</think>","Visible"] {
            _ = try parser.line("data: {\"choices\":[{\"delta\":{\"content\":\"\(bit)\"}}]}")
            XCTAssertTrue(parser.text.isEmpty || parser.text == "Visible")
        }
        _ = try parser.line("data: [DONE]")
        XCTAssertEqual(try parser.answer(),"Visible")
    }
    func testFailureCategories() throws {
        for (data,expected) in [
            (#"{"choices":[{"delta":{"content":null},"finish_reason":"stop"}]}"#,"empty"),
            (#"{"choices":[{"delta":{"reasoning":"secret"},"finish_reason":"stop"}]}"#,"reasoning_only"),
            (#"{"choices":[{"delta":{"content":"partial"},"finish_reason":"length"}]}"#,"token_limit"),
            (#"{"choices":[{"delta":{"content":"partial"}}]}"#,"incomplete"),
            (#"{"error":{"code":429}}"#,"rate_limit"),
            (#"{"choices":[{"delta":{"tool_calls":[{}]}}]}"#,"provider"),
            ("garbage","malformed"),
            ("{","malformed")
        ] {
            var parser = AnswerParser()
            do { _ = try parser.line("data: "+data); _ = try parser.answer(); XCTFail(expected) }
            catch let error as ProviderError { XCTAssertEqual(error.category,expected) }
        }
    }
    func testBoundedFallback() async throws {
        for (fixture,allowed,count) in [("reasoningOnly",true,2),("reasoningOnly",false,1),("visibleLimit",true,1),("limited",true,1),("twiceEmpty",true,2),("malformed",true,1)] {
            let log = Attempts()
            var client = provider(fixture)
            client.diagnostics = { log.append($0) }
            do {
                let text = try await client.streamed(messages:[],allowFreeRetry:allowed) { _ in }
                XCTAssertTrue(fixture == "reasoningOnly" && allowed)
                XCTAssertEqual(text,"Visible")
            } catch { XCTAssertFalse(fixture == "reasoningOnly" && allowed) }
            XCTAssertEqual(log.all.count,count,fixture)
            XCTAssertTrue(log.all.first?.stream == true)
            if count == 2 { XCTAssertTrue(log.all.last?.retry == true && log.all.last?.stream == false) }
            for r in log.all { XCTAssertFalse(r.summary.contains("hidden") || r.summary.contains("=Visible")) }
        }
    }
}
