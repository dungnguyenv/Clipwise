import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Clipwise

/// Stands in for the helper: records each call and answers from a script, optionally
/// holding every answer until `release(call:)`.
private final class FakeRecognizer: ImageTextRecognizing, @unchecked Sendable {
    struct Call: Equatable {
        let image: Data
        let timeout: TimeInterval
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    private var _cancelCount = 0
    private var _maxInFlight = 0
    private var inFlight = 0
    private var held: [CheckedContinuation<Void, Never>] = []
    private var script: [RecognitionOutcome]
    private let isHolding: Bool

    init(_ script: [RecognitionOutcome] = [], holding: Bool = false) {
        self.script = script
        isHolding = holding
    }

    var calls: [Call] { lock.withLock { _calls } }
    var images: [Data] { calls.map(\.image) }
    var cancelCount: Int { lock.withLock { _cancelCount } }
    var maxInFlight: Int { lock.withLock { _maxInFlight } }

    func recognize(_ imageData: Data, timeout: TimeInterval) async -> RecognitionOutcome {
        let outcome: RecognitionOutcome = lock.withLock {
            _calls.append(Call(image: imageData, timeout: timeout))
            inFlight += 1
            _maxInFlight = max(_maxInFlight, inFlight)
            return script.isEmpty ? .text("text") : script.removeFirst()
        }
        if isHolding {
            await withCheckedContinuation { continuation in lock.withLock { held.append(continuation) } }
        }
        lock.withLock { inFlight -= 1 }
        return outcome
    }

    func cancel() { lock.withLock { _cancelCount += 1 } }

    /// Waits for call number `count` to be held, then lets it finish.
    func release(call count: Int, file: StaticString = #filePath, line: UInt = #line) async {
        guard await waitForHeldCall(count) else {
            return XCTFail("call \(count) never started", file: file, line: line)
        }
        lock.withLock { held.removeFirst() }.resume()
    }

    func waitForHeldCall(_ count: Int) async -> Bool {
        let deadline = Date(timeIntervalSinceNow: 2)
        while Date() < deadline {
            if lock.withLock({ _calls.count == count && !held.isEmpty }) { return true }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return false
    }
}

@MainActor
final class TextRecognitionServiceTests: XCTestCase {

    private var storage: StorageManager!
    private var isEnabled = true
    private var isLowPowerMode = false

    override func setUp() async throws {
        storage = StorageManager(inMemory: true)
        isEnabled = true
        isLowPowerMode = false
    }

    override func tearDown() async throws {
        storage = nil
    }

    private func makeService(_ recognizer: FakeRecognizer) -> TextRecognitionService {
        TextRecognitionService(
            storageManager: storage, recognizer: recognizer,
            isEnabled: { [unowned self] in isEnabled }, isLowPowerMode: { [unowned self] in isLowPowerMode }
        )
    }

    /// `number` is both the image's bytes and its age rank: a higher number is newer.
    private func makeImage(_ number: UInt8) -> ClipboardItem {
        makeItem(number, type: .png)
    }

    private func makeItem(_ number: UInt8, type: UTType) -> ClipboardItem {
        let item = ClipboardItem(title: "Item \(number)", contentHash: "hash-\(number)")
        item.lastCopiedAt = Date(timeIntervalSinceReferenceDate: TimeInterval(number))
        item.contents = [ClipboardItemContent(type: type.identifier, value: Data([number]))]
        storage.save(item)
        return item
    }

    private func enqueueImages(_ numbers: ClosedRange<UInt8>, in service: TextRecognitionService) {
        for number in numbers { service.enqueue(makeImage(number)) }
    }

    // MARK: - Order

    func testOneAtATimeNewestCaptureFirst() async {
        let fake = FakeRecognizer(holding: true)
        let service = makeService(fake)
        service.enqueue(makeImage(1))
        _ = await fake.waitForHeldCall(1)
        service.enqueue(makeImage(2))
        service.enqueue(makeImage(3))

        for call in 1...3 { await fake.release(call: call) }
        await service.waitUntilIdle()

        XCTAssertEqual(fake.images, [Data([1]), Data([3]), Data([2])])
        XCTAssertEqual(fake.maxInFlight, 1)
    }

    func testBacklogRunsNewestFirstBehindQueuedCapturesAndSkipsOtherTypes() async {
        let capture = makeImage(1)
        _ = makeImage(2)
        _ = makeItem(3, type: .utf8PlainText)
        _ = makeItem(4, type: .fileURL)
        _ = makeImage(5)
        makeImage(6).recognizedText = ""
        try? storage.context.save()
        let fake = FakeRecognizer()
        let service = makeService(fake)

        service.enqueue(capture)
        service.start()
        await service.waitUntilIdle()

        XCTAssertEqual(fake.images, [Data([1]), Data([5]), Data([2])])
    }

    // MARK: - Results

    func testStoresTextAndReportsIt() async {
        let item = makeImage(1)
        let service = makeService(FakeRecognizer([.text("x")]))
        var reports = 0
        service.onRecognized = { reports += 1 }

        service.enqueue(item)
        await service.waitUntilIdle()

        XCTAssertEqual(item.recognizedText, "x")
        XCTAssertFalse(storage.context.hasChanges, "the result must be saved")
        XCTAssertEqual(reports, 1)
    }

    func testCapsStoredText() async {
        let item = makeImage(1)
        let service = makeService(FakeRecognizer([.text(String(repeating: "a", count: 25_000))]))

        service.enqueue(item)
        await service.waitUntilIdle()

        XCTAssertEqual(item.recognizedText?.count, 20_000)
    }

    func testUnreadableImageIsDoneAndFailureIsNot() async {
        let unreadable = makeImage(1)
        let failed = makeImage(2)
        let service = makeService(FakeRecognizer([.failed, .unreadableImage]))

        service.enqueue(unreadable)
        service.enqueue(failed)
        await service.waitUntilIdle()

        XCTAssertEqual(unreadable.recognizedText, "")
        XCTAssertNil(failed.recognizedText)
    }

    /// An edited image that was masked is shown again only once its new text is known.
    func testOnlyReadTextLiftsTheMaskOfAnEditedImage() async throws {
        let key = "sk-" + String(repeating: "a1", count: 12)
        let cases: [(outcome: RecognitionOutcome, staysMasked: Bool)] = [
            (.text("invoice"), false), (.text(""), false), (.text(key), true),
            (.unreadableImage, true), (.failed, true), (.timedOut, true),
        ]
        for (outcome, staysMasked) in cases {
            let item = makeImage(1)
            item.recognizedText = key
            let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { $0.fill(); return true }
            let saved = try ItemEditService(storageManager: storage).save(image: image, for: item, mode: .copy)
            let service = makeService(FakeRecognizer([outcome]))

            service.enqueue(saved)
            await service.waitUntilIdle()

            XCTAssertEqual(saved.isSensitive, staysMasked, "\(outcome)")
            XCTAssertFalse(storage.context.hasChanges, "\(outcome)")
        }
    }

    func testResultIsDroppedWhenTheItemIsDeletedMeanwhile() async {
        let item = makeImage(1)
        let fake = FakeRecognizer(holding: true)
        let service = makeService(fake)
        var reports = 0
        service.onRecognized = { reports += 1 }
        service.enqueue(item)
        _ = await fake.waitForHeldCall(1)

        storage.delete(item)
        await fake.release(call: 1)
        await service.waitUntilIdle()

        XCTAssertEqual(storage.fetchAll().count, 0)
        XCTAssertEqual(reports, 0)
    }

    func testResultIsDroppedWhenTheContentChangesMeanwhile() async {
        let item = makeImage(1)
        let fake = FakeRecognizer(holding: true)
        let service = makeService(fake)
        service.enqueue(item)
        _ = await fake.waitForHeldCall(1)

        item.contentHash = "redacted"
        try? storage.context.save()
        await fake.release(call: 1)
        await service.waitUntilIdle()

        XCTAssertNil(item.recognizedText, "text from before the edit must not come back")
    }

    // MARK: - Pausing

    func testNothingRunsWhileDisabledUntilResumed() async {
        let fake = FakeRecognizer()
        let service = makeService(fake)
        isEnabled = false
        service.enqueue(makeImage(1), evenInLowPowerMode: true)
        await service.waitUntilIdle()
        XCTAssertEqual(fake.calls.count, 0)

        isEnabled = true
        service.resumeIfPossible()
        await service.waitUntilIdle()
        XCTAssertEqual(fake.calls.count, 1)
    }

    func testLowPowerModeHoldsBackEverythingButUrgentImages() async {
        let fake = FakeRecognizer()
        let service = makeService(fake)
        isLowPowerMode = true
        service.enqueue(makeImage(1), evenInLowPowerMode: true)
        service.enqueue(makeImage(2))
        await service.waitUntilIdle()
        XCTAssertEqual(fake.images, [Data([1])])

        isLowPowerMode = false
        service.resumeIfPossible()
        await service.waitUntilIdle()
        XCTAssertEqual(fake.images, [Data([1]), Data([2])])
    }

    func testDisablingDuringACallKeepsThatResultAndStartsNothingNew() async {
        let running = makeImage(1)
        let waiting = makeImage(2)
        let fake = FakeRecognizer([.text("kept")], holding: true)
        let service = makeService(fake)
        service.enqueue(running)
        _ = await fake.waitForHeldCall(1)
        service.enqueue(waiting)

        isEnabled = false
        await fake.release(call: 1)
        await service.waitUntilIdle()

        XCTAssertEqual(running.recognizedText, "kept")
        XCTAssertNil(waiting.recognizedText)
        XCTAssertEqual(fake.calls.count, 1)
    }

    // MARK: - No retry loops

    func testSameItemQueuedTwiceIsRecognizedOnce() async {
        let item = makeImage(2)
        let fake = FakeRecognizer(holding: true)
        let service = makeService(fake)
        service.enqueue(makeImage(1))
        _ = await fake.waitForHeldCall(1)

        service.enqueue(item)
        service.enqueue(item)
        await fake.release(call: 1)
        await fake.release(call: 2)
        await service.waitUntilIdle()

        XCTAssertEqual(fake.images, [Data([1]), Data([2])])
    }

    func testFailedImageIsNotRetriedUntilItsContentChanges() async {
        let item = makeImage(1)
        let fake = FakeRecognizer([.failed])
        let service = makeService(fake)
        service.enqueue(item)
        await service.waitUntilIdle()

        service.enqueue(item)
        await service.waitUntilIdle()
        XCTAssertEqual(fake.calls.count, 1)

        item.contentHash = "edited"
        try? storage.context.save()
        service.enqueue(item)
        await service.waitUntilIdle()
        XCTAssertEqual(fake.calls.count, 2)
    }

    // MARK: - Limits

    /// A timeout halts the queue, so the limit must outlast a Mac that is only busy: one at
    /// a load of 200 took over 5 minutes for the first image, and ten times the usual after.
    func testEveryImageGetsATimeLimitThatOutlastsABusyMac() async {
        let fake = FakeRecognizer([.failed, .text("x")])
        let service = makeService(fake)
        enqueueImages(1...3, in: service)
        await service.waitUntilIdle()

        XCTAssertEqual(fake.calls.map(\.timeout), [900, 900, 900])
    }

    func testAnUnreadableImageResetsTheFailureCount() async {
        let fake = FakeRecognizer([.failed, .failed, .unreadableImage, .failed, .failed])
        let service = makeService(fake)
        enqueueImages(1...6, in: service)
        await service.waitUntilIdle()

        XCTAssertEqual(fake.calls.count, 6)
    }

    func testOneTimeoutHaltsTheQueue() async {
        let fake = FakeRecognizer([.text("x"), .timedOut])
        let service = makeService(fake)
        enqueueImages(1...3, in: service)
        await service.waitUntilIdle()
        service.resumeIfPossible()
        service.enqueue(makeImage(4))
        await service.waitUntilIdle()

        XCTAssertEqual(fake.calls.count, 2)
    }

    func testThreeFailuresInARowHaltTheQueue() async {
        let fake = FakeRecognizer([.failed, .failed, .failed])
        let service = makeService(fake)
        enqueueImages(1...5, in: service)
        await service.waitUntilIdle()

        XCTAssertEqual(fake.calls.count, 3)
    }

    func testASuccessResetsTheFailureCount() async {
        let fake = FakeRecognizer([.failed, .failed, .text("x"), .failed, .failed])
        let service = makeService(fake)
        enqueueImages(1...6, in: service)
        await service.waitUntilIdle()

        XCTAssertEqual(fake.calls.count, 6)
    }

    func testStopCancelsTheHelperAndStartsNothingMore() async {
        let fake = FakeRecognizer([.failed], holding: true)
        let service = makeService(fake)
        service.enqueue(makeImage(1))
        _ = await fake.waitForHeldCall(1)
        service.enqueue(makeImage(2))

        service.stop()
        await fake.release(call: 1)
        await service.waitUntilIdle()
        service.enqueue(makeImage(3))
        service.resumeIfPossible()
        await service.waitUntilIdle()

        XCTAssertEqual(fake.cancelCount, 1)
        XCTAssertEqual(fake.calls.count, 1)
    }

    // MARK: - Storage

    func testStorageLookups() {
        let old = makeImage(1)
        let new = makeImage(2)
        let done = makeImage(3)
        done.recognizedText = ""
        try? storage.context.save()

        XCTAssertEqual(storage.identifiersAwaitingRecognition(), [new.persistentModelID, old.persistentModelID])

        let id = old.persistentModelID
        XCTAssertEqual(storage.item(withID: id)?.id, old.id)
        storage.delete(old)
        XCTAssertNil(storage.item(withID: id))
    }
}
