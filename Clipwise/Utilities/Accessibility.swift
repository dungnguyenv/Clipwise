import AppKit
import ApplicationServices
import Foundation

enum AccessibilityHelper {
    /// Check if the app has accessibility permission (needed for CGEvent paste simulation)
    static var isAccessibilityEnabled: Bool {
        AXIsProcessTrusted()
    }

    /// Prompt the user to grant accessibility permission
    static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    /// Where System Settings lists apps like Clipwise. macOS 27.3 still has a pane called
    /// "Accessibility", but only for assistive apps such as screen readers.
    static func paneName(on version: OperatingSystemVersion) -> String {
        switch (version.majorVersion, version.minorVersion) {
        case (..<27, _): "Accessibility"
        case (27, ..<3): "Device Control and Data Access"
        default: "System & App Protection Override"
        }
    }

    static func instructions(on version: OperatingSystemVersion) -> String {
        let pane = paneName(on: version)
        let grant = pane == "System & App Protection Override"
            ? "Click +, choose Clipwise, then choose Override System Protections."
            : "Add and enable Clipwise."
        return """
            Go to: System Settings → Privacy & Security → \(pane)

            \(grant) If Clipwise is already listed, remove it first: after an update, \
            macOS may not recognize it.
            """
    }

    /// Opens that pane. Its link kept the old name on 27.3; the pane now called
    /// "Accessibility" is `Privacy_AccessibilityApps`.
    static func openSettings() {
        let link = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        guard let url = URL(string: link), NSWorkspace.shared.open(url) else {
            return requestAccessibility()
        }
    }
}
