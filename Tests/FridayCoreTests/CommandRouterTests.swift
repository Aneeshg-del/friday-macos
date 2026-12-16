import XCTest
@testable import FridayCore
final class CommandRouterTests: XCTestCase {
    func testApprovedCommands() {
        XCTAssertEqual(CommandRouter.route("Open Xcode"), .local(.openApp(.xcode)))
        XCTAssertEqual(CommandRouter.route("open Google Chrome"), .local(.openApp(.chrome)))
        XCTAssertEqual(CommandRouter.route("open outlook"), .local(.openApp(.outlook)))
        XCTAssertEqual(CommandRouter.route("open finder"), .local(.openApp(.finder)))
        XCTAssertEqual(CommandRouter.route("what time is it?"), .local(.time))
        XCTAssertEqual(CommandRouter.route("available storage"), .local(.storage))
        XCTAssertEqual(CommandRouter.route("battery status"), .local(.battery))
        XCTAssertEqual(CommandRouter.route("open github"), .local(.openSite(.github)))
    }
    func testInjectionAndUnapprovedActionsFailClosed() {
        for input in ["open xcode; rm -rf ~", "open https://evil.com", "open github.com.evil.com", "open terminal", "open finder && curl example.com", "open xcode\nopen chrome", "execute ls", "send email to boss", "delete everything", "$(whoami)", "open file:///etc/passwd", "open xcode and outlook"] {
            XCTAssertEqual(CommandRouter.route(input), .blocked, input)
        }
    }
    func testVolumeRequiresConfirmationAndBounds() {
        for n in [0, 50, 100] {
            XCTAssertEqual(CommandRouter.route("set volume to \(n)%"), .local(.volume(n)))
            XCTAssertTrue(LocalCommand.volume(n).needsConfirmation)
        }
        for value in ["-1", "101", "NaN", "50; reboot", "50%%", "05"] {
            XCTAssertEqual(CommandRouter.route("set volume to \(value)"), .blocked)
        }
        XCTAssertFalse(LocalCommand.time.needsConfirmation)
    }
    func testConversationDoesNotBecomeToolExecution() { XCTAssertEqual(CommandRouter.route("Explain Swift concurrency"), .conversation) }
    func testProviderSecurityAndWireFormat() throws {
        XCTAssertThrowsError(try CloudProvider(kind: .nvidia, model: "test", key: "").request(messages: []))
        XCTAssertThrowsError(try CloudProvider(kind: .openRouter, model: "paid/model", key: "unit-test").request(messages: []))
        let request = try CloudProvider(kind: .openRouter, model: "openrouter/free", key: "unit-test").request(messages: [WireMessage(role: "user", content: "Hi")])
        XCTAssertEqual(request.url?.host, "openrouter.ai")
        XCTAssertEqual(request.httpMethod, "POST")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertNil(body["tools"])
        XCTAssertFalse(String(data: request.httpBody!, encoding: .utf8)!.contains("unit-test"))
    }
}

final class LivingTests:XCTestCase {
    func testPreferences() {
        let id = UUID().uuidString
        let db = UserDefaults(suiteName:id)!
        defer { db.removePersistentDomain(forName:id) }
        XCTAssertEqual(Personality(db).mode,.none)
        db.set("Sam",forKey:"personName"); db.set(AddressMode.mix.rawValue,forKey:"addressMode")
        let p = Personality(db)
        XCTAssertEqual(p.mode,.mix)
        XCTAssertEqual(p.address(personal:true,recent:[]),"Sam")
        XCTAssertEqual(p.address(personal:false,recent:[]),"Sir")
        XCTAssertNil(p.address(personal:true,recent:["Of course, Sir."]))
        db.set(AddressMode.none.rawValue,forKey:"addressMode")
        XCTAssertNil(Personality(UserDefaults(suiteName:id)!).address(personal:false,recent:[]))
        XCTAssertFalse(p.greeting(recent:[]).contains("Sam"))
        XCTAssertTrue(p.prompt(recent:[]).contains("Do not address"))
    }
    func testContextualConversation() throws {
        let id = UUID().uuidString
        let d = UserDefaults(suiteName:id)!
        defer { d.removePersistentDomain(forName:id) }
        d.set("Sam",forKey:"personName"); d.set(AddressMode.mix.rawValue,forKey:"addressMode")
        let p = Personality(d)
        XCTAssertEqual(p.localInput("Friday, are you there?"),"are you there?")
        XCTAssertEqual(CommandRouter.route(p.localInput("Hey Friday, what can you do?")),.local(.help))
        XCTAssertEqual(CommandRouter.route(p.localInput("Friday, open xcode; run something")),.blocked)
        XCTAssertEqual(p.acknowledged("Opened Finder.",recent:[]),"Opened Finder, Sir.")
        XCTAssertTrue(p.greeting(recent:[]).contains("Sam"))
        let wire = try CloudProvider(kind:.nvidia,model:"fixture",key:"fixture").request(messages:[WireMessage(role:"system",content:p.prompt(recent:[]))],streaming:true)
        let body = String(decoding:try XCTUnwrap(wire.httpBody),as:UTF8.self)
        for phrase in ["Sir","Sam","challenge","Do not invent"] { XCTAssertTrue(body.contains(phrase)) }
        XCTAssertTrue(p.prompt(recent:["Good evening, Sam."]).contains("Do not address"))
    }
    func testDragBackToOrigin() {
        XCTAssertTrue([0.0,2,8,1,0].reduce(false){InteractionPolicy.dragged(previous:$0,distance:$1)})
    }
    func testFirstClickAndDrag() {
        XCTAssertEqual(InteractionPolicy.action(distance:0,listening:false,working:false),.listen)
        XCTAssertEqual(InteractionPolicy.action(distance:3,listening:true,working:false),.finish)
        XCTAssertEqual(InteractionPolicy.action(distance:0,listening:false,working:true),.stop)
        XCTAssertEqual(InteractionPolicy.action(distance:4,listening:false,working:false),.listen)
        XCTAssertEqual(InteractionPolicy.action(distance:5,listening:false,working:false),.drag)
    }
    func testAudioInterruptionAndTimeout() {
        for i in 0...5 {
            XCTAssertEqual(InteractionPolicy.resume(session:i != 1,speaking:i == 2,busy:i == 3,interrupted:i == 4,elapsed:i == 5 ? 30:0,timeout:30),i == 0)
        }
    }
}
