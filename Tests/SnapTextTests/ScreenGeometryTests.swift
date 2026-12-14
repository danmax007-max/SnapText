import CoreGraphics
import SnapTextCore
import XCTest

final class ScreenGeometryTests: XCTestCase {
    func testSingleRetinaDisplayConversion() {
        let primary = DisplayDescriptor(
            id: 1,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            backingScaleFactor: 2.0
        )

        // Selection near top-left in AppKit coordinates (y=882 is 100pt high ending at y=982 top).
        let selection = CGRect(x: 100, y: 782, width: 210, height: 55)
        let plan = ScreenGeometry.makeCapturePlan(globalAppKitRect: selection, displays: [primary])

        guard case .singleDisplay(let single) = plan else {
            return XCTFail("Expected single display plan")
        }

        XCTAssertEqual(single.displayID, 1)
        XCTAssertEqual(single.sourceRect, CGRect(x: 100, y: 145, width: 210, height: 55))
        XCTAssertEqual(single.pixelWidth, 420)
        XCTAssertEqual(single.pixelHeight, 110)
    }

    func testSecondaryMonitorNegativeXOriginConversion() {
        let primary = DisplayDescriptor(
            id: 1,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            backingScaleFactor: 2.0
        )
        let leftMonitor = DisplayDescriptor(
            id: 2,
            frame: CGRect(x: -1920, y: 100, width: 1920, height: 1080),
            backingScaleFactor: 1.0
        )

        // Top of leftMonitor is y=1180. Selection maxY=1080 -> localY = 100.
        let selection = CGRect(x: -1720, y: 880, width: 300, height: 200)
        let plan = ScreenGeometry.makeCapturePlan(globalAppKitRect: selection, displays: [primary, leftMonitor])

        guard case .singleDisplay(let single) = plan else {
            return XCTFail("Expected single display plan on secondary monitor")
        }

        XCTAssertEqual(single.displayID, 2)
        XCTAssertEqual(single.sourceRect, CGRect(x: 200, y: 100, width: 300, height: 200))
        XCTAssertEqual(single.pixelWidth, 300)
        XCTAssertEqual(single.pixelHeight, 200)
    }

    func testMultiMonitorSpanningSelectionProducesQuartzGlobalRect() {
        let primary = DisplayDescriptor(
            id: 1,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            backingScaleFactor: 2.0
        )
        let rightMonitor = DisplayDescriptor(
            id: 2,
            frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
            backingScaleFactor: 1.0
        )

        let selection = CGRect(x: 1400, y: 400, width: 300, height: 182)
        let plan = ScreenGeometry.makeCapturePlan(globalAppKitRect: selection, displays: [primary, rightMonitor])

        guard case .multiDisplay(let quartzRect) = plan else {
            return XCTFail("Expected multiDisplay plan")
        }

        // Primary height is 982; selection.maxY is 582 -> quartzY = 982 - 582 = 400.
        XCTAssertEqual(quartzRect, CGRect(x: 1400, y: 400, width: 300, height: 182))
    }

    func testTinySelectionIsRejected() {
        let primary = DisplayDescriptor(
            id: 1,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            backingScaleFactor: 2.0
        )

        let tiny = CGRect(x: 100, y: 100, width: 3, height: 40)
        XCTAssertNil(ScreenGeometry.makeCapturePlan(globalAppKitRect: tiny, displays: [primary]))
    }

    func testNormalizedRectHandlesReverseDrag() {
        let rect = ScreenGeometry.normalizedRect(
            from: CGPoint(x: 400, y: 500),
            to: CGPoint(x: 150, y: 300)
        )
        XCTAssertEqual(rect, CGRect(x: 150, y: 300, width: 250, height: 200))
    }
}
