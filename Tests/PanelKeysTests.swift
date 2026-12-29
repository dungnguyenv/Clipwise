import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import Clipwise

/// ⌘P and ⌫, sent as key events to the real panel content.
@MainActor
final class PanelKeysTests: XCTestCase {
    private var panel: FloatingPanel!
    private var searchField: NSTextField!
    private var pinToggles = 0
    private var removals = 0

    override func setUp() async throws {
        let state = AppState(storageManager: StorageManager(inMemory: true))
        let hostingView = NSHostingView(
            rootView: PanelContentView(appState: state, onDismiss: {}, onOpenSettings: {}, onClearAll: {})
        )
        // Never ordered in: the panel floats above everything the user is doing.
        panel = FloatingPanel(contentView: hostingView)
        panel.isReleasedWhenClosed = false
        panel.onTogglePin = { [unowned self] in pinToggles += 1 }
        panel.onRemove = { [unowned self] in removals += 1 }
        hostingView.layoutSubtreeIfNeeded()
        searchField = try XCTUnwrap(textField(in: hostingView))
        XCTAssertTrue(panel.makeFirstResponder(searchField))
    }

    private func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { self.textField(in: $0) }.first
    }

    private func keyDown(
        _ keyCode: Int, _ characters: String, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: isRepeat, keyCode: UInt16(keyCode)
        ))
    }

    private func delete(_ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) throws -> NSEvent {
        try keyDown(kVK_Delete, "\u{7F}", modifiers, isRepeat: isRepeat)
    }

    // MARK: - ⌘P

    func testCommandPTogglesThePin() throws {
        XCTAssertTrue(panel.performKeyEquivalent(with: try keyDown(kVK_ANSI_P, "p", .command)))
        XCTAssertEqual(pinToggles, 1)
    }

    func testCommandPWorksWithCapsLockOn() throws {
        XCTAssertTrue(panel.performKeyEquivalent(with: try keyDown(kVK_ANSI_P, "P", [.command, .capsLock])))
        XCTAssertEqual(pinToggles, 1)
    }

    func testCommandShiftPIsLeftAlone() throws {
        _ = panel.performKeyEquivalent(with: try keyDown(kVK_ANSI_P, "p", [.command, .shift]))
        XCTAssertEqual(pinToggles, 0)
    }

    // MARK: - ⌫

    func testDeleteRemovesTheItemWhenTheSearchFieldIsEmpty() throws {
        panel.sendEvent(try delete())
        XCTAssertEqual(removals, 1)
    }

    func testDeleteEditsTheSearchWhileItHasText() throws {
        let editor = try XCTUnwrap(searchField.currentEditor() as? NSTextView)
        editor.insertText("ab", replacementRange: NSRange(location: NSNotFound, length: 0))

        panel.sendEvent(try delete())

        XCTAssertEqual(editor.string, "a")
        XCTAssertEqual(removals, 0)
    }

    /// Text an input method is still composing, as in Vietnamese Telex, is text too.
    func testDeleteIsLeftToTheInputMethodWhileComposing() throws {
        let editor = try XCTUnwrap(searchField.currentEditor() as? NSTextView)
        editor.setMarkedText(
            "a", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )

        panel.sendEvent(try delete())

        XCTAssertEqual(removals, 0)
    }

    /// Holding ⌫ to clear a search keeps repeating after the last character is gone.
    func testHeldDeleteDoesNotStartRemovingItems() throws {
        panel.sendEvent(try delete(isRepeat: true))
        XCTAssertEqual(removals, 0)
    }

    func testDeleteWithModifiersDoesNotRemoveItems() throws {
        for modifiers: NSEvent.ModifierFlags in [.command, .option, .control, .shift] {
            panel.sendEvent(try delete(modifiers))
        }
        XCTAssertEqual(removals, 0)
    }

    func testDeleteOutsideTheSearchFieldDoesNotRemoveItems() throws {
        panel.makeFirstResponder(nil)
        panel.sendEvent(try delete())
        XCTAssertEqual(removals, 0)
    }
}
