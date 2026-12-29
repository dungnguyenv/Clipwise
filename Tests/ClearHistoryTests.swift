import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Clipwise

/// "Clear All" can't be undone, so it asks first, and it never takes pinned items:
/// pinning is the user saying "keep this".
@MainActor
final class ClearHistoryTests: XCTestCase {

    private func makeState(unpinned: [String], pinned: [String]) -> AppState {
        let storage = StorageManager(inMemory: true)
        for (titles, isPinned) in [(unpinned, false), (pinned, true)] {
            for title in titles {
                let item = ClipboardItem(title: title, contentHash: "hash-\(title)")
                item.isPinned = isPinned
                item.contents = [
                    ClipboardItemContent(type: UTType.utf8PlainText.identifier, value: Data(title.utf8))
                ]
                storage.save(item)
            }
        }
        return AppState(storageManager: storage)
    }

    private func storedTitles(in state: AppState) throws -> Set<String> {
        Set(try state.storageManager.context.fetch(FetchDescriptor<ClipboardItem>()).map(\.title))
    }

    func testConfirmedClearDeletesOnlyUnpinnedItems() throws {
        let state = makeState(unpinned: ["a", "b"], pinned: ["keep"])
        state.confirmClearAll = { _ in true }

        state.clearAll()

        XCTAssertEqual(try storedTitles(in: state), ["keep"])
        XCTAssertEqual(state.filteredItems.map(\.title), ["keep"])
    }

    func testCancelledClearDeletesNothing() throws {
        let state = makeState(unpinned: ["a", "b"], pinned: ["keep"])
        state.confirmClearAll = { _ in false }

        state.clearAll()

        XCTAssertEqual(try storedTitles(in: state), ["a", "b", "keep"])
        XCTAssertEqual(state.filteredItems.count, 3)
    }

    /// With a search active the footer counts only the matches, but everything unpinned
    /// goes, so the prompt has to say how many that is.
    func testPromptIsGivenTheNumberOfItemsThatWouldGo() {
        let state = makeState(unpinned: ["apple", "banana", "cherry"], pinned: ["keep"])
        state.searchQuery = "banana"
        state.applySearch()
        var asked: [Int] = []
        state.confirmClearAll = { count in
            asked.append(count)
            return false
        }

        state.clearAll()

        XCTAssertEqual(asked, [3])
    }

    func testClearedItemsTakeTheirContentsWithThem() throws {
        let state = makeState(unpinned: ["a", "b"], pinned: ["keep"])
        state.confirmClearAll = { _ in true }

        state.clearAll()

        let contents = try state.storageManager.context.fetch(FetchDescriptor<ClipboardItemContent>())
        XCTAssertEqual(contents.compactMap(\.value), [Data("keep".utf8)])
    }
}
