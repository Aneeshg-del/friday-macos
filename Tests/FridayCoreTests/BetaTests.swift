import XCTest
@testable import FridayCore

final class BetaTests:XCTestCase {
    func testEndpointBoundaries() throws {
        for input in ["http://remote.example/v1","https://key@api.example/v1","https://api.example/v1?k=x","file:///v1","https://api.example/v1#hidden"] {
            XCTAssertThrowsError(try ProviderKind.compatible.base(input))
        }
        let local = try CloudProvider(kind:.ollama,model:"example",key:"").request(messages:[])
        XCTAssertEqual(local.url?.absoluteString,"http://127.0.0.1:11434/v1/chat/completions")
        XCTAssertNil(local.value(forHTTPHeaderField:"Authorization"))
        let r = try CloudProvider(kind:.compatible,model:"sample",key:"fixture",baseOverride:"https://example.org/v1").request(messages:[])
        XCTAssertEqual(r.url?.absoluteString,"https://example.org/v1/chat/completions")
        XCTAssertThrowsError(try CloudProvider(kind:.ollama,model:"",key:"").request(messages:[]))
    }
    func testLocalTools() {
        XCTAssertEqual(CommandRouter.route("calculate 12 * 4"),.local(.calculation("48")))
        XCTAssertEqual(CommandRouter.route("calculate 12 / 0"),.blocked)
        XCTAssertEqual(CommandRouter.route("open project demo"),.local(.folder("demo")))
        XCTAssertEqual(CommandRouter.route("run shortcut morning"),.local(.shortcut("morning")))
        XCTAssertEqual(CommandRouter.route("run shortcut bad&input=text"),.blocked)
        XCTAssertEqual(CommandRouter.route("open folder ../"),.blocked)
        XCTAssertEqual(CommandRouter.route("system info"),.local(.system))
        XCTAssertTrue(LocalCommand.shortcut("example").needsConfirmation)
        XCTAssertTrue(LocalCommand.mute(false).needsConfirmation)
    }
    func testArithmeticRegressions() {
        let valid: [(String, String)] = [
            ("calculate 1.5 + 2.25", "3.75"),
            ("calculate 7.5 - 2.5", "5"),
            ("calculate 2.5 * 4", "10"),
            ("calculate 7.5 / 2.5", "3"),
            ("calculate 0.1 + 0.2", "0.3"),
            ("calculate -3.5 + 1.25", "-2.25"),
            ("calculate 5.5 × 2", "11"),
            ("calculate 9.6 ÷ 3.2", "3"),
            ("calculate 3.5 x 2", "7"),
            ("calculate 10.5 / 4", "2.625"),
            ("calculate 0 / 2.5", "0"),
        ]
        for (input, expected) in valid {
            XCTAssertEqual(CommandRouter.route(input), .local(.calculation(expected)), input)
        }
        let zeroDivisors = [
            "calculate 12 / 0",
            "calculate 12.5 / 0.0",
            "calculate 12 ÷ -0.0",
            "calculate 0 / 0",
        ]
        for input in zeroDivisors {
            XCTAssertEqual(CommandRouter.route(input), .blocked, input)
        }
        let malformed = [
            "calculate 1+2",
            "calculate 1 + 2 + 3",
            "calculate 2 ^ 3",
            "calculate abc + 1",
            "calculate 1.2.3 + 4",
            "calculate 1 /",
            "calculate + 2",
            "calculate nan + 1",
            "calculate inf * 2",
            "calculate 1e308 * 10",
            "calculate 1.5 % 0.5",
        ]
        for input in malformed {
            XCTAssertEqual(CommandRouter.route(input), .blocked, input)
        }
    }
    func testNeutralProfile() {
        let id = UUID().uuidString
        let defaults = UserDefaults(suiteName:id)!
        defer { defaults.removePersistentDomain(forName:id) }
        let profile = Personality(defaults)
        XCTAssertTrue(profile.name.isEmpty)
        XCTAssertNil(profile.address(personal:true,recent:[]))
        XCTAssertFalse(profile.greeting(recent:[]).contains(","))
    }
}

final class FluidityTests:XCTestCase {
    func testSpeechBoundary() {
        XCTAssertNil(SpokenReply.summary("Partially streamed",final:false))
        XCTAssertNil(SpokenReply.summary("\nNot yet",final:false))
        XCTAssertNil(SpokenReply.summary("Ask Dr. Smith",final:false))
        XCTAssertEqual(SpokenReply.summary("The answer is 3.14. Next",final:false),"The answer is 3.14.")
        XCTAssertEqual(SpokenReply.summary("It’s ready.\n- First\n- Second",final:true),"It’s ready.")
        XCTAssertEqual(SpokenReply.summary("-8",final:true),"-8")
        XCTAssertEqual(SpokenReply.summary("నమస్తే! ఎలా ఉన్నారు?",final:false),"నమస్తే!")
    }
    func testVisualOnly() {
        for sample in ["1. open Finder","• open Mail","| A | B |","**Title**","[site](https://example.com)","Visit example.org now.","```swift\nprint(1)","`x`","git status","- task","https://example.com"] {
            XCTAssertNil(SpokenReply.summary(sample,final:false))
            XCTAssertEqual(SpokenReply.summary(sample,final:true),"I’ve put the details in chat.")
        }
        XCTAssertFalse(SpokenReply.summary("Try system info • open Chrome",final:true)!.contains("•"))
    }
    func testCharacterControls() {
        let id = UUID().uuidString
        let d = UserDefaults(suiteName:id)!
        defer { d.removePersistentDomain(forName:id) }
        let p = Personality(d)
        XCTAssertEqual([p.sass,p.warmth,p.professionalism],[7,8,9])
        d.set(0,forKey:"sass")
        let prompt = p.prompt(recent:[])
        for term in ["sass 0/10","Telugu","Avoid sarcasm","Challenge risky choices"] {
            XCTAssertTrue(prompt.contains(term))
        }
    }
}

final class AuroraTests:XCTestCase {
    func testStreamKeepsSubstance() {
        var turn = SpokenTurn()
        XCTAssertEqual(turn.take("Fair point. ",final:false),[])
        let t = "Fair point. The cost is 3.14 dollars. "
        XCTAssertEqual(turn.take(t,final:false),["Fair point. The cost is 3.14 dollars."])
        XCTAssertEqual(turn.take(t+"It may",final:false),[])
        let full = t+"It may change. మరి రేపు చూద్దాం!"
        XCTAssertEqual(turn.take(full,final:true),["It may change.","మరి రేపు చూద్దాం!"])
        XCTAssertEqual(turn.take(full,final:true),[])
    }
    func testFormatting() {
        var t = SpokenTurn()
        let text = "**Ready** now.\n```swift\nprint(42)\n```\n|a|b|\nUse [the guide](https://example.com).\n- A second benefit is speed."
        XCTAssertEqual(t.take(text,final:true),["Ready now.","Use the guide.","A second benefit is speed."])
    }
    func testPauseAndStop() {
        XCTAssertTrue(ConversationTiming.ending("Stop listening!"))
        XCTAssertTrue(ConversationTiming.ending("చాలు"))
        XCTAssertFalse(ConversationTiming.ending("Can you stop the music?"))
        XCTAssertLessThan(ConversationTiming.pause("Ready.",base:1),ConversationTiming.pause("Ready and",base:1))
    }
}
