import AppKit
import XCTest
@testable import Clipwise

@MainActor
final class PasteServiceTextTests: XCTestCase {

    func testWritesTextWithTheMarkerThatPreventsRecapture() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("before", forType: .string)

        XCTAssertTrue(PasteService().writeToPasteboard(text: "Lịch sử\nđơn hàng", to: pasteboard))

        XCTAssertEqual(pasteboard.string(forType: .string), "Lịch sử\nđơn hàng")
        XCTAssertEqual(pasteboard.types?.contains(ClipboardMonitor.internalMarker), true)
    }
}
