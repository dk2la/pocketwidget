import XCTest

/// The voice capsule opens below-right of the cursor (16 pt across, 18 pt
/// down), flips to the other side where the screen runs out, and never
/// leaves the visible frame. Cocoa coordinates: y grows upwards.
final class VoiceCapsuleGeometryTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
    private let size = CGSize(width: 400, height: 100)

    private func place(_ cursor: CGPoint, inset: CGFloat = 0) -> VoiceCapsuleGeometry.Placement {
        VoiceCapsuleGeometry.placement(cursor: cursor, panelSize: size, inset: inset, visibleFrame: visible)
    }

    func testOpensBelowRightOfTheCursor() {
        let placement = place(CGPoint(x: 500, y: 600))
        XCTAssertEqual(placement.frame, CGRect(x: 516, y: 482, width: 400, height: 100))
        XCTAssertTrue(placement.growsRight)
        XCTAssertTrue(placement.growsDown)
    }

    func testFlipsLeftNearTheRightEdge() {
        let placement = place(CGPoint(x: 1300, y: 600))
        XCTAssertEqual(placement.frame, CGRect(x: 884, y: 482, width: 400, height: 100))
        XCTAssertFalse(placement.growsRight)
        XCTAssertTrue(placement.growsDown)
    }

    func testFlipsAboveNearTheBottomEdge() {
        let placement = place(CGPoint(x: 500, y: 60))
        XCTAssertEqual(placement.frame, CGRect(x: 516, y: 78, width: 400, height: 100))
        XCTAssertTrue(placement.growsRight)
        XCTAssertFalse(placement.growsDown)
    }

    /// The transparent margin around the capsule is not counted in the
    /// offset: the capsule's own edge sits 16 / 18 pt from the cursor.
    func testInsetKeepsTheCapsuleEdgeAtTheOffset() {
        let placement = place(CGPoint(x: 500, y: 600), inset: 10)
        XCTAssertEqual(placement.frame, CGRect(x: 506, y: 492, width: 400, height: 100))
    }

    func testClampsIntoAScreenTooSmallForEitherSide() {
        let narrow = CGRect(x: 0, y: 0, width: 500, height: 875)
        let placement = VoiceCapsuleGeometry.placement(
            cursor: CGPoint(x: 250, y: 600), panelSize: size, inset: 0, visibleFrame: narrow
        )
        XCTAssertEqual(placement.frame.minX, 0)
        XCTAssertLessThanOrEqual(placement.frame.maxX, 500)
    }

    func testFollowsAScreenThatIsNotAtTheOrigin() {
        let second = CGRect(x: 1440, y: 100, width: 1920, height: 1000)
        let placement = VoiceCapsuleGeometry.placement(
            cursor: CGPoint(x: 2000, y: 800), panelSize: size, inset: 0, visibleFrame: second
        )
        XCTAssertEqual(placement.frame, CGRect(x: 2016, y: 682, width: 400, height: 100))
    }
}
