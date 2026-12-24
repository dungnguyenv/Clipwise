import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Clipwise

/// Search must not become a side channel around the password mask. The list shows a
/// concealed item as `••••••••`, but `SearchEngine` matches against the real title —
/// so with the mask on, typing a query one character at a time would confirm the
/// secret's prefix by whether the masked row stays in the results. Concealed items
/// therefore drop out of search entirely while "Hide passwords & secrets" is on.
@MainActor
final class AppStateSearchTests: XCTestCase {

    private func makeItem(_ text: String, in storage: StorageManager) -> ClipboardItem {
        let item = ClipboardItem(title: text, contentHash: "hash-\(text)")
        item.contents = [
            ClipboardItemContent(type: UTType.utf8PlainText.identifier, value: Data(text.utf8))
        ]
        storage.context.insert(item)
        return item
    }

    func testDefaultStorageStaysInMemoryUnderTests() {
        let configurations = AppState().storageManager.container.configurations

        XCTAssertTrue(configurations.allSatisfy(\.isStoredInMemoryOnly), "tests must never open the real history")
    }

    func testSearchableItemsDropConcealedItemsWhileHidingPasswords() {
        let storage = StorageManager(inMemory: true)
        let prose = makeItem("meeting notes for monday", in: storage)
        let secret = makeItem("Xk9#mP2$vLq7", in: storage)

        let searchable = AppState.searchableItems([prose, secret], hidePasswords: true)

        XCTAssertEqual(searchable.map(\.id), [prose.id])
    }

    func testSearchableItemsKeepEverythingWhenNotHidingPasswords() {
        let storage = StorageManager(inMemory: true)
        let prose = makeItem("meeting notes for monday", in: storage)
        let secret = makeItem("Xk9#mP2$vLq7", in: storage)

        let searchable = AppState.searchableItems([prose, secret], hidePasswords: false)

        XCTAssertEqual(searchable.map(\.id), [prose.id, secret.id])
    }

    func testSearchableItemsHonourManualSensitivityMarks() {
        let storage = StorageManager(inMemory: true)
        let markedProse = makeItem("meeting notes for monday", in: storage)
        let unmarkedSecret = makeItem("Xk9#mP2$vLq7", in: storage)
        markedProse.sensitivityOverride = true
        unmarkedSecret.sensitivityOverride = false

        let searchable = AppState.searchableItems([markedProse, unmarkedSecret], hidePasswords: true)

        XCTAssertEqual(searchable.map(\.id), [unmarkedSecret.id])
    }

    private func makeImage(_ recognizedText: String, in storage: StorageManager) -> ClipboardItem {
        let item = ClipboardItem(title: "Image", contentHash: "hash-\(recognizedText)")
        item.contents = [ClipboardItemContent(type: UTType.png.identifier, value: Data([1]))]
        item.recognizedText = recognizedText
        storage.context.insert(item)
        return item
    }

    func testSearchableItemsDropAnImageWhoseTextHoldsAKey() {
        let storage = StorageManager(inMemory: true)
        let invoice = makeImage("invoice #1042", in: storage)
        let key = makeImage("ghp_" + String(repeating: "a1", count: 12), in: storage)

        XCTAssertEqual(AppState.searchableItems([invoice, key], hidePasswords: true).map(\.id), [invoice.id])
        XCTAssertEqual(AppState.searchableItems([invoice, key], hidePasswords: false).map(\.id), [invoice.id, key.id])
    }

    func testMatchSnippetsFollowTheQuery() {
        let storage = StorageManager(inMemory: true)
        let image = makeImage("invoice #1042", in: storage)
        let state = AppState(storageManager: storage)
        XCTAssertEqual(state.matchSnippets, [:])

        // A query every search mode finds: the test host shares the user's own settings.
        state.searchQuery = "1042"
        state.applySearch()
        XCTAssertEqual(state.matchSnippets, [image.id: "invoice #1042"])

        state.searchQuery = ""
        state.applySearch()
        XCTAssertEqual(state.matchSnippets, [:])
    }
}
