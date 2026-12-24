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

    /// The spec's separator list missed these; a git remote with a token in it is a common
    /// thing to have on screen.
    func testKeysAreCaughtInsideURLsTablesAndMarkdown() {
        let key = "ghp_" + String(repeating: "a1", count: 12)
        for text in ["origin https://\(key)@github.com/me/repo.git", "https://vault.example/v1/\(key)",
                     "https://x.example/?a=1&\(key)", "|\(key)|", "**\(key)**", "C:\\\(key)"] {
            XCTAssertTrue(ImageTextFacts.facts(for: text).containsSecret, text)
        }
    }

    /// Vision drops or merges dashes in most dark-terminal screenshots of a key.
    func testPrivateKeysAreCaughtHoweverTheDashesWereRead() {
        for text in ["-BEGIN RSA PRIVATE KEY-", "--BEGIN OPENSSH PRIVATE KEY--", "—BEGIN PRIVATE KEY—",
                     "$ cat id\n- ----BEGIN EC PRIVATE KEY", "-----BEGIN PGP PRIVATE KEY BLOCK-----"] {
            XCTAssertTrue(ImageTextFacts.facts(for: text).containsSecret, text)
        }
    }

    func testOrdinaryScreenshotsAreNotFlagged() {
        for text in ["let x1 = Foo_Bar(baz: 42)!", "sk-learn 1.5", "ssh-rsa AAAAB3NzaC1yc2E",
                     "-----BEGIN CERTIFICATE-----", "https://shop.example/sk-sk/kosik",
                     "node_modules/npm_config/index.js", "-BEGIN PUBLIC KEY-",
                     "To begin, generate a private key", "BEGIN\nPRIVATE KEY"] {
            XCTAssertFalse(ImageTextFacts.facts(for: text).containsSecret, text)
        }
    }
}
