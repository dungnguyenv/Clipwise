import AppKit
import XCTest
@testable import Clipwise

/// The first three tests run the real `ClipwiseOCR` embedded in the test host. The rest
/// stand in a system binary for it to exercise the ways a helper can go wrong.
final class ImageTextRecognizerTests: XCTestCase {

    private func makePNG(width: Int = 1200, height: Int = 800, text: String? = nil) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        text?.draw(at: NSPoint(x: 80, y: 400), withAttributes: [
            .font: NSFont.systemFont(ofSize: 48),
            .foregroundColor: NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 1),
        ])
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func standIn(_ path: String, _ arguments: [String] = []) -> HelperImageTextRecognizer {
        HelperImageTextRecognizer(executableURL: URL(fileURLWithPath: path), arguments: arguments)
    }

    // MARK: - Real helper

    func testReadsVietnameseAndEnglishText() async throws {
        // The first run on a machine prepares the Vision model, which can take over a minute.
        executionTimeAllowance = 330
        let png = try makePNG(text: "Lịch sử clipboard invoice 1042")

        let outcome = await HelperImageTextRecognizer().recognize(png, timeout: 300)

        guard case .text(let text) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(text.contains("Lịch sử"), text)
        XCTAssertTrue(text.contains("invoice"), text)
    }

    func testImageWithoutTextGivesEmptyText() async throws {
        executionTimeAllowance = 330
        let outcome = await HelperImageTextRecognizer().recognize(try makePNG(), timeout: 300)

        XCTAssertEqual(outcome, .text(""))
    }

    /// Vision refuses images this small with an error. Counting that as a failure would
    /// let three copied colour swatches halt recognition for the rest of the launch.
    func testTinyImageGivesEmptyText() async throws {
        executionTimeAllowance = 330
        let outcome = await HelperImageTextRecognizer().recognize(try makePNG(width: 1, height: 1), timeout: 300)

        XCTAssertEqual(outcome, .text(""))
    }

    func testBytesThatAreNotAnImageAreUnreadable() async {
        let outcome = await HelperImageTextRecognizer().recognize(Data("garbage".utf8), timeout: 300)

        XCTAssertEqual(outcome, .unreadableImage)
    }

    // MARK: - Broken helpers

    func testMissingHelperFails() async {
        let outcome = await HelperImageTextRecognizer(executableURL: nil).recognize(Data([1]), timeout: 5)

        XCTAssertEqual(outcome, .failed)
    }

    func testHelperThatDiesDuringALargeWriteFailsWithoutKillingTheApp() async {
        let outcome = await standIn("/usr/bin/false").recognize(Data(count: 10_000_000), timeout: 10)

        XCTAssertEqual(outcome, .failed)
    }

    func testSuccessWithoutJSONFails() async {
        let outcome = await standIn("/usr/bin/true").recognize(Data([1]), timeout: 10)

        XCTAssertEqual(outcome, .failed)
    }

    func testHelperThatHangsTimesOut() async {
        let started = Date()
        // Larger than the pipe buffer: the write must not outlive the helper either.
        let outcome = await standIn("/bin/sleep", ["30"]).recognize(Data(count: 1_000_000), timeout: 0.5)

        XCTAssertEqual(outcome, .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testCancelStopsARunningHelper() async throws {
        let recognizer = standIn("/bin/sleep", ["30"])
        let started = Date()
        async let outcome = recognizer.recognize(Data([1]), timeout: 60)
        try await Task.sleep(for: .milliseconds(200))

        recognizer.cancel()

        let result = await outcome
        XCTAssertEqual(result, .failed)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testCancelWhenIdleDoesNotAffectTheNextImage() async {
        let recognizer = standIn("/bin/echo", [#"{"text":"ok"}"#])

        recognizer.cancel()
        let outcome = await recognizer.recognize(Data([1]), timeout: 10)

        XCTAssertEqual(outcome, .text("ok"))
    }
}
