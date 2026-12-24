import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Clipwise

/// Image text is matched around the title results, never instead of them: Return pastes
/// the first row, so what the user typed as a title must stay on top.
@MainActor
final class SearchEngineImageTextTests: XCTestCase {

    private var storage: StorageManager!
    private let engine = SearchEngine()

    override func setUp() async throws {
        storage = StorageManager(inMemory: true)
    }

    override func tearDown() async throws {
        storage = nil
    }

    private func makeTitle(_ title: String) -> ClipboardItem {
        let item = ClipboardItem(title: title, contentHash: "hash-\(title)")
        item.contents = [
            ClipboardItemContent(type: UTType.utf8PlainText.identifier, value: Data(title.utf8))
        ]
        storage.context.insert(item)
        return item
    }

    private func makeImage(_ text: String, title: String = "Image") -> ClipboardItem {
        let item = ClipboardItem(title: title, contentHash: "hash-\(text)")
        item.contents = [ClipboardItemContent(type: UTType.png.identifier, value: Data([1]))]
        item.recognizedText = text
        storage.context.insert(item)
        return item
    }

    private func search(_ query: String, _ items: [ClipboardItem], _ mode: SearchMode) -> [ClipboardItem] {
        engine.search(query: query, in: items, mode: mode).map(\.item)
    }

    // MARK: - What matches

    func testImageIsFoundWithAndWithoutDiacriticsAndAcrossLines() {
        let image = makeImage("Lịch sử\nđơn hàng #1042")

        for mode in [SearchMode.exact, .fuzzy, .mixed] {
            for query in ["lich su", "Lịch sử", "don hang", "đơn hàng", "su don"] {
                XCTAssertEqual(search(query, [image], mode), [image], "\(query) in \(mode)")
            }
        }
    }

    func testImageTextIsNeverMatchedFuzzily() {
        let image = makeImage("Lịch sử\nđơn hàng #1042")

        for mode in SearchMode.allCases {
            XCTAssertEqual(search("lsdh", [image], mode), [], "\(mode)")
        }
    }

    func testRegexRunsPerLineOnTheFirst200Characters() {
        let near = makeImage("Lịch sử\nđơn hàng #1042")
        let far = makeImage(String(repeating: "x", count: 200) + "#1042")
        let split = makeImage("#10\n42")

        XCTAssertEqual(search(#"#\d{4}"#, [near, far, split], .regex), [near])
        XCTAssertEqual(search(#"^đơn.*42$"#, [near, far, split], .regex), [near], "anchors apply to one line")
    }

    // MARK: - Order

    func testTitleMatchesComeBeforeANewerImageMatch() {
        let image = makeImage("invoice #1042")
        let title = makeTitle("invoice.pdf")

        XCTAssertEqual(search("invoice", [image, title], .exact), [title, image])
        XCTAssertEqual(search("invoice", [image, title], .regex), [title, image])
    }

    func testMixedOrder() {
        let image = makeImage("đơn hàng #1042")
        let fuzzyTitle = makeTitle("donut hangar")
        let exactTitle = makeTitle("my don hang list")

        XCTAssertEqual(search("don hang", [image, fuzzyTitle, exactTitle], .mixed), [exactTitle, image])
        XCTAssertEqual(search("don hang", [fuzzyTitle, image], .mixed), [image, fuzzyTitle])
    }

    func testFuzzyOrder() {
        let image = makeImage("đơn hàng #1042")
        let fuzzyTitle = makeTitle("donut hangar")

        XCTAssertEqual(search("don hang", [image, fuzzyTitle], .fuzzy), [fuzzyTitle, image])
    }

    func testItemMatchingBothWaysAppearsOnceAsATitleMatch() {
        let both = makeImage("invoice #1042", title: "invoice")

        for mode in SearchMode.allCases {
            let results = engine.search(query: "invoice", in: [both], mode: mode)
            XCTAssertEqual(results.map(\.item), [both], "\(mode)")
            XCTAssertNil(results.first?.snippet, "\(mode)")
        }
    }

    // MARK: - Snippet

    func testSnippetShowsTheOriginalTextAroundTheMatch() throws {
        let image = makeImage(String(repeating: "đầu trang ", count: 20) + "\nLịch sử\nđơn hàng #1042\n"
            + String(repeating: "cuối trang ", count: 20))

        let snippet = try XCTUnwrap(engine.search(query: "don hang", in: [image], mode: .mixed).first?.snippet)

        XCTAssertTrue(snippet.contains("đơn hàng"), snippet)
        XCTAssertFalse(snippet.contains(where: \.isNewline))
        XCTAssertLessThanOrEqual(snippet.count, 60)
        XCTAssertTrue(snippet.hasPrefix("…") && snippet.hasSuffix("…"), snippet)
    }

    func testSnippetOfShortTextIsTheWholeText() {
        let image = makeImage("Lịch sử\nđơn hàng")

        XCTAssertEqual(engine.search(query: "su", in: [image], mode: .exact).first?.snippet, "Lịch sử đơn hàng")
    }

    func testRegexMatchHasASnippet() {
        let image = makeImage("Lịch sử\nđơn hàng #1042")

        XCTAssertEqual(engine.search(query: #"#\d+"#, in: [image], mode: .regex).first?.snippet, "đơn hàng #1042")
    }

    func testTitleMatchesHaveNoSnippet() {
        let title = makeTitle("invoice.pdf")

        XCTAssertNil(engine.search(query: "invoice", in: [title], mode: .mixed).first?.snippet)
    }
}
