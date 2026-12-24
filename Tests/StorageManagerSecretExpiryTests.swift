import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Clipwise

/// `purgeExpiredSecrets(olderThan:)` backs the "Remove secrets from history after"
/// setting. It removes items that are sensitive (`isSensitive`: heuristic plus manual
/// override), unpinned, and last copied before the cutoff — and nothing else.
@MainActor
final class StorageManagerSecretExpiryTests: XCTestCase {

    private let secretA = "Xk9#mP2$vLq7"
    private let secretB = "Qw3!zR8&tYb2"

    @discardableResult
    private func insertItem(
        _ text: String,
        ageInSeconds: TimeInterval,
        isPinned: Bool = false,
        override: Bool? = nil,
        in storage: StorageManager
    ) -> ClipboardItem {
        let item = ClipboardItem(title: text, contentHash: "hash-\(text)")
        item.lastCopiedAt = Date(timeIntervalSinceNow: -ageInSeconds)
        item.isPinned = isPinned
        item.sensitivityOverride = override
        item.contents = [
            ClipboardItemContent(type: UTType.utf8PlainText.identifier, value: Data(text.utf8))
        ]
        storage.context.insert(item)
        try? storage.context.save()
        return item
    }

    private func remainingTitles(in storage: StorageManager) -> Set<String> {
        Set((try? storage.context.fetch(FetchDescriptor<ClipboardItem>()))?.map(\.title) ?? [])
    }

    private func contentCount(in storage: StorageManager) -> Int {
        (try? storage.context.fetchCount(FetchDescriptor<ClipboardItemContent>())) ?? -1
    }

    private var fiveMinutesAgo: Date { Date(timeIntervalSinceNow: -300) }

    func testDeletesSensitiveItemsOlderThanCutoffAndKeepsFreshOnes() {
        let storage = StorageManager(inMemory: true)
        insertItem(secretA, ageInSeconds: 600, in: storage)
        insertItem(secretB, ageInSeconds: 10, in: storage)

        let removed = storage.purgeExpiredSecrets(olderThan: fiveMinutesAgo)

        XCTAssertEqual(removed, 1)
        XCTAssertEqual(remainingTitles(in: storage), [secretB])
    }

    func testLeavesNonSensitiveItemsAloneHoweverOld() {
        let storage = StorageManager(inMemory: true)
        insertItem("meeting notes from last week", ageInSeconds: 6000, in: storage)

        let removed = storage.purgeExpiredSecrets(olderThan: fiveMinutesAgo)

        XCTAssertEqual(removed, 0)
        XCTAssertEqual(remainingTitles(in: storage), ["meeting notes from last week"])
    }

    func testPinnedSecretsAreExempt() {
        let storage = StorageManager(inMemory: true)
        insertItem(secretA, ageInSeconds: 600, isPinned: true, in: storage)

        let removed = storage.purgeExpiredSecrets(olderThan: fiveMinutesAgo)

        XCTAssertEqual(removed, 0)
        XCTAssertEqual(remainingTitles(in: storage), [secretA])
    }

    func testHonoursManualMarksInBothDirections() {
        let storage = StorageManager(inMemory: true)
        insertItem("marked by hand", ageInSeconds: 600, override: true, in: storage)
        insertItem(secretA, ageInSeconds: 600, override: false, in: storage)

        let removed = storage.purgeExpiredSecrets(olderThan: fiveMinutesAgo)

        XCTAssertEqual(removed, 1)
        XCTAssertEqual(remainingTitles(in: storage), [secretA])
    }

    func testExpiredSecretsTakeTheirContentsWithThem() {
        let storage = StorageManager(inMemory: true)
        insertItem(secretA, ageInSeconds: 600, in: storage)
        insertItem("kept", ageInSeconds: 600, in: storage)
        XCTAssertEqual(contentCount(in: storage), 2)

        storage.purgeExpiredSecrets(olderThan: fiveMinutesAgo)

        XCTAssertEqual(contentCount(in: storage), 1, "cascade delete must remove the secret's content rows")
    }

    func testNothingToPurgeIsANoOp() {
        let storage = StorageManager(inMemory: true)

        XCTAssertEqual(storage.purgeExpiredSecrets(olderThan: fiveMinutesAgo), 0)
    }

    /// If expiry followed image text, the launch scan would delete old screenshots within
    /// a minute of reading them, before the user had seen them flagged.
    func testImageTextNeverExpiresAnImageButAManualMarkDoes() {
        let storage = StorageManager(inMemory: true)
        for (title, override) in [("flagged by text", nil), ("marked by hand", true)] as [(String, Bool?)] {
            let image = ClipboardItem(title: title, contentHash: "hash-\(title)")
            image.lastCopiedAt = Date(timeIntervalSinceNow: -600)
            image.sensitivityOverride = override
            image.recognizedText = "sk-" + String(repeating: "a1", count: 12)
            image.contents = [ClipboardItemContent(type: UTType.png.identifier, value: Data([1, 2, 3]))]
            storage.context.insert(image)
            XCTAssertTrue(image.isSensitive, title)
        }
        try? storage.context.save()

        let removed = storage.purgeExpiredSecrets(olderThan: fiveMinutesAgo)

        XCTAssertEqual(removed, 1)
        XCTAssertEqual(remainingTitles(in: storage), ["flagged by text"])
    }
}
