import AppKit
import XCTest
@testable import Clipwise

/// The "Real helper" tests run the real `ClipwiseOCR` embedded in the test host. The rest
/// stand in a system binary for it to exercise the ways a helper can go wrong.
final class ImageTextRecognizerTests: XCTestCase {

    private func makePNG(
        width: Int = 1200, height: Int = 800,
        background: NSColor? = NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1),
        draw: () -> Void = {}
    ) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        if let background {
            background.setFill()
            NSRect(x: 0, y: 0, width: width, height: height).fill()
        }
        draw()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func standIn(_ path: String, _ arguments: [String] = []) -> HelperImageTextRecognizer {
        HelperImageTextRecognizer(executableURL: URL(fileURLWithPath: path), arguments: arguments)
    }

    // MARK: - Real helper

    func testReadsVietnameseAndEnglishText() async throws {
        // The first run on a machine prepares the Vision model, which can take over a minute.
        executionTimeAllowance = 330
        let png = try makePNG {
            "Lịch sử clipboard invoice 1042".draw(at: NSPoint(x: 80, y: 400), withAttributes: [
                .font: NSFont.systemFont(ofSize: 48),
                .foregroundColor: NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 1),
            ])
        }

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
    /// let three copied colour swatches halt recognition for the rest of the launch, and
    /// counting it as text would claim the Vision model is ready when it never ran.
    func testTinyImageIsUnreadable() async throws {
        let outcome = await HelperImageTextRecognizer().recognize(try makePNG(width: 1, height: 1), timeout: 300)

        XCTAssertEqual(outcome, .unreadableImage)
    }

    /// Given a whole 4K screenshot, Vision reports no error and finds next to nothing.
    /// Every line must come back once and in one piece, wherever the reader split the image.
    func testReadsEveryLineOfLargeScreenshots() async throws {
        executionTimeAllowance = 330
        for (width, height) in [(3840, 2160), (1280, 4000)] {
            let lines = (0..<(height / 60 - 1)).map { "Line \($0 + 1000) invoice total quantity server payment" }
            let png = try makePNG(width: width, height: height) {
                for (index, line) in lines.enumerated() {
                    // Shifted along so that some line has a word on every possible seam.
                    let x = 40 + CGFloat((index * 137) % max(1, width - 1100))
                    line.draw(at: NSPoint(x: x, y: CGFloat(height - 60 * (index + 1))), withAttributes: [
                        .font: NSFont.systemFont(ofSize: 28),
                        .foregroundColor: NSColor(deviceRed: 0.1, green: 0.1, blue: 0.1, alpha: 1),
                    ])
                }
            }

            let outcome = await HelperImageTextRecognizer().recognize(png, timeout: 300)

            guard case .text(let text) = outcome else { return XCTFail("\(outcome)") }
            let read = text.components(separatedBy: "\n")
            let intact = lines.filter { line in read.filter { $0 == line }.count == 1 }
            // Vision may misread a character here and there; losing lines is the bug.
            XCTAssertGreaterThanOrEqual(intact.count, lines.count * 9 / 10, "\(width)x\(height):\n\(text)")
            XCTAssertLessThanOrEqual(read.count, lines.count + 1, "no line may be split or repeated:\n\(text)")
        }
    }

    /// Some pages, or single columns of them, Vision takes for upside down, at any size: it
    /// reports a few lines of junk ("OAU! SELLM") or nothing. The 1400×1400 page here is one
    /// as a whole; the 1600×1600 one loses its second column.
    func testReadsPagesVisionTakesForUpsideDown() async throws {
        executionTimeAllowance = 330
        struct Page {
            let width, height, fontSize, left, top, columns, firstNumber: Int
        }
        // The exact layout and numbers matter: a slightly different page reads fine.
        let pages = [
            Page(width: 1400, height: 1400, fontSize: 26, left: 20, top: 60, columns: 6, firstNumber: 1001),
            Page(width: 1600, height: 1600, fontSize: 30, left: -620, top: 40, columns: 3, firstNumber: 1055),
            Page(width: 3840, height: 2160, fontSize: 26, left: 20, top: 60, columns: 6, firstNumber: 1001),
        ]
        for page in pages {
            var expected: Set<String> = []
            let png = try makePNG(width: page.width, height: page.height) {
                // The last row or two are cut by the bottom edge, as a scrolled page's are.
                for row in 0...page.height / (page.fontSize * 2) {
                    for column in 0..<page.columns {
                        let word = "W\(page.firstNumber + row * page.columns + column)"
                        let x = page.left + column * page.fontSize * 24
                        let y = page.height - page.top - row * page.fontSize * 2
                        "\(word) invoice đơn hàng".draw(at: NSPoint(x: x, y: y), withAttributes: [
                            .font: NSFont.systemFont(ofSize: CGFloat(page.fontSize)),
                            .foregroundColor: NSColor(deviceRed: 0.1, green: 0.1, blue: 0.1, alpha: 1),
                        ])
                        if x >= 0, x + page.fontSize * 16 <= page.width, y > 30 { expected.insert(word) }
                    }
                }
            }

            let outcome = await HelperImageTextRecognizer().recognize(png, timeout: 300)

            guard case .text(let text) = outcome else { return XCTFail("\(outcome)") }
            let read = Set(text.split(whereSeparator: \.isWhitespace).map(String.init))
            let found = expected.intersection(read).count
            XCTAssertGreaterThanOrEqual(
                found, expected.count * 95 / 100, "\(page.width)x\(page.height), of \(expected.count)"
            )
        }
    }

    /// The reader splits this image at x = 1440, and a key with its name is one word longer
    /// than the tiles overlap. Wherever it lies, it must come back whole enough to mask the
    /// image, and on one line.
    func testKeysAcrossASeamAreStillRecognizedAsSecrets() async throws {
        executionTimeAllowance = 330
        // Made up, not real keys.
        let keys = [
            "OPENAI_API_KEY=sk-proj-Ab3dEf6hIj9kLmN0pQrStUvWxYz12345",
            "GITHUB_TOKEN=ghp_Ab3dEf6hIj9kLmN0pQrStUvWxYz123456789",
        ]
        let rows = 26
        let png = try makePNG(width: 2880, height: 1560) {
            for row in 0..<rows {
                "\(keys[row % 2]) row".draw(at: NSPoint(x: 640 + row * 36, y: 1500 - row * 58), withAttributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 26, weight: .regular),
                    .foregroundColor: NSColor(deviceRed: 0.1, green: 0.1, blue: 0.1, alpha: 1),
                ])
            }
        }

        let outcome = await HelperImageTextRecognizer().recognize(png, timeout: 300)

        guard case .text(let text) = outcome else { return XCTFail("\(outcome)") }
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, rows, text)
        XCTAssertEqual(lines.filter { !ImageTextFacts.facts(for: $0).containsSecret }, [])
    }

    func testReadsTextOnATransparentBackground() async throws {
        executionTimeAllowance = 330
        for shade in [0.0, 1.0] {
            let png = try makePNG(background: nil) {
                "invoice 1042".draw(at: NSPoint(x: 80, y: 400), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 48),
                    .foregroundColor: NSColor(deviceRed: shade, green: shade, blue: shade, alpha: 1),
                ])
            }

            let outcome = await HelperImageTextRecognizer().recognize(png, timeout: 300)

            XCTAssertEqual(outcome, .text("invoice 1042"), "shade \(shade)")
        }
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
