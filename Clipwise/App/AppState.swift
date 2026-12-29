import AppKit
import Foundation

@MainActor
@Observable
final class AppState {
    var items: [ClipboardItem] = []
    var searchQuery: String = ""
    var filteredItems: [ClipboardItem] = []
    /// For rows found through their image's text, the text around the match.
    private(set) var matchSnippets: [UUID: String] = [:]
    var selectedIndex: Int = 0
    var isPanelVisible: Bool = false
    var hoveredItemID: UUID?

    /// Item to preview: hovered item takes priority, otherwise selected item
    var previewItem: ClipboardItem? {
        if let hoveredID = hoveredItemID {
            return filteredItems.first { $0.id == hoveredID }
        }
        guard !filteredItems.isEmpty, selectedIndex < filteredItems.count else { return nil }
        return filteredItems[selectedIndex]
    }

    /// The app that was active before the panel was shown (paste target)
    var previousApp: NSRunningApplication?

    let storageManager: StorageManager
    let clipboardMonitor: ClipboardMonitor
    let appFilterService: AppFilterService
    let pasteService: PasteService
    let searchEngine: SearchEngine
    let itemEditService: ItemEditService
    let textRecognitionService: TextRecognitionService

    /// Both parameters are for tests. Unit tests host inside the app, where
    /// `ClipwiseApp.body` can still fall back to a bare `AppState()`; opening the real
    /// store there would run test code, and any schema change under test, against the
    /// user's actual history.
    init(storageManager: StorageManager? = nil, recognizer: ImageTextRecognizing? = nil) {
        let storage = storageManager
            ?? StorageManager(inMemory: NSClassFromString("XCTestCase") != nil)
        let filter = AppFilterService()

        self.storageManager = storage
        self.appFilterService = filter
        self.clipboardMonitor = ClipboardMonitor(storageManager: storage, appFilterService: filter)
        self.pasteService = PasteService()
        self.searchEngine = SearchEngine()
        self.itemEditService = ItemEditService(storageManager: storage)
        self.textRecognitionService = TextRecognitionService(
            storageManager: storage,
            recognizer: recognizer ?? HelperImageTextRecognizer(),
            isEnabled: { UserDefaults.standard.bool(forKey: Constants.recognizeImageTextKey) },
            isLowPowerMode: { ProcessInfo.processInfo.isLowPowerModeEnabled }
        )

        // Register defaults
        UserDefaults.standard.register(defaults: [
            Constants.historyLimitKey: Constants.defaultHistoryLimit,
            Constants.searchModeKey: SearchMode.mixed.rawValue,
            Constants.showDockIconKey: true,
            Constants.hidePasswordsKey: true,
            Constants.secretExpiryMinutesKey: 0,
            Constants.recognizeImageTextKey: true,
        ])

        loadItems()

        clipboardMonitor.onNewItem = { [weak self] item in
            self?.loadItems()
            self?.textRecognitionService.enqueue(item)
        }
        // Even in Low Power Mode, so a cropped screenshot of a key is not left unmasked.
        itemEditService.onImageSaved = { [weak self] item in
            self?.textRecognitionService.enqueue(item, evenInLowPowerMode: true)
        }
        textRecognitionService.onRecognized = { [weak self] in
            self?.refreshAfterRecognition()
        }
    }

    func loadItems() {
        purgeExpiredSecrets()
        let limit = UserDefaults.standard.integer(forKey: Constants.historyLimitKey)
        items = storageManager.fetchAll(limit: limit > 0 ? limit : Constants.defaultHistoryLimit)
        applySearch()
    }

    func applySearch() {
        let modeString = UserDefaults.standard.string(forKey: Constants.searchModeKey) ?? SearchMode.mixed.rawValue
        let mode = SearchMode(rawValue: modeString) ?? .mixed

        var snippets: [UUID: String] = [:]
        if searchQuery.isEmpty {
            // Show pinned items first, then by date
            filteredItems = items.sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return lhs.lastCopiedAt > rhs.lastCopiedAt
            }
        } else {
            let hidePasswords = UserDefaults.standard.bool(forKey: Constants.hidePasswordsKey)
            let searchable = Self.searchableItems(items, hidePasswords: hidePasswords)
            let results = searchEngine.search(query: searchQuery, in: searchable, mode: mode)
            filteredItems = results.map(\.item)
            for result in results {
                snippets[result.id] = result.snippet
            }
        }
        matchSnippets = snippets

        // Reset selection
        selectedIndex = 0
    }

    /// Re-runs the search for a newly recognised image without moving the selection off
    /// the item it is on: Return pastes the selected row, and the user did nothing to
    /// change it. Without a query the list does not depend on image text.
    func refreshAfterRecognition() {
        guard !searchQuery.isEmpty else { return }
        keepingSelection { applySearch() }
    }

    /// Runs `update`, which moves the selection to the top, then puts it back on the item
    /// it was on or, if that item is gone, on the row that took its place.
    private func keepingSelection(during update: () -> Void) {
        let previousIndex = selectedIndex
        let selectedID = filteredItems.indices.contains(previousIndex) ? filteredItems[previousIndex].id : nil

        update()

        selectedIndex = filteredItems.firstIndex { $0.id == selectedID }
            ?? min(previousIndex, max(filteredItems.count - 1, 0))
    }

    /// The items a non-empty search may match. While "Hide passwords & secrets" is on,
    /// concealed items are left out entirely: the list shows them as `••••••••`, but
    /// `SearchEngine` matches the real title, so letting them through would confirm a
    /// hidden secret one character at a time by whether the masked row survives each
    /// keystroke. They still appear in the unfiltered list, where the mask does its job.
    static func searchableItems(_ items: [ClipboardItem], hidePasswords: Bool) -> [ClipboardItem] {
        guard hidePasswords else { return items }
        return items.filter { !$0.isSensitive }
    }

    // MARK: - Secret Expiry

    private var secretExpiryTimer: Timer?

    /// Removes sensitive items older than the "Remove secrets from history after"
    /// setting. 0 (Never) is a no-op. Returns how many were removed.
    @discardableResult
    func purgeExpiredSecrets() -> Int {
        let minutes = UserDefaults.standard.integer(forKey: Constants.secretExpiryMinutesKey)
        guard minutes > 0 else { return 0 }
        let cutoff = Date(timeIntervalSinceNow: -TimeInterval(minutes) * 60)
        return storageManager.purgeExpiredSecrets(olderThan: cutoff)
    }

    /// Sweeps on a timer so a secret doesn't outlive its expiry just because nothing
    /// happened: `loadItems` purges too, which covers every panel open and every
    /// capture, but a secret copied and then left alone would otherwise sit on disk
    /// until the next one of those.
    func startSecretExpirySweep(interval: TimeInterval = 60) {
        secretExpiryTimer?.invalidate()
        secretExpiryTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.purgeExpiredSecrets() > 0 else { return }
                // Only when something actually went: `loadItems` re-runs the search
                // and resets the selection, which would be disruptive on every tick
                // while the panel is open.
                self.loadItems()
            }
        }
    }

    var onDismissPanel: (() -> Void)?
    var onOpenEditor: ((ClipboardItem) -> Void)?

    func editItem(at index: Int) {
        guard index >= 0, index < filteredItems.count else { return }
        let item = filteredItems[index]
        guard item.isEditable else { return }
        onOpenEditor?(item)
    }

    func selectAndPaste() {
        guard !filteredItems.isEmpty, selectedIndex < filteredItems.count else { return }
        let item = filteredItems[selectedIndex]

        // Update item: move to top of list and reset time
        item.lastCopiedAt = Date()
        item.numberOfCopies += 1
        try? storageManager.context.save()

        pasteService.paste(item, to: previousApp, dismissPanel: onDismissPanel)
    }

    func deleteItem(at index: Int) {
        guard index < filteredItems.count else { return }
        let item = filteredItems[index]
        keepingSelection {
            storageManager.delete(item)
            loadItems()
        }
    }

    /// ⌫ in the panel. Returns `false` if there was nothing it may remove. Pinned items
    /// are exempt: the top one is selected whenever the panel opens, so one ⌫ too many
    /// after clearing a search would delete it with no way back.
    func removeSelectedItem() -> Bool {
        guard filteredItems.indices.contains(selectedIndex), !filteredItems[selectedIndex].isPinned else {
            return false
        }
        deleteItem(at: selectedIndex)
        return true
    }

    func togglePin(at index: Int) {
        guard index < filteredItems.count else { return }
        let item = filteredItems[index]
        storageManager.togglePin(item)
        keepingSelection { applySearch() }
    }

    /// Flips the manual sensitivity mark on a row. Re-runs the search afterwards: with
    /// "Hide passwords & secrets" on, a freshly marked item must drop out of the
    /// current results (see `searchableItems`) and an unmarked one must come back.
    func toggleSensitivity(at index: Int) {
        guard index < filteredItems.count else { return }
        let item = filteredItems[index]
        storageManager.toggleSensitivity(item)
        applySearch()
    }

    /// Asks whether to delete that many items. Replaced in tests.
    var confirmClearAll: (_ count: Int) -> Bool = ClearHistoryAlert.confirm

    /// Deletes every unpinned item, not just the ones a search is showing, after asking.
    func clearAll() {
        guard confirmClearAll(storageManager.unpinnedCount()) else { return }
        storageManager.deleteUnpinned()
        loadItems()
    }

    func moveSelection(by offset: Int) {
        let newIndex = selectedIndex + offset
        if newIndex >= 0, newIndex < filteredItems.count {
            selectedIndex = newIndex
        }
    }
}
