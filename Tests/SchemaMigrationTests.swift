import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Clipwise

/// The `ClipboardItem` / `ClipboardItemContent` schema exactly as it shipped before
/// `sensitivityOverride` existed. Top-level and nested in a `VersionedSchema` so the
/// entity names match the live models while the types stay distinct from them.
enum ClipwiseLegacySchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [ClipboardItem.self, ClipboardItemContent.self] }

    @Model
    final class ClipboardItem {
        @Attribute(.unique) var id: UUID
        var title: String
        var firstCopiedAt: Date
        var lastCopiedAt: Date
        var numberOfCopies: Int
        var isPinned: Bool
        var sourceAppBundleID: String?
        var sourceAppName: String?
        var contentHash: String

        @Relationship(deleteRule: .cascade, inverse: \ClipboardItemContent.item)
        var contents: [ClipboardItemContent] = []

        init(title: String, contentHash: String) {
            self.id = UUID()
            self.title = title
            self.firstCopiedAt = Date()
            self.lastCopiedAt = Date()
            self.numberOfCopies = 1
            self.isPinned = false
            self.contentHash = contentHash
        }
    }

    @Model
    final class ClipboardItemContent {
        var type: String
        var value: Data?
        var item: ClipboardItem?

        init(type: String, value: Data?) {
            self.type = type
            self.value = value
        }
    }
}

/// The schema as it stood before `recognizedText` existed: V1 plus `sensitivityOverride`.
enum ClipwiseLegacySchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] { [ClipboardItem.self, ClipboardItemContent.self] }

    @Model
    final class ClipboardItem {
        @Attribute(.unique) var id: UUID
        var title: String
        var firstCopiedAt: Date
        var lastCopiedAt: Date
        var numberOfCopies: Int
        var isPinned: Bool
        var sourceAppBundleID: String?
        var sourceAppName: String?
        var contentHash: String
        var sensitivityOverride: Bool?

        @Relationship(deleteRule: .cascade, inverse: \ClipboardItemContent.item)
        var contents: [ClipboardItemContent] = []

        init(title: String, contentHash: String) {
            self.id = UUID()
            self.title = title
            self.firstCopiedAt = Date()
            self.lastCopiedAt = Date()
            self.numberOfCopies = 1
            self.isPinned = false
            self.contentHash = contentHash
        }
    }

    @Model
    final class ClipboardItemContent {
        var type: String
        var value: Data?
        var item: ClipboardItem?

        init(type: String, value: Data?) {
            self.type = type
            self.value = value
        }
    }
}

/// The schema as it stood before `maskedUntilRead` existed: V2 plus `recognizedText`.
enum ClipwiseLegacySchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] { [ClipboardItem.self, ClipboardItemContent.self] }

    @Model
    final class ClipboardItem {
        @Attribute(.unique) var id: UUID
        var title: String
        var firstCopiedAt: Date
        var lastCopiedAt: Date
        var numberOfCopies: Int
        var isPinned: Bool
        var sourceAppBundleID: String?
        var sourceAppName: String?
        var contentHash: String
        var sensitivityOverride: Bool?
        var recognizedText: String?

        @Relationship(deleteRule: .cascade, inverse: \ClipboardItemContent.item)
        var contents: [ClipboardItemContent] = []

        init(title: String, contentHash: String) {
            self.id = UUID()
            self.title = title
            self.firstCopiedAt = Date()
            self.lastCopiedAt = Date()
            self.numberOfCopies = 1
            self.isPinned = false
            self.contentHash = contentHash
        }
    }

    @Model
    final class ClipboardItemContent {
        var type: String
        var value: Data?
        var item: ClipboardItem?

        init(type: String, value: Data?) {
            self.type = type
            self.value = value
        }
    }
}

/// `ClipboardItem` gained `sensitivityOverride` after the app had shipped. `StorageManager`
/// recovers from a store it cannot open by *deleting it*, so a schema change SwiftData
/// cannot migrate in place silently wipes the user's history on first launch. This opens
/// a store written with the pre-`sensitivityOverride` schema using the current one and
/// checks the data survives — the guard that keeps "add a field" from becoming "lose
/// everything". Any future `@Model` change should extend this file the same way.
@MainActor
final class SchemaMigrationTests: XCTestCase {

    /// Writes one item through the legacy schema. Kept in its own function so the
    /// legacy `ModelContainer` is released before the current schema opens the file.
    private func writeLegacyStore(at url: URL) throws {
        let schema = Schema(versionedSchema: ClipwiseLegacySchemaV1.self)
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(schema: schema, url: url)
        )
        let context = ModelContext(container)
        let item = ClipwiseLegacySchemaV1.ClipboardItem(title: "hello", contentHash: "hash")
        item.contents = [
            ClipwiseLegacySchemaV1.ClipboardItemContent(
                type: UTType.utf8PlainText.identifier,
                value: Data("hello".utf8)
            )
        ]
        context.insert(item)
        try context.save()
    }

    func testStoreWrittenBeforeSensitivityOverrideOpensAndKeepsItsData() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "clipwise-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "Clipwise.store")

        try writeLegacyStore(at: url)

        let current = Schema([ClipboardItem.self, ClipboardItemContent.self])
        let container = try ModelContainer(
            for: current,
            configurations: ModelConfiguration(schema: current, url: url)
        )
        let items = try ModelContext(container).fetch(FetchDescriptor<ClipboardItem>())

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.title, "hello")
        XCTAssertEqual(items.first?.plainText, "hello", "the contents relationship must survive too")
        XCTAssertNil(items.first?.sensitivityOverride, "a migrated item falls back to the heuristic")
    }

    private func writeLegacyV2Store(at url: URL) throws {
        let schema = Schema(versionedSchema: ClipwiseLegacySchemaV2.self)
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(schema: schema, url: url)
        )
        let context = ModelContext(container)
        let item = ClipwiseLegacySchemaV2.ClipboardItem(title: "Image", contentHash: "hash")
        item.sensitivityOverride = true
        item.contents = [
            ClipwiseLegacySchemaV2.ClipboardItemContent(type: UTType.png.identifier, value: Data([1, 2, 3]))
        ]
        context.insert(item)
        try context.save()
    }

    func testStoreWrittenBeforeRecognizedTextOpensAndKeepsItsData() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "clipwise-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "Clipwise.store")

        try writeLegacyV2Store(at: url)

        let current = Schema([ClipboardItem.self, ClipboardItemContent.self])
        let container = try ModelContainer(
            for: current,
            configurations: ModelConfiguration(schema: current, url: url)
        )
        let items = try ModelContext(container).fetch(FetchDescriptor<ClipboardItem>())

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.sensitivityOverride, true)
        XCTAssertEqual(items.first?.imageData, Data([1, 2, 3]))
        XCTAssertNil(items.first?.recognizedText, "a migrated image is queued for recognition")
    }

    private func writeLegacyV3Store(at url: URL) throws {
        let schema = Schema(versionedSchema: ClipwiseLegacySchemaV3.self)
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(schema: schema, url: url)
        )
        let context = ModelContext(container)
        let item = ClipwiseLegacySchemaV3.ClipboardItem(title: "Image", contentHash: "hash")
        item.sensitivityOverride = true
        item.recognizedText = "invoice"
        item.contents = [
            ClipwiseLegacySchemaV3.ClipboardItemContent(type: UTType.png.identifier, value: Data([1, 2, 3]))
        ]
        context.insert(item)
        try context.save()
    }

    func testStoreWrittenBeforeMaskedUntilReadOpensAndKeepsItsData() throws {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "clipwise-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "Clipwise.store")

        try writeLegacyV3Store(at: url)

        let current = Schema([ClipboardItem.self, ClipboardItemContent.self])
        let container = try ModelContainer(
            for: current,
            configurations: ModelConfiguration(schema: current, url: url)
        )
        let items = try ModelContext(container).fetch(FetchDescriptor<ClipboardItem>())

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.sensitivityOverride, true)
        XCTAssertEqual(items.first?.recognizedText, "invoice")
        XCTAssertNil(items.first?.maskedUntilRead)
        XCTAssertEqual(items.first?.imageData, Data([1, 2, 3]))
    }
}
