import AppKit
import SwiftUI
import XCTest
@testable import Clipwise

@MainActor
final class SettingsViewTests: XCTestCase {

    /// Presses the real button, which once shipped with an empty action. Press nothing
    /// else here: the test host shares the user's settings, so the toggles would change them.
    func testClearAllHistoryButtonCallsItsAction() throws {
        var calls = 0
        let hostingView = NSHostingView(rootView: GeneralSettingsView(onClearHistory: { calls += 1 }))
        // Tall enough for the whole form: rows that don't fit are never built.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 1200),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hostingView

        setAssistiveAppPresent(true)
        defer { setAssistiveAppPresent(false) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        let button = try XCTUnwrap(button(labelled: "Clear All History", in: hostingView))
        XCTAssertEqual(button.accessibilityPerformPress?(), true)

        XCTAssertEqual(calls, 1)
    }

    /// SwiftUI builds its accessibility tree only for an assistive app, and this is how one
    /// announces itself. By selector because the method is deprecated without a replacement.
    private func setAssistiveAppPresent(_ present: Bool) {
        NSApp.perform(
            NSSelectorFromString("accessibilitySetValue:forAttribute:"),
            with: present, with: "AXEnhancedUserInterface"
        )
    }

    /// SwiftUI's nodes answer these methods without conforming to `NSAccessibilityProtocol`.
    private func button(labelled label: String, in element: AnyObject) -> AnyObject? {
        if element.accessibilityRole?() == .button, element.accessibilityLabel?() == label { return element }
        for child in (element.accessibilityChildren?() ?? nil) ?? [] {
            if let match = button(labelled: label, in: child as AnyObject) { return match }
        }
        return nil
    }
}
