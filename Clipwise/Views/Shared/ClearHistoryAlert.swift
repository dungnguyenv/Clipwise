import AppKit

/// The prompt behind both "Clear All" in the panel and "Clear All History" in Settings.
@MainActor
enum ClearHistoryAlert {
    /// Returns whether to go ahead and delete the `count` unpinned items.
    static func confirm(count: Int) -> Bool {
        // The panel has just been hidden; without this an app-modal alert can open behind
        // other windows and the app looks hung. See `EditorWindowController`.
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        guard count > 0 else {
            alert.messageText = "Nothing to clear"
            alert.informativeText = "There are no unpinned items. Pinned items are always kept."
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return false
        }

        alert.alertStyle = .warning
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = """
            This deletes \(count == 1 ? "1 item" : "\(count) items") and can't be undone. \
            Pinned items are kept.
            """
        alert.addButton(withTitle: "Clear History").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
