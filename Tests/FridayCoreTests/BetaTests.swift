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
