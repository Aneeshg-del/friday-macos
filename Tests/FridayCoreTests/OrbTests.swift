import CoreGraphics
import XCTest
@testable import FridayCore

final class OrbTests:XCTestCase {
    func testJitterAndDragLatch() {
        var g = OrbGesture()
        for i in 0..<50 {
            g.begin(.zero,origin:.zero)
            XCTAssertNil(g.update(CGPoint(x:i%4,y:2)))
            XCTAssertEqual(g.finish(.zero,inside:true),.activate)
            XCTAssertEqual(g.finish(.zero,inside:true),.cancel)
            g.begin(.zero,origin:.zero)
            XCTAssertNotNil(g.update(CGPoint(x:3,y:4)))
            XCTAssertEqual(g.finish(.zero,inside:true),.move)
        }
    }
    func testInterruptedAndOutsideRelease() {
        var g = OrbGesture()
        g.begin(.zero,origin:.zero)
        XCTAssertEqual(g.finish(.zero,inside:false),.cancel)
        g.begin(.zero,origin:.zero)
        g = OrbGesture()
        XCTAssertEqual(g.finish(.zero,inside:true),.cancel)
        g.begin(.zero,origin:.zero)
        XCTAssertEqual(g.finish(CGPoint(x:10,y:0),inside:true),.move)
    }
    func testMultiDisplayCornersAndHysteresis() {
        let screen = CGRect(x:-1440,y:-150,width:1440,height:870)
        for side in [56.0,72,144] {
            for scale in [1.0,2.0] {
                for x in stride(from:-1500,through:90,by:7) {
                    for y in [-300.0, -144, 48.25, 875] {
                        for edge:Bool? in [nil,true,false] {
                            let p = CGPoint(x:Double(x),y:y)
                            let q = OrbLayout.origin(p,size:side,screen:screen,scale:scale,dockRight:edge,snap:true)
                            XCTAssertTrue(screen.contains(CGRect(x:q.x,y:q.y,width:side,height:side)))
                            XCTAssertEqual(OrbLayout.origin(q,size:side,screen:screen,scale:scale,dockRight:edge,snap:true),q)
                            if let edge { XCTAssertEqual(q.x,edge ? -side : -1440) }
                        }
                    }
                }
            }
        }
    }
    func testSnapOnlyOnRelease() {
        let screen = CGRect(x:0,y:0,width:1280,height:800)
        let p = CGPoint(x:6,y:721)
        XCTAssertEqual(OrbLayout.origin(p,size:72,screen:screen,scale:2,dockRight:nil,snap:false),p)
        XCTAssertEqual(OrbLayout.origin(p,size:72,screen:screen,scale:2,dockRight:nil,snap:true),CGPoint(x:0,y:728))
    }
}
