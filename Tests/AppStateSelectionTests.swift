import UniformTypeIdentifiers
import XCTest
@testable import Clipwise

/// What ⌘P and ⌫ do to the list. Both act on the selected row and can't be undone by
/// pressing them again if the selection has moved to another item in the meantime.
@MainActor
final class AppStateSelectionTests: XCTestCase {

    /// Titles in list order: pinned items first, then newest first.
    private func makeState(pinned: [String] = [], unpinned: [String]) -> AppState {
        let storage = StorageManager(inMemory: true)
        for (index, title) in (pinned + unpinned).enumerated() {
            let item = ClipboardItem(title: title, contentHash: "hash-\(title)")
            item.isPinned = index < pinned.count
            item.lastCopiedAt = Date(timeIntervalSinceNow: -TimeInterval(index) * 10)
            item.contents = [
                ClipboardItemContent(type: UTType.utf8PlainText.identifier, value: Data(title.utf8))
            ]
            storage.save(item)
        }
        return AppState(storageManager: storage)
    }

    private func titles(_ state: AppState) -> [String] { state.filteredItems.map(\.title) }

    private func selectedTitle(_ state: AppState) -> String? {
        state.filteredItems.indices.contains(state.selectedIndex)
            ? state.filteredItems[state.selectedIndex].title : nil
    }

    func testRemovingTheSelectedItemSelectsTheNextOne() {
        let state = makeState(unpinned: ["a", "b", "c"])
        state.selectedIndex = 1

        XCTAssertTrue(state.removeSelectedItem())

        XCTAssertEqual(titles(state), ["a", "c"])
        XCTAssertEqual(selectedTitle(state), "c")
    }

    func testRemovingTheLastRowSelectsTheNewLastRow() {
        let state = makeState(unpinned: ["a", "b", "c"])
        state.selectedIndex = 2

        XCTAssertTrue(state.removeSelectedItem())

        XCTAssertEqual(selectedTitle(state), "b")
    }

    func testRemovingLeavesPinnedItemsAlone() {
        let state = makeState(pinned: ["keep"], unpinned: ["a"])

        XCTAssertFalse(state.removeSelectedItem())

        XCTAssertEqual(titles(state), ["keep", "a"])
    }

    func testRemovingFromAnEmptyListDoesNothing() {
        XCTAssertFalse(makeState(unpinned: []).removeSelectedItem())
    }

    func testDeletingAnotherRowKeepsTheSelectionOnItsItem() {
        let state = makeState(unpinned: ["a", "b", "c"])
        state.selectedIndex = 2

        state.deleteItem(at: 0)

        XCTAssertEqual(selectedTitle(state), "c")
    }

    /// Otherwise a second ⌘P would unpin whichever item is at the top.
    func testPinningKeepsTheSelectionOnTheItem() {
        let state = makeState(pinned: ["p"], unpinned: ["a", "b", "c"])
        state.selectedIndex = 3

        state.togglePin(at: state.selectedIndex)
        XCTAssertEqual(titles(state), ["p", "c", "a", "b"])
        XCTAssertEqual(selectedTitle(state), "c")

        state.togglePin(at: state.selectedIndex)
        XCTAssertEqual(titles(state), ["p", "a", "b", "c"])
        XCTAssertEqual(selectedTitle(state), "c")
    }
}
