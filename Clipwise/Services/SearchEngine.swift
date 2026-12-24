import Foundation

enum SearchMode: String, CaseIterable, Codable {
    case exact = "Exact"
    case fuzzy = "Fuzzy"
    case regex = "Regex"
    case mixed = "Mixed"
}

struct SearchResult: Identifiable {
    let item: ClipboardItem
    let score: Double  // 0.0 = perfect match, 1.0 = worst match
    let matchedRanges: [Range<String.Index>]
    /// The text around the match when the item was found through its image's text;
    /// `nil` for title matches.
    var snippet: String?

    var id: UUID { item.id }
}

/// Titles and image text are matched separately and the image-text matches are added
/// around the title matches. Title matches lead because Return pastes the first row.
struct SearchEngine {

    func search(query: String, in items: [ClipboardItem], mode: SearchMode) -> [SearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return items.map { SearchResult(item: $0, score: 0, matchedRanges: []) }
        }

        switch mode {
        case .exact:
            let titles = exactSearch(trimmed, items)
            return titles + excluding(titles, from: imageTextSearch(trimmed, items))
        case .fuzzy:
            let titles = fuzzySearch(trimmed, items)
            return titles + excluding(titles, from: imageTextSearch(trimmed, items))
        case .regex:
            let titles = regexSearch(trimmed, items)
            return titles + excluding(titles, from: imageTextRegexSearch(trimmed, items))
        case .mixed:
            let imageMatches = imageTextSearch(trimmed, items)
            let exact = exactSearch(trimmed, items)
            guard exact.isEmpty else { return exact + excluding(exact, from: imageMatches) }
            let fuzzy = fuzzySearch(trimmed, items)
            return excluding(fuzzy, from: imageMatches) + fuzzy
        }
    }

    /// An item found both ways is listed once, as a title match.
    private func excluding(_ titles: [SearchResult], from imageMatches: [SearchResult]) -> [SearchResult] {
        let titleIDs = Set(titles.map(\.id))
        return imageMatches.filter { !titleIDs.contains($0.id) }
    }

    // MARK: - Exact Search

    private func exactSearch(_ query: String, _ items: [ClipboardItem]) -> [SearchResult] {
        items.compactMap { item -> SearchResult? in
            let text = item.title
            guard let range = text.range(of: query, options: .caseInsensitive) else {
                return nil
            }
            return SearchResult(item: item, score: 0, matchedRanges: [range])
        }
    }

    // MARK: - Fuzzy Search

    private func fuzzySearch(_ query: String, _ items: [ClipboardItem]) -> [SearchResult] {
        let queryLower = query.lowercased()

        return items.compactMap { item -> SearchResult? in
            let text = item.title.lowercased()
            let (matches, score) = fuzzyMatch(pattern: queryLower, text: text)
            guard matches else { return nil }
            return SearchResult(item: item, score: score, matchedRanges: [])
        }
        .sorted { $0.score < $1.score }
    }

    /// Simple fuzzy matching: all characters of pattern must appear in order in text
    private func fuzzyMatch(pattern: String, text: String) -> (Bool, Double) {
        var patternIndex = pattern.startIndex
        var textIndex = text.startIndex
        var matchCount = 0
        var gaps = 0
        var lastMatchIndex: String.Index?

        while patternIndex < pattern.endIndex && textIndex < text.endIndex {
            if pattern[patternIndex] == text[textIndex] {
                if let last = lastMatchIndex, text.distance(from: last, to: textIndex) > 1 {
                    gaps += text.distance(from: last, to: textIndex) - 1
                }
                lastMatchIndex = textIndex
                matchCount += 1
                patternIndex = pattern.index(after: patternIndex)
            }
            textIndex = text.index(after: textIndex)
        }

        let matched = patternIndex == pattern.endIndex
        guard matched else { return (false, 1.0) }

        // Score: lower is better. Penalize gaps and text length difference.
        let lengthDiff = Double(text.count - pattern.count)
        let score = (Double(gaps) + lengthDiff * 0.1) / Double(text.count + 1)
        return (true, min(score, 1.0))
    }

    // MARK: - Regex Search

    private func makeRegex(_ query: String) -> NSRegularExpression? {
        // Limit pattern length to prevent ReDoS
        guard query.count <= 500 else { return nil }
        return try? NSRegularExpression(pattern: query, options: .caseInsensitive)
    }

    private func regexSearch(_ query: String, _ items: [ClipboardItem]) -> [SearchResult] {
        guard let regex = makeRegex(query) else { return [] }

        return items.compactMap { item -> SearchResult? in
            let text = item.title
            let nsRange = NSRange(text.startIndex..., in: text)
            guard let match = regex.firstMatch(in: text, range: nsRange),
                  let range = Range(match.range, in: text)
            else {
                return nil
            }
            return SearchResult(item: item, score: 0, matchedRanges: [range])
        }
    }

    // MARK: - Image Text Search

    /// Literal on purpose, even in fuzzy mode: fuzzy only needs the letters in order, so
    /// a page of text would match nearly anything.
    private func imageTextSearch(_ query: String, _ items: [ClipboardItem]) -> [SearchResult] {
        let folded = ImageTextFacts.fold(query)

        return items.compactMap { item -> SearchResult? in
            guard let facts = item.imageTextFacts,
                  let range = facts.searchable.range(of: folded, options: .literal)
            else {
                return nil
            }
            let offset = facts.searchable.distance(from: facts.searchable.startIndex, to: range.lowerBound)
            return SearchResult(
                item: item, score: 0, matchedRanges: [],
                snippet: Self.snippet(of: facts.displayText, matchOffset: offset)
            )
        }
    }

    /// One line at a time, and only the start of each: this runs on the main thread at
    /// every keystroke, and a backtracking pattern over a whole page could freeze the
    /// panel. The bound is the one titles already have.
    private func imageTextRegexSearch(_ query: String, _ items: [ClipboardItem]) -> [SearchResult] {
        guard let regex = makeRegex(query) else { return [] }

        return items.compactMap { item -> SearchResult? in
            guard let text = item.recognizedText, !text.isEmpty else { return nil }
            for line in text.split(whereSeparator: \.isNewline) {
                let searched = String(line.prefix(Constants.maxTitleLength))
                let nsRange = NSRange(searched.startIndex..., in: searched)
                guard let match = regex.firstMatch(in: searched, range: nsRange),
                      let range = Range(match.range, in: searched)
                else { continue }
                let offset = searched.distance(from: searched.startIndex, to: range.lowerBound)
                return SearchResult(
                    item: item, score: 0, matchedRanges: [],
                    snippet: Self.snippet(of: searched, matchOffset: offset)
                )
            }
            return nil
        }
    }

    private static let snippetLength = 60
    /// Characters kept before the match. Small, because the row truncates at the tail.
    private static let snippetLead = 12

    /// At most `snippetLength` characters on one line, starting just before the match,
    /// with "…" on each side that was cut.
    private static func snippet(of text: String, matchOffset: Int) -> String {
        func index(_ offset: Int) -> String.Index {
            text.index(text.startIndex, offsetBy: offset, limitedBy: text.endIndex) ?? text.endIndex
        }

        var start = text.startIndex
        var end = text.endIndex
        if index(snippetLength) < text.endIndex {
            let startOffset = max(0, matchOffset - snippetLead)
            start = index(startOffset)
            end = index(startOffset + snippetLength - 2)
        }
        let body = String(text[start..<end].map { $0.isNewline ? " " : $0 })
        return (start > text.startIndex ? "…" : "") + body + (end < text.endIndex ? "…" : "")
    }
}
