import Foundation

// This test process only uses synthetic requests intercepted by URLProtocol.
final class Fixture:URLProtocol,@unchecked Sendable {
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let mode = request.value(forHTTPHeaderField:"xi-api-key")!
        let url = request.url!
        precondition(url.host == "api.elevenlabs.io" && url.scheme == "https")
        if mode == "offline" {
            client?.urlProtocol(self,didFailWithError:URLError(.notConnectedToInternet))
            return
        }
        let text:String
        var status = 200
        switch url.path {
        case "/v1/user/subscription":
            let tier = mode == "paid" ? "creator":"free"
            text = """
            {"tier":"\(tier)","status":"active","can_extend_character_limit":false,"allowed_to_extend_character_limit":false,"character_count":0,"character_limit":\(mode == "empty" ? 0 : 1000),"max_credit_limit_extension":\(mode == "overage" ? 1:0)}
            """
        case "/v1/voices/test": text = #"{"voice_id":"test","available_for_tiers":["free"]}"#
        case "/v1/models": text = #"[{"model_id":"eleven_flash_v2_5","can_do_text_to_speech":true}]"#
        case "/v1/text-to-speech/test/stream":
            precondition(mode == "throttled" || mode == "pcm")
            precondition(request.httpMethod == "POST")
            status = mode == "throttled" ? 429 : 200
            text = ""
        default: fatalError("Unexpected route")
        }
        let response = HTTPURLResponse(url:url,statusCode:status,httpVersion:nil,headerFields:["Content-Type":text.isEmpty ? "audio/pcm":"application/json"])!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:status == 200 && text.isEmpty ? Data(repeating:0,count:24000) : Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
@main struct AuroraCheck {
    @MainActor static func main() async throws {
        let d = UserDefaults.standard
        d.register(defaults:["elFree":true,"elConsent":true,"elVoice":"test","elLimit":1000,"volume":0.05])
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        let service = ElevenService(configuration:config)
        let opt = try ElevenOptions()
        let payload = try JSONSerialization.jsonObject(with:opt.payload("Test.",style:false)) as! [String:Any]
        precondition(Set(payload.keys) == ["text","model_id"])
        let cases:[(String,SpeechIssue)] = [("",.key),("paid",.tier),("overage",.tier),("empty",.quota),("throttled",.quota)]
        for (mode,expected) in cases {
            do {
                _ = try await service.stream("Test.",options:opt,key:mode,volume:0) { _ in }
                fatalError("Should fail closed")
            } catch let issue as SpeechIssue { precondition(issue == expected) }
        }
        do {
            _ = try await service.stream("Test.",options:opt,key:"offline",volume:0) { _ in }
            fatalError("Network failure expected")
        } catch is URLError {}
        do { try ElevenService.allowed(d,10001); fatalError("Cap ignored") } catch SpeechIssue.quota {}
        let ms = try await service.stream("Test.",options:opt,key:"pcm",volume:0) { _ in }
        print("Passed offline, missing key, free-only, overage, provider quota, throttle, local cap and PCM. Fixture startup ms",ms)
        let task = Task { try await service.stream("Test.",options:opt,key:"pcm",volume:0) { _ in } }
        try await Task.sleep(for:.milliseconds(220))
        let start = ContinuousClock.now
        task.cancel()
        _ = await task.result
        print("PCM task cancellation through player teardown",start.duration(to:.now))
        d.set(0,forKey:"elLimit")
        let output = AppleOutput()
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FridayVoice/FridayVoice.pub")
        if let peer = try? Data(contentsOf:path) {
            d.register(defaults:["kokoro":true,"speechPeer":peer])
        }
        let begin = ContinuousClock.now
        output.speak("Ready for another question.")
        for _ in 0..<100 {
            if output.usedNeural { break }
            try await Task.sleep(for:.milliseconds(25))
        }
        print("Quota fallback Kokoro",output.usedNeural,"elapsed",begin.duration(to:.now))
        output.cancel()
        precondition(!output.playing)
        d.removeObject(forKey:"elLimit")
    }
}
