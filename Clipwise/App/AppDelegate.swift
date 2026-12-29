import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var floatingPanel: FloatingPanel!
    private var settingsWindow: NSWindow?
    private var editorWindowController: EditorWindowController!
    var appState: AppState!

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests host inside this app. Booting the status item, hotkeys and
        // clipboard poll during a test run is both pointless and disruptive.
        guard NSClassFromString("XCTestCase") == nil else { return }

        appState = AppState()

        appState.onDismissPanel = { [weak self] in
            self?.hidePanel()
        }

        editorWindowController = EditorWindowController(appState: appState)
        appState.onOpenEditor = { [weak self] item in
            guard let self else { return }
            // FloatingPanel dismisses itself on resignKey, so hide it first and
            // let the teardown finish — same sequence as opening Settings.
            self.hidePanel()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.editorWindowController.open(item)
            }
        }

        setupStatusItem()
        setupFloatingPanel()
        setupHotKey()
        startClipboardMonitor()
        startTextRecognition()
        appState.startSecretExpirySweep()
        configureDockIcon()
        checkAccessibility()
    }

    /// Only nil under XCTest, where `applicationDidFinishLaunching` returns before
    /// wiring anything up — no editor can exist, so quitting proceeds. With no dirty
    /// editor open `confirmTerminate()` returns true immediately, so the common quit
    /// shows no prompt.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        editorWindowController?.confirmTerminate() == false ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        // nil under XCTest, as above.
        appState?.textRecognitionService.stop()
    }

    // MARK: - Status Item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            let image = NSImage(systemSymbolName: "clipboard", accessibilityDescription: "Clipwise")?
                .withSymbolConfiguration(config)
            image?.isTemplate = true
            button.image = image
            button.action = #selector(statusItemClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func statusItemClicked() {
        togglePanel()
    }

    // MARK: - Floating Panel

    private func setupFloatingPanel() {
        let contentView = PanelContentView(
            appState: appState,
            onDismiss: { [weak self] in
                self?.hidePanel()
            },
            onOpenSettings: { [weak self] in
                self?.hidePanel()
                // Delay to let panel fully dismiss before showing settings
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    self?.openSettings()
                }
            },
            onClearAll: { [weak self] in
                self?.hidePanel()
                // As above: the prompt takes key status, which dismisses the panel anyway.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    self?.appState.clearAll()
                }
            }
        )

        let hostingView = NSHostingView(rootView: contentView)
        floatingPanel = FloatingPanel(contentView: hostingView)

        floatingPanel.onDismiss = { [weak self] in
            self?.appState.isPanelVisible = false
            self?.appState.searchQuery = ""
        }

        floatingPanel.onEdit = { [weak self] in
            guard let self else { return }
            self.appState.editItem(at: self.appState.selectedIndex)
        }

        floatingPanel.onTogglePin = { [weak self] in
            guard let self else { return }
            self.appState.togglePin(at: self.appState.selectedIndex)
        }

        floatingPanel.onRemove = { [weak self] in
            // The beep says the key was seen: a pinned item is not removed this way.
            if self?.appState.removeSelectedItem() == false { NSSound.beep() }
        }
    }

    func togglePanel() {
        if floatingPanel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    func showPanel() {
        // Capture the currently active app before showing panel
        appState.previousApp = NSWorkspace.shared.frontmostApplication

        appState.loadItems()
        appState.searchQuery = ""
        appState.selectedIndex = 0
        appState.isPanelVisible = true

        floatingPanel.showNearStatusItem(statusItem)

        // Activate our app to receive keyboard events
        NSApp.activate(ignoringOtherApps: true)
    }

    func hidePanel() {
        floatingPanel.dismiss()
        appState.isPanelVisible = false
        appState.searchQuery = ""
    }

    // MARK: - Hot Key

    private func setupHotKey() {
        // Cmd+Shift+C → toggle panel near menu bar
        HotKeyManager.shared.register(
            id: 1,
            keyCode: UInt32(kVK_ANSI_C),
            modifiers: UInt32(cmdKey | shiftKey)
        ) { [weak self] in
            self?.togglePanel()
        }

        // Cmd+Shift+V → show panel near cursor
        HotKeyManager.shared.register(
            id: 2,
            keyCode: UInt32(kVK_ANSI_V),
            modifiers: UInt32(cmdKey | shiftKey)
        ) { [weak self] in
            self?.showPanelAtCursor()
        }
    }

    func showPanelAtCursor() {
        if floatingPanel.isVisible {
            hidePanel()
            return
        }

        appState.previousApp = NSWorkspace.shared.frontmostApplication
        appState.loadItems()
        appState.searchQuery = ""
        appState.selectedIndex = 0
        appState.isPanelVisible = true

        floatingPanel.showNearCursor()
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Clipboard Monitor

    private func startClipboardMonitor() {
        appState.clipboardMonitor.start(interval: Constants.pollingInterval)
    }

    // MARK: - Text Recognition

    private func startTextRecognition() {
        for name in [UserDefaults.didChangeNotification, .NSProcessInfoPowerStateDidChange] {
            // Neither notification promises to arrive on the main thread.
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor in
                    self?.appState.textRecognitionService.resumeIfPossible()
                }
            }
        }
        appState.textRecognitionService.start()
    }

    // MARK: - Dock Icon

    private func configureDockIcon() {
        let showDock = UserDefaults.standard.bool(forKey: Constants.showDockIconKey)
        NSApp.setActivationPolicy(showDock ? .regular : .accessory)
    }

    // MARK: - Settings Window

    func openSettings() {
        if let settingsWindow, settingsWindow.isVisible {
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let settingsView = SettingsView(onClearHistory: { [weak self] in self?.appState.clearAll() })
        let hostingView = NSHostingView(rootView: settingsView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 380),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "General"
        window.titleVisibility = .visible
        window.contentView = hostingView
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        self.settingsWindow = window
    }

    // MARK: - Accessibility

    private func checkAccessibility() {
        if !AccessibilityHelper.isAccessibilityEnabled {
            AccessibilityHelper.requestAccessibility()
        }
    }
}
