import XCTest
@testable import Clipwise

/// `ImageTextFacts` holds what search and masking need from an image's text, worked out
/// once per text rather than on every keystroke.
final class ImageTextFactsTests: XCTestCase {

    func testFold() {
        XCTAssertEqual(ImageTextFacts.fold("Lịch sử\nĐơn hàng"), "lich su don hang")
    }

    func testFactsAreCached() {
        XCTAssertTrue(ImageTextFacts.facts(for: "abc") === ImageTextFacts.facts(for: "abc"))
    }

    func testKeysAreCaughtBareQuotedAndAssigned() {
        let key = "sk-" + String(repeating: "a1", count: 12)
        for text in [key, "\"\(key)\"", "“\(key)”", "OPENAI_API_KEY=\(key)", "token:\(key),", "line one\n(\(key))"] {
            XCTAssertTrue(ImageTextFacts.facts(for: text).containsSecret, text)
        }
        XCTAssertTrue(ImageTextFacts.facts(for: "$ cat id\n-----BEGIN RSA PRIVATE KEY-----\nabc").containsSecret)
    }

    func testOrdinaryScreenshotsAreNotFlagged() {
        for text in ["let x1 = Foo_Bar(baz: 42)!", "sk-learn 1.5", "ssh-rsa AAAAB3NzaC1yc2E",
                     "-----BEGIN CERTIFICATE-----"] {
            XCTAssertFalse(ImageTextFacts.facts(for: text).containsSecret, text)
        }
    }
}
