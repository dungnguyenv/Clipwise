import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Clipwise

/// `isSensitive` is what the list, the preview, search exclusion and secret expiry all
/// consult. It is the manual override when one is set and the heuristic otherwise, and
/// toggling it never leaves a redundant override behind.
@MainActor
final class SensitivityOverrideTests: XCTestCase {

    private func makeItem(_ text: String, in storage: StorageManager) -> ClipboardItem {
        let item = ClipboardItem(title: text, contentHash: "hash-\(text)")
        item.contents = [
            ClipboardItemContent(type: UTType.utf8PlainText.identifier, value: Data(text.utf8))
        ]
        storage.context.insert(item)
        return item
    }

    func testIsSensitiveFollowsHeuristicWhenNoOverride() {
        let storage = StorageManager(inMemory: true)
        XCTAssertTrue(makeItem("Xk9#mP2$vLq7", in: storage).isSensitive)
        XCTAssertFalse(makeItem("meeting notes", in: storage).isSensitive)
    }

    func testOverrideWinsOverHeuristic() {
        let storage = StorageManager(inMemory: true)
        let secret = makeItem("Xk9#mP2$vLq7", in: storage)
        let prose = makeItem("meeting notes", in: storage)

        secret.sensitivityOverride = false
        prose.sensitivityOverride = true

        XCTAssertFalse(secret.isSensitive)
        XCTAssertTrue(prose.isSensitive)
    }

    func testMarkingProseSensitiveSetsOverride() {
        let storage = StorageManager(inMemory: true)
        let prose = makeItem("meeting notes", in: storage)

        prose.toggleSensitivityOverride()

        XCTAssertEqual(prose.sensitivityOverride, true)
        XCTAssertTrue(prose.isSensitive)
    }

    func testUnmarkingADetectedSecretSetsOverrideFalse() {
        let storage = StorageManager(inMemory: true)
        let secret = makeItem("Xk9#mP2$vLq7", in: storage)

        secret.toggleSensitivityOverride()

        XCTAssertEqual(secret.sensitivityOverride, false)
        XCTAssertFalse(secret.isSensitive)
    }

    func testTogglingBackToWhatTheHeuristicSaysClearsTheOverride() {
        let storage = StorageManager(inMemory: true)
        let prose = makeItem("meeting notes", in: storage)
        let secret = makeItem("Xk9#mP2$vLq7", in: storage)

        prose.toggleSensitivityOverride()
        prose.toggleSensitivityOverride()
        secret.toggleSensitivityOverride()
        secret.toggleSensitivityOverride()

        XCTAssertNil(prose.sensitivityOverride)
        XCTAssertFalse(prose.isSensitive)
        XCTAssertNil(secret.sensitivityOverride)
        XCTAssertTrue(secret.isSensitive)
    }

    func testImageItemsCanBeMarkedSensitive() {
        let storage = StorageManager(inMemory: true)
        let image = ClipboardItem(title: "Image", contentHash: "hash-image")
        image.contents = [
            ClipboardItemContent(type: UTType.png.identifier, value: Data([0x89, 0x50, 0x4E, 0x47]))
        ]
        storage.context.insert(image)

        XCTAssertFalse(image.isSensitive, "no plain text, so the heuristic has nothing to say")
        image.toggleSensitivityOverride()
        XCTAssertTrue(image.isSensitive, "a screenshot of a secret is still a secret")
    }

    func testImageTextHoldingAKeyIsSensitiveAndTheOverrideSticks() {
        let storage = StorageManager(inMemory: true)
        let image = ClipboardItem(title: "Image", contentHash: "hash-image")
        image.contents = [
            ClipboardItemContent(type: UTType.png.identifier, value: Data([0x89, 0x50, 0x4E, 0x47]))
        ]
        image.recognizedText = "OPENAI_API_KEY=sk-" + String(repeating: "a1", count: 12)
        storage.context.insert(image)

        XCTAssertTrue(image.isSensitive)

        image.toggleSensitivityOverride()
        XCTAssertFalse(image.isSensitive)
        XCTAssertEqual(image.sensitivityOverride, false)

        image.toggleSensitivityOverride()
        XCTAssertTrue(image.isSensitive)
        XCTAssertNil(image.sensitivityOverride)
    }

    func testImageTextFactsAreNilUntilThereIsText() {
        let image = ClipboardItem(title: "Image", contentHash: "hash-image")
        XCTAssertNil(image.imageTextFacts)
        image.recognizedText = ""
        XCTAssertNil(image.imageTextFacts)
        image.recognizedText = "invoice"
        XCTAssertEqual(image.imageTextFacts?.searchable, "invoice")
    }
}
