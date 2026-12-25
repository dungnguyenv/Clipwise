import Foundation
import SwiftData

/// Reads the text of images in the history, one at a time, and stores it in
/// `ClipboardItem.recognizedText`. New captures go first, then existing images, newest
/// first. The queue holds identifiers only and loads an image when its turn comes.
@MainActor
final class TextRecognitionService {
    /// Only for a helper that hangs. The first run on a Mac prepares the Vision model, which
    /// takes over a minute, and over 5 when the Mac is very busy. The helper itself stops
    /// after 30 s of CPU time, which can also take minutes on such a Mac.
    private static let timeLimit: TimeInterval = 900
    private static let maxConsecutiveFailures = 3

    private let storageManager: StorageManager
    private let recognizer: ImageTextRecognizing
    private let isEnabled: () -> Bool
    private let isLowPowerMode: () -> Bool

    /// Called after a result has been saved.
    var onRecognized: (() -> Void)?

    /// Both are taken from the end.
    private var captures: [PersistentIdentifier] = []
    private var backlog: [PersistentIdentifier] = []
    /// Captures that may run in Low Power Mode.
    private var urgent: Set<PersistentIdentifier> = []

    /// By content hash, so an edited image gets another try. Forgotten at the next launch.
    private var failedHashes: Set<String> = []
    private var consecutiveFailures = 0
    /// Set for the rest of this launch, by `stop()` or because the helper looks broken:
    /// carrying on would burn CPU on every image in the history.
    private var isHalted = false

    private var worker: Task<Void, Never>?

    init(
        storageManager: StorageManager,
        recognizer: ImageTextRecognizing,
        isEnabled: @escaping () -> Bool,
        isLowPowerMode: @escaping () -> Bool
    ) {
        self.storageManager = storageManager
        self.recognizer = recognizer
        self.isEnabled = isEnabled
        self.isLowPowerMode = isLowPowerMode
    }

    /// Queues existing images behind anything already queued.
    func start() {
        backlog = storageManager.identifiersAwaitingRecognition().reversed()
        resumeIfPossible()
    }

    /// Any item may be passed: one that is not an image, or is already done, is skipped
    /// when its turn comes.
    func enqueue(_ item: ClipboardItem, evenInLowPowerMode: Bool = false) {
        let id = item.persistentModelID
        captures.removeAll { $0 == id }
        captures.append(id)
        if evenInLowPowerMode { urgent.insert(id) }
        resumeIfPossible()
    }

    /// Call when the setting or the power state changes.
    func resumeIfPossible() {
        guard worker == nil, !isHalted else { return }
        worker = Task {
            while let id = nextIdentifier() {
                await recognize(id)
            }
            worker = nil
        }
    }

    func stop() {
        isHalted = true
        recognizer.cancel()
    }

    /// Returns once nothing is running, which includes being paused or halted.
    func waitUntilIdle() async {
        while let worker { await worker.value }
    }

    // MARK: - Private

    private func nextIdentifier() -> PersistentIdentifier? {
        guard !isHalted, isEnabled() else { return nil }
        if isLowPowerMode() {
            guard let index = captures.lastIndex(where: urgent.contains) else { return nil }
            let id = captures.remove(at: index)
            urgent.remove(id)
            return id
        }
        guard let id = captures.popLast() else { return backlog.popLast() }
        urgent.remove(id)
        return id
    }

    private func recognize(_ id: PersistentIdentifier) async {
        guard let (imageData, hash) = imageAwaitingRecognition(id) else {
            // The backlog can be a long run of text items; let the main thread breathe.
            await Task.yield()
            return
        }

        let outcome = await recognizer.recognize(imageData, timeout: Self.timeLimit)

        switch outcome {
        case .text(let text):
            consecutiveFailures = 0
            store(String(text.prefix(Constants.maxRecognizedTextLength)), for: id, hash: hash)
        case .unreadableImage:
            consecutiveFailures = 0
            store("", for: id, hash: hash, wasRead: false)
        case .failed:
            failedHashes.insert(hash)
            consecutiveFailures += 1
            if consecutiveFailures >= Self.maxConsecutiveFailures { halt("repeated failures") }
        case .timedOut:
            failedHashes.insert(hash)
            halt("a timeout")
        }
    }

    private func imageAwaitingRecognition(_ id: PersistentIdentifier) -> (data: Data, hash: String)? {
        guard let item = storageManager.item(withID: id),
              item.recognizedText == nil,
              !failedHashes.contains(item.contentHash),
              item.primaryType == .image,
              let data = item.imageData
        else { return nil }
        return (data, item.contentHash)
    }

    private func halt(_ reason: String) {
        guard !isHalted else { return }
        isHalted = true
        NSLog("[Clipwise] Text recognition stopped until the next launch after \(reason)")
    }

    /// Drops the result if the item was deleted or edited while its image was being read:
    /// text from before a redaction must not come back. An image that could not be read
    /// keeps its mask, since nothing shows that the key is gone.
    private func store(_ text: String, for id: PersistentIdentifier, hash: String, wasRead: Bool = true) {
        guard let item = storageManager.item(withID: id), item.contentHash == hash else { return }
        item.recognizedText = text
        if wasRead { item.maskedUntilRead = nil }
        do {
            try storageManager.context.save()
        } catch {
            NSLog("[Clipwise] Failed to save recognized text: \(error)")
        }
        onRecognized?()
    }
}
