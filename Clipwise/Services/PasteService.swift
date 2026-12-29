import AppKit
import Carbon.HIToolbox
import CoreGraphics

@MainActor
final class PasteService {
    private let pasteboard: NSPasteboard
    private let pressCommandV: @Sendable () -> Bool
    private let playSound: @MainActor () -> Void

    /// The parameters are for tests, which must not replace what the user has copied or
    /// type into whatever app they are using.
    init(
        pasteboard: NSPasteboard = .general,
        pressCommandV: @escaping @Sendable () -> Bool = { PasteService.simulateCommandV() },
        playSound: @escaping @MainActor () -> Void = { NSSound(named: "Pop")?.play() }
    ) {
        self.pasteboard = pasteboard
        self.pressCommandV = pressCommandV
        self.playSound = playSound
    }

    /// The returned task ends once ⌘V has been pressed, or could not be.
    @discardableResult
    func paste(
        _ item: ClipboardItem, to targetApp: NSRunningApplication?, dismissPanel: (() -> Void)?
    ) -> Task<Void, Never>? {
        let success = writeToPasteboard(item)
        guard success else {
            NSLog("[Clipwise] writeToPasteboard failed")
            return nil
        }

        dismissPanel?()

        let bundleID = targetApp?.bundleIdentifier
        let pid = targetApp?.processIdentifier

        if let bundleID {
            NSApp.yieldActivation(toApplicationWithBundleIdentifier: bundleID)
        }
        targetApp?.activate()

        // Wait for target to be frontmost on background thread, then paste
        return Task.detached(priority: .userInitiated) { [pressCommandV, playSound] in
            await Self.waitForFrontmost(pid: pid, timeout: 2.0)

            if pressCommandV() {
                await MainActor.run {
                    if UserDefaults.standard.bool(forKey: Constants.playSoundOnPasteKey) { playSound() }
                }
            } else {
                NSLog("[Clipwise] FAILED: No paste method available. Requesting Accessibility...")
                await MainActor.run {
                    Self.promptAccessibility()
                }
            }
        }
    }

    @discardableResult
    func writeToPasteboard(_ item: ClipboardItem) -> Bool {
        pasteboard.clearContents()

        // File URLs need to be written as real NSURL objects so macOS registers
        // the legacy NSFilenamesPboardType / public.url representations that
        // Chromium-based apps (Microsoft Teams) require to recognize a file paste.
        let fileURLs = item.fileURLs
        if !fileURLs.isEmpty {
            var writers: [NSPasteboardWriting] = fileURLs.map { $0 as NSURL }
            let markerItem = NSPasteboardItem()
            markerItem.setData(Data(), forType: ClipboardMonitor.internalMarker)
            writers.append(markerItem)

            let ok = pasteboard.writeObjects(writers)
            NSLog("[Clipwise] Writing \(fileURLs.count) file URL(s) to pasteboard: \(ok)")
            return ok
        }

        let pbItem = NSPasteboardItem()
        pbItem.setData(Data(), forType: ClipboardMonitor.internalMarker)

        var typesWritten = 0
        for content in item.contents {
            guard let value = content.value, !value.isEmpty else { continue }
            // Stale promise types reference the original producing app and
            // can confuse paste targets if replayed without a live provider.
            if content.type.hasPrefix("com.apple.pasteboard.promised-file") { continue }
            let type = NSPasteboard.PasteboardType(content.type)
            pbItem.setData(value, forType: type)
            typesWritten += 1
        }

        NSLog("[Clipwise] Writing \(typesWritten) types to pasteboard")
        guard typesWritten > 0 else { return false }
        return pasteboard.writeObjects([pbItem])
    }

    /// Like copying an item, this carries the marker that keeps the text from being
    /// captured as a new history entry.
    @discardableResult
    func writeToPasteboard(text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        let pbItem = NSPasteboardItem()
        pbItem.setData(Data(), forType: ClipboardMonitor.internalMarker)
        pbItem.setString(text, forType: .string)
        pasteboard.clearContents()
        return pasteboard.writeObjects([pbItem])
    }

    // MARK: - Wait for target app

    private nonisolated static func waitForFrontmost(pid: pid_t?, timeout: TimeInterval) async {
        guard let pid else {
            try? await Task.sleep(for: .milliseconds(200))
            return
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let front = NSWorkspace.shared.frontmostApplication,
               front.processIdentifier == pid {
                try? await Task.sleep(for: .milliseconds(50))
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Pressing ⌘V

    /// Tries osascript first, then CGEvent. Returns `false` when neither is available.
    private nonisolated static func simulateCommandV() -> Bool {
        if simulateViaOsascript() {
            NSLog("[Clipwise] Paste via osascript OK")
            return true
        }
        guard AXIsProcessTrustedWithOptions(nil) else { return false }
        simulateViaCGEvent()
        NSLog("[Clipwise] Paste via CGEvent")
        return true
    }

    // MARK: - Method 1: osascript subprocess

    @discardableResult
    private nonisolated static func simulateViaOsascript() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e", "tell application \"System Events\" to keystroke \"v\" using command down",
        ]

        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()

            if process.terminationStatus == 0 {
                return true
            }

            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let errorStr = String(data: errorData, encoding: .utf8) ?? ""
            NSLog("[Clipwise] osascript error: \(errorStr)")
            return false
        } catch {
            NSLog("[Clipwise] osascript launch error: \(error)")
            return false
        }
    }

    // MARK: - Method 2: CGEvent

    private nonisolated static func simulateViaCGEvent() {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )

        let vKeyCode = CGKeyCode(kVK_ANSI_V)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false)
        else { return }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cgAnnotatedSessionEventTap)
        keyUp.post(tap: .cgAnnotatedSessionEventTap)
    }

    // MARK: - Accessibility prompt

    private static func promptAccessibility() {
        let alert = NSAlert()
        let instructions = AccessibilityHelper.instructions(on: ProcessInfo.processInfo.operatingSystemVersion)
        alert.messageText = "Permission Required to Paste"
        alert.informativeText = """
            Clipwise needs your permission to paste automatically. Without it, press ⌘V \
            yourself: the item is already on the clipboard.

            \(instructions)
            """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            AccessibilityHelper.openSettings()
        }
    }
}
