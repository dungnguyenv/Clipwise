import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Clipwise

private final class InstantRecognizer: ImageTextRecognizing, @unchecked Sendable {
    func recognize(_ imageData: Data, timeout: TimeInterval) async -> RecognitionOutcome { .text("read") }
    func cancel() {}
}

@MainActor
final class AppStateRecognitionTests: XCTestCase {

    private var storage: StorageManager!
    private var state: AppState!
    private var savedArguments: [String: Any] = [:]

    override func setUp() async throws {
        // The test host shares the user's own settings. The argument domain outranks them
        // and is never written to disk.
        savedArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(
            savedArguments.merging([
                Constants.searchModeKey: SearchMode.mixed.rawValue,
                Constants.recognizeImageTextKey: true,
            ]) { $1 },
            forName: UserDefaults.argumentDomain
        )
        storage = StorageManager(inMemory: true)
        state = AppState(storageManager: storage, recognizer: InstantRecognizer())
    }

    override func tearDown() async throws {
        UserDefaults.standard.setVolatileDomain(savedArguments, forName: UserDefaults.argumentDomain)
        state = nil
        storage = nil
    }

    private func makeImage(_ name: String, text: String?, age: TimeInterval) -> ClipboardItem {
        let item = ClipboardItem(title: "Image", contentHash: "hash-\(name)")
        item.lastCopiedAt = Date(timeIntervalSinceNow: -age)
        item.contents = [ClipboardItemContent(type: UTType.png.identifier, value: Data([1]))]
        item.recognizedText = text
        storage.save(item)
        return item
    }

    // MARK: - Selection

    /// Return pastes the selected row, so a result arriving must not slide another item
    /// under the selection.
    func testANewMatchAboveTheSelectionKeepsTheSameItemSelected() {
        let late = makeImage("late", text: nil, age: 10)
        let first = makeImage("first", text: "invoice 1042", age: 20)
        let selected = makeImage("selected", text: "receipt 1042", age: 30)
        state.searchQuery = "1042"
        state.loadItems()
        XCTAssertEqual(state.filteredItems, [first, selected])
        state.selectedIndex = 1

        late.recognizedText = "order 1042"
        state.refreshAfterRecognition()

        XCTAssertEqual(state.filteredItems, [late, first, selected])
        XCTAssertEqual(state.selectedIndex, 2)
        XCTAssertEqual(state.matchSnippets[late.id], "order 1042")
    }

    func testSelectionStaysInRangeWhenTheSelectedItemDropsOut() {
        let first = makeImage("first", text: "invoice 1042", age: 20)
        let selected = makeImage("selected", text: "receipt 1042", age: 30)
        state.searchQuery = "1042"
        state.loadItems()
        state.selectedIndex = 1

        selected.recognizedText = "something else"
        state.refreshAfterRecognition()
        XCTAssertEqual(state.filteredItems, [first])
        XCTAssertEqual(state.selectedIndex, 0)

        first.recognizedText = "something else"
        state.refreshAfterRecognition()
        XCTAssertEqual(state.filteredItems, [])
        XCTAssertEqual(state.selectedIndex, 0)
    }

    // MARK: - Wiring

    func testACapturedImageIsRecognized() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.isLowPowerModeEnabled, "captures wait in Low Power Mode")
        let image = makeImage("captured", text: nil, age: 0)

        state.clipboardMonitor.onNewItem?(image)
        await state.textRecognitionService.waitUntilIdle()

        XCTAssertEqual(image.recognizedText, "read")
        XCTAssertEqual(state.items, [image], "the capture is listed as before")
    }

    func testAnImageSavedInTheEditorIsRecognized() async {
        let image = makeImage("edited", text: nil, age: 0)

        state.itemEditService.onImageSaved?(image)
        await state.textRecognitionService.waitUntilIdle()

        XCTAssertEqual(image.recognizedText, "read")
    }
}
