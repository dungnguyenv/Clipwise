import Foundation

/// What search and masking need to know about text read from an image. Both ask on every
/// keystroke for every item, and folding 200 images' text each time costs ~90 ms, so the
/// answers are worked out once per text and cached.
final class ImageTextFacts {
    /// The text as `fold` leaves it; compare it with a folded query.
    let searchable: String
    /// What to cut snippets from: the original text, or `searchable` in the rare case
    /// where folding changed the character count and offsets would no longer line up.
    let displayText: String
    /// Whether the text holds a private key or a token with a known secret prefix.
    let containsSecret: Bool

    private init(text: String) {
        let searchable = Self.fold(text)
        self.searchable = searchable
        displayText = searchable.count == text.count ? text : searchable
        containsSecret = Self.containsSecret(text)
    }

    /// Keyed by the text itself, so replacing an item's text can never return stale facts.
    private static let cache = NSCache<NSString, ImageTextFacts>()

    static func facts(for text: String) -> ImageTextFacts {
        let key = text as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let facts = ImageTextFacts(text: text)
        cache.setObject(facts, forKey: key)
        return facts
    }

    /// Ignores case, line breaks and Vietnamese diacritics, so `lich su` finds `Lịch sử`.
    /// `đ` is a letter of its own to Foundation, not a `d` with a diacritic, so
    /// `folding` leaves it alone and it is replaced by hand.
    static func fold(_ text: String) -> String {
        String(text.map { character -> Character in
            if character.isNewline { return " " }
            return character == "đ" || character == "Đ" ? "d" : character
        })
        .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // MARK: - Secrets

    private static let minimumTokenLength = 20
    private static let tokenSeparators: Set<Character> = Set("=:,;\"'`()[]{}<>“”‘’/@|&?\\*#")

    /// Deliberately narrower than `ClipboardItem.looksLikePassword`: its "3+ character
    /// classes" rule was written for one copied token and would flag most screenshots of
    /// code. Here only a PEM private key or a known token prefix counts.
    private static func containsSecret(_ text: String) -> Bool {
        // Not the full `-----BEGIN`: Vision drops or merges dashes in most screenshots.
        if text.range(of: "BEGIN[A-Z0-9 ]*PRIVATE ?KEY", options: .regularExpression) != nil { return true }
        return text
            .split { $0.isWhitespace || tokenSeparators.contains($0) }
            .contains { token in
                token.count >= minimumTokenLength
                    && ClipboardItem.secretPrefixes.contains { token.hasPrefix($0) }
            }
    }
}
