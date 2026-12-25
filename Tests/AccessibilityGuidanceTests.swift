import XCTest
@testable import Clipwise

/// macOS keeps moving the permission that pasting needs, and on 27.3 the pane still called
/// "Accessibility" cannot list Clipwise at all.
final class AccessibilityGuidanceTests: XCTestCase {

    private func version(_ major: Int, _ minor: Int) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
    }

    func testPaneNameFollowsTheMacOSVersion() {
        let expected: [(OperatingSystemVersion, String)] = [
            (version(14, 0), "Accessibility"),
            (version(26, 9), "Accessibility"),
            (version(27, 0), "Device Control and Data Access"),
            (version(27, 2), "Device Control and Data Access"),
            (version(27, 3), "System & App Protection Override"),
            (version(28, 0), "System & App Protection Override"),
        ]
        for (version, name) in expected {
            XCTAssertEqual(AccessibilityHelper.paneName(on: version), name, "\(version)")
            XCTAssertTrue(
                AccessibilityHelper.instructions(on: version).contains("Privacy & Security → \(name)"), "\(version)"
            )
        }
    }

    /// Choosing single apps is the other option there, and may not allow keystrokes.
    func testOnlyTheNewPaneAsksForTheOverride() {
        XCTAssertTrue(AccessibilityHelper.instructions(on: version(27, 3)).contains("Override System Protections"))
        XCTAssertFalse(AccessibilityHelper.instructions(on: version(27, 2)).contains("Override System Protections"))
    }
}
