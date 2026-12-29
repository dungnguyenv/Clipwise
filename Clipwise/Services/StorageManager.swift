import Foundation
import SwiftData

@MainActor
final class StorageManager {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init(inMemory: Bool = false) {
        let schema = Schema([ClipboardItem.self, ClipboardItemContent.self])
        let config = ModelConfiguration(
            "Clipwise",
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            allowsSave: true
        )

        do {
            container = try ModelContainer(for: schema, configurations: config)
        } catch {
            // Never delete real on-disk history to recover an in-memory store — there is
            // nothing on disk to be corrupted in the first place, so a failure here is a
            // genuine bug, not the "stale schema" case this recovery exists for.
            guard !inMemory else {
                fatalError("[Clipwise] Failed to create in-memory ModelContainer: \(error)")
            }
            NSLog("[Clipwise] ModelContainer failed: \(error). Deleting old store and retrying...")
            Self.deleteExistingStore(name: "Clipwise")
            do {
                container = try ModelContainer(for: schema, configurations: config)
            } catch {
                fatalError("[Clipwise] Failed to create ModelContainer after reset: \(error)")
            }
        }
    }

    private static func deleteExistingStore(name: String) {
        guard let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first else {
            NSLog("[Clipwise] Could not find Application Support directory")
            return
        }

        let possibleDirs = [
            appSupport.appending(path: "default"),
            appSupport,
        ]
        let fm = FileManager.default
        for dir in possibleDirs {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for file in files where file.lastPathComponent.contains(name) ||
                file.lastPathComponent.hasSuffix(".store-shm") ||
                file.lastPathComponent.hasSuffix(".store-wal") {
                do {
                    try fm.removeItem(at: file)
                    NSLog("[Clipwise] Deleted: \(file.path)")
                } catch {
                    NSLog("[Clipwise] Failed to delete \(file.path): \(error)")
                }
            }
        }
    }

    // MARK: - CRUD

    func save(_ item: ClipboardItem) {
        context.insert(item)
        do {
            try context.save()
        } catch {
            NSLog("[Clipwise] Failed to save item: \(error)")
        }
    }

    func delete(_ item: ClipboardItem) {
        context.delete(item)
        do {
            try context.save()
        } catch {
            NSLog("[Clipwise] Failed to delete item: \(error)")
        }
    }

    func unpinnedCount() -> Int {
        let descriptor = FetchDescriptor<ClipboardItem>(predicate: #Predicate { !$0.isPinned })
        return (try? context.fetchCount(descriptor)) ?? 0
    }

    func deleteUnpinned() {
        do {
            let items = try context.fetch(FetchDescriptor<ClipboardItem>(predicate: #Predicate { !$0.isPinned }))
            for item in items {
                context.delete(item)
            }
            try context.save()
            NSLog("[Clipwise] Cleared clipboard history (\(items.count) unpinned items)")
        } catch {
            NSLog("[Clipwise] Failed to clear history: \(error)")
        }
    }

    /// Every pinned item plus the newest `limit` unpinned ones, newest first. Two fetches
    /// because one `fetchLimit` over both would drop a pinned item once enough newer ones
    /// arrive: still in the store, but never listed or searched. Same rule as
    /// `enforceHistoryLimit`: pinned items don't count against the limit.
    func fetchAll(limit: Int = 200) -> [ClipboardItem] {
        let newestFirst = [SortDescriptor(\ClipboardItem.lastCopiedAt, order: .reverse)]
        let pinned = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.isPinned },
            sortBy: newestFirst
        )
        var unpinned = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { !$0.isPinned },
            sortBy: newestFirst
        )
        unpinned.fetchLimit = limit
        do {
            return try (context.fetch(pinned) + context.fetch(unpinned))
                .sorted { $0.lastCopiedAt > $1.lastCopiedAt }
        } catch {
            NSLog("[Clipwise] Failed to fetch items: \(error)")
            return []
        }
    }

    func findByHash(_ hash: String) -> ClipboardItem? {
        let descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.contentHash == hash }
        )
        return try? context.fetch(descriptor).first
    }

    // MARK: - Text Recognition

    /// `nil` when the item has been deleted. Not `context.model(for:)`, which returns an
    /// unusable object in that case.
    func item(withID id: PersistentIdentifier) -> ClipboardItem? {
        var descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.persistentModelID == id }
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Items with no recognition result yet, newest first. Includes items that are not
    /// images: telling them apart means loading their contents, which is what fetching
    /// only identifiers avoids.
    func identifiersAwaitingRecognition() -> [PersistentIdentifier] {
        var descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.recognizedText == nil },
            sortBy: [SortDescriptor(\.lastCopiedAt, order: .reverse)]
        )
        // `fetchIdentifiers` throws when asked to sort pending changes.
        descriptor.includePendingChanges = false
        do {
            return try context.fetchIdentifiers(descriptor)
        } catch {
            NSLog("[Clipwise] Failed to list items awaiting recognition: \(error)")
            return []
        }
    }

    // MARK: - History Limit

    /// Trims unpinned history down to `limit`, oldest first. Pinned items are exempt
    /// and are not counted against the limit.
    ///
    /// Runs after *every* clipboard capture, which is why it counts before it fetches.
    /// Materialising the whole table just to evaluate `count - limit` made the cost of
    /// each copy scale with the user's history size, and the steady state — already at
    /// the limit, one new item arrives — then paid for hundreds of hydrated objects in
    /// order to delete exactly one. `fetchCount` answers that question without building
    /// any, so the subsequent fetch is bounded by the excess rather than the history.
    func enforceHistoryLimit(_ limit: Int) {
        var descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { !$0.isPinned },
            sortBy: [SortDescriptor(\.lastCopiedAt, order: .forward)]
        )
        guard let total = try? context.fetchCount(descriptor) else { return }
        let excess = total - limit
        guard excess > 0 else { return }

        // Ascending sort + fetchLimit selects precisely the `excess` oldest items.
        descriptor.fetchLimit = excess
        guard let expired = try? context.fetch(descriptor) else { return }
        for item in expired {
            context.delete(item)
        }
        do {
            try context.save()
        } catch {
            NSLog("[Clipwise] Failed to enforce history limit: \(error)")
        }
    }

    // MARK: - Secret Expiry

    /// Deletes unpinned sensitive items last copied before `cutoff`; returns how many.
    /// The rule (`ClipboardItem.expiresAsSecret`) is computed, not stored, so the
    /// predicate can only narrow by date and pin state and the check runs on the fetched
    /// candidates. It is not `isSensitive`: a key found in an image's text masks the
    /// image but never deletes it. Pinned items
    /// are exempt for the same reason they are exempt from the history limit: pinning
    /// is the user saying "keep this".
    @discardableResult
    func purgeExpiredSecrets(olderThan cutoff: Date) -> Int {
        let descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.lastCopiedAt < cutoff && !$0.isPinned }
        )
        guard let candidates = try? context.fetch(descriptor) else { return 0 }
        let expired = candidates.filter(\.expiresAsSecret)
        guard !expired.isEmpty else { return 0 }
        for item in expired {
            context.delete(item)
        }
        do {
            try context.save()
        } catch {
            NSLog("[Clipwise] Failed to purge expired secrets: \(error)")
            return 0
        }
        return expired.count
    }

    func togglePin(_ item: ClipboardItem) {
        item.isPinned.toggle()
        do {
            try context.save()
        } catch {
            NSLog("[Clipwise] Failed to toggle pin: \(error)")
        }
    }

    func toggleSensitivity(_ item: ClipboardItem) {
        item.toggleSensitivityOverride()
        do {
            try context.save()
        } catch {
            NSLog("[Clipwise] Failed to toggle sensitivity: \(error)")
        }
    }
}
