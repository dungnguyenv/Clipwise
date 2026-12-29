import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import Clipwise

/// "Play sound on paste" was once a toggle that nothing read.
@MainActor
final class PasteSoundTests: XCTestCase {

    /// Overrides the setting for this process only. Writing it would change the user's own:
    /// the test host shares their settings.
    private func setPlaySoundOnPaste(_ isOn: Bool) {
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(
            original.merging([Constants.playSoundOnPasteKey: isOn]) { $1 }, forName: domain
        )
        addTeardownBlock {
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
    }

    /// Pastes one item and returns what happened, in order.
    private func eventsWhilePasting() async -> [String] {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let storage = StorageManager(inMemory: true)
        let item = ClipboardItem(title: "hello", contentHash: "hash")
        item.contents = [ClipboardItemContent(type: UTType.utf8PlainText.identifier, value: Data("hello".utf8))]
        storage.save(item)

        let events = Events()
        let service = PasteService(
            pasteboard: pasteboard,
            pressCommandV: { events.append("paste"); return true },
            playSound: { events.append("sound") }
        )
        await service.paste(item, to: nil, dismissPanel: nil)?.value
        return events.all
    }

    func testPlaysOneSoundAfterPastingWhenTurnedOn() async {
        setPlaySoundOnPaste(true)
        let events = await eventsWhilePasting()
        XCTAssertEqual(events, ["paste", "sound"])
    }

    func testStaysSilentWhenTurnedOff() async {
        setPlaySoundOnPaste(false)
        let events = await eventsWhilePasting()
        XCTAssertEqual(events, ["paste"])
    }
}

/// `pressCommandV` runs off the main thread.
private final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [String] = []

    var all: [String] { lock.withLock { events } }
    func append(_ event: String) { lock.withLock { events.append(event) } }
}
