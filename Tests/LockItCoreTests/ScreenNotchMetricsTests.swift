import XCTest
import CoreGraphics
@testable import LockItCore

final class ScreenNotchMetricsTests: XCTestCase {
    func testNotchedMacBookProDesktopGeometry() {
        let metrics = ScreenNotchMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 89, width: 1512, height: 860),
            safeAreaTop: 32,
            auxTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
            auxTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32)
        )

        XCTAssertTrue(metrics.hasNotch)
        XCTAssertTrue(metrics.hasTopRoundedCorners)
        XCTAssertEqual(metrics.screenWidth, 1512, accuracy: 0.01)
        XCTAssertEqual(metrics.notchMinX, 663.5, accuracy: 0.01)
        XCTAssertEqual(metrics.notchCenterX, 756.0, accuracy: 0.01)
        XCTAssertEqual(metrics.notchWidth, 185, accuracy: 0.01)
        XCTAssertEqual(metrics.notchHeight, 32, accuracy: 0.01)
        XCTAssertEqual(metrics.topSafeInset, 32, accuracy: 0.01)
        XCTAssertEqual(metrics.menuBarHeight, 33, accuracy: 0.01)
        XCTAssertEqual(metrics.idleIslandHeight, 33, accuracy: 0.01)
    }

    func testNotchedMacBookProFullscreenSpaceGeometry() {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let metrics = ScreenNotchMetrics(
            screenFrame: frame,
            visibleFrame: frame,
            safeAreaTop: 32,
            auxTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
            auxTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32)
        )

        XCTAssertTrue(metrics.hasNotch)
        XCTAssertTrue(metrics.hasTopRoundedCorners)
        XCTAssertEqual(metrics.menuBarHeight, 0, accuracy: 0.01)
        XCTAssertEqual(metrics.idleIslandHeight, 32, accuracy: 0.01)
    }

    func testNonNotchedExternalDisplayWithMenuBar() {
        let metrics = ScreenNotchMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1415),
            safeAreaTop: 0,
            auxTopLeft: nil,
            auxTopRight: nil
        )

        XCTAssertFalse(metrics.hasNotch)
        XCTAssertFalse(metrics.hasTopRoundedCorners)
        XCTAssertEqual(metrics.notchWidth, 0)
        XCTAssertEqual(metrics.notchHeight, 0)
        XCTAssertEqual(metrics.topSafeInset, 25, accuracy: 0.01)
        XCTAssertEqual(metrics.menuBarHeight, 25, accuracy: 0.01)
        XCTAssertEqual(metrics.idleIslandHeight, 25, accuracy: 0.01)
    }

    func testNonNotchedDisplayInFullscreenSpace() {
        let frame = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let metrics = ScreenNotchMetrics(
            screenFrame: frame,
            visibleFrame: frame,
            safeAreaTop: 0,
            auxTopLeft: nil,
            auxTopRight: nil
        )

        XCTAssertFalse(metrics.hasNotch)
        XCTAssertFalse(metrics.hasTopRoundedCorners)
        XCTAssertEqual(metrics.topSafeInset, 0, accuracy: 0.01)
        XCTAssertEqual(metrics.menuBarHeight, 0, accuracy: 0.01)
        XCTAssertEqual(metrics.idleIslandHeight, 32, accuracy: 0.01)
    }
}
