import CoreGraphics
import Foundation
import Vision

/// Given a large image whole, Vision reports no error and silently finds little or none of
/// its text: 0 of 49 lines on a dense 3840×2160 page. So anything longer than this is read
/// in overlapping tiles.
private let tileSide = 1600
/// A tile longer than this is read again in halves when the first reading looks wrong.
private let rereadSide = 800
/// Must exceed the height of a line, so that each line is whole in some tile.
private let verticalOverlap = 200
/// Wider, so that a long key cut by both tiles' edges keeps enough characters in one of them
/// to be recognised as a secret.
private let horizontalOverlap = 320
/// Seconds of CPU time, after which the rest of a gigantic image is left unread. Not time on
/// the clock: what is read by then is stored for good, so a Mac that is busy or goes to
/// sleep must not cut an ordinary screenshot short.
private let cpuBudget = 30.0

/// The image's text, one line per line, in reading order.
func readText(in image: CGImage) throws -> String {
    let columns = spans(covering: image.width, overlap: horizontalOverlap)
    let rows = spans(covering: image.height, overlap: verticalOverlap)
    var lines: [Fragment] = []
    var cpuLimit: Double?

    for row in rows {
        var rowLines: [Fragment] = []
        for column in columns {
            if let cpuLimit, cpuTime() > cpuLimit { break }
            for fragment in try readTile(of: image, column: column, row: row) {
                if let index = rowLines.firstIndex(where: { $0.continues(into: fragment) }) {
                    rowLines[index].append(fragment)
                } else if !(lines + rowLines).contains(where: { $0.covers(fragment) }) {
                    // Otherwise the tile above kept the same line, just across the seam.
                    rowLines.append(fragment)
                }
            }
            // Counted from here because the first request on a Mac can take over a minute.
            if cpuLimit == nil { cpuLimit = cpuTime() + cpuBudget }
        }
        lines += rowLines
    }
    return lines.map(\.text).joined(separator: "\n")
}

/// Seconds of CPU time this process has used, on all threads.
private func cpuTime() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9
}

// MARK: - Tiles

/// One tile's extent along an axis.
private struct Span {
    let start: Int
    let length: Int
    /// Splits each overlap down the middle. What both tiles see whole belongs to the one
    /// owning its centre.
    let owned: ClosedRange<CGFloat>
    /// Where the previous tile ends and the next one starts; infinite at the image's edges.
    var previousEnd: CGFloat = -.infinity
    var nextStart: CGFloat = .infinity

    /// Whether this tile should keep a word. One cut by the tile's edge is left to the
    /// neighbour if that sees all of it. If neither does, both keep their part.
    func keeps(_ word: CGRect) -> Bool {
        let (cutLeft, cutRight) = cuts(word)
        // As in `cuts`, seen from the neighbour.
        let isWholeInPrevious = word.maxX < previousEnd - word.height
        let isWholeInNext = word.minX > nextStart + word.height
        if cutLeft { return !isWholeInPrevious }
        if cutRight { return !isWholeInNext }
        if word.midX < owned.lowerBound { return !isWholeInPrevious }
        if word.midX > owned.upperBound { return !isWholeInNext }
        return true
    }

    /// Whether a word may go on past either inner edge. A character the edge cuts through
    /// often goes unread, so a word can end up to about its height short of it.
    func cuts(_ word: CGRect) -> (left: Bool, right: Bool) {
        (
            previousEnd.isFinite && word.minX < CGFloat(start) + word.height,
            nextStart.isFinite && word.maxX > CGFloat(start + length) - word.height
        )
    }

    func halves(overlap: Int) -> [Span] {
        let half = (length + overlap) / 2
        let seam = CGFloat(start) + CGFloat(length) / 2
        return [
            Span(
                start: start, length: half, owned: owned.lowerBound...seam,
                previousEnd: previousEnd, nextStart: CGFloat(start + length - half)
            ),
            Span(
                start: start + length - half, length: half, owned: seam...owned.upperBound,
                previousEnd: CGFloat(start + half), nextStart: nextStart
            ),
        ]
    }
}

private func spans(covering length: Int, overlap: Int) -> [Span] {
    guard length > tileSide else {
        return [Span(start: 0, length: length, owned: -.infinity ... .infinity)]
    }
    let step = tileSide - overlap
    let count = (length - overlap + step - 1) / step
    let starts = (0..<count).map { $0 * (length - tileSide) / (count - 1) }
    func seam(after index: Int) -> CGFloat { CGFloat(starts[index] + tileSide + starts[index + 1]) / 2 }
    return starts.indices.map { index in
        let lower = index == 0 ? -.infinity : seam(after: index - 1)
        let upper = index == count - 1 ? .infinity : seam(after: index)
        return Span(
            start: starts[index], length: tileSide, owned: lower...upper,
            previousEnd: index == 0 ? -.infinity : CGFloat(starts[index - 1] + tileSide),
            nextStart: index == count - 1 ? .infinity : CGFloat(starts[index + 1])
        )
    }
}

// MARK: - Lines

/// A line of text, or the part of one that a tile owns. Its frame is in image pixels with a
/// top-left origin.
private struct Fragment {
    var text: String
    var frame: CGRect
    /// Whether the line goes on in the tile on either side.
    var isCutLeft = false
    var isCutRight = false

    func covers(_ other: Fragment) -> Bool {
        let shared = frame.intersection(other.frame)
        guard !shared.isNull else { return false }
        return shared.width * shared.height > 0.5 * other.frame.width * other.frame.height
    }

    /// Whether `next`, from the tile to the right, is the rest of this line.
    func continues(into next: Fragment) -> Bool {
        guard isCutRight || next.isCutLeft else { return false }
        let height = min(frame.height, next.frame.height)
        // A word cut by both tiles is in both, so the two may overlap, but `next` must add to
        // this line rather than repeat it.
        guard next.frame.maxX > frame.maxX + height / 2 else { return false }
        let sharedHeight = min(frame.maxY, next.frame.maxY) - max(frame.minY, next.frame.minY)
        return sharedHeight > 0.5 * height && next.frame.minX - frame.maxX < 1.5 * height
    }

    mutating func append(_ next: Fragment) {
        text = next.frame.minX < frame.maxX ? Self.join(text, next.text) : text + " " + next.text
        frame = frame.union(next.frame)
        isCutRight = next.isCutRight
    }

    /// Joins two readings that share the characters where they overlap, ignoring up to two
    /// at each cut end that may have been misread. When nothing matches both are kept
    /// apart: a repeated piece is better than a broken key that no longer looks like one.
    private static func join(_ left: String, _ right: String) -> String {
        for ignored in 0...4 {
            for ignoredLeft in max(0, ignored - 2)...min(2, ignored) {
                let head = left.dropLast(ignoredLeft)
                let tail = right.dropFirst(ignored - ignoredLeft)
                var length = min(head.count, tail.count)
                while length >= 4 {
                    if head.hasSuffix(tail.prefix(length)) { return String(head + tail.dropFirst(length)) }
                    length -= 1
                }
            }
        }
        return left + " " + right
    }
}

/// What Vision made of one tile.
private struct Reading {
    var fragments: [Fragment] = []
    /// Vision found nothing, or something upside down. Its confidence is no guide: it is
    /// sure of some of the junk.
    var isDoubtful = true
    /// The summed confidence of all upright lines, owned or not.
    var score: Float = 0
}

/// Some tiles full of text, or one column of them, Vision takes for upside down, at any tile
/// size and every time: it reports junk or nothing, yet reads the same text in a different
/// crop. So a doubtful reading gets a second look, and the better one is kept.
private func readTile(of image: CGImage, column: Span, row: Span) throws -> [Fragment] {
    let whole = try recognize(image, column: column, row: row)
    guard whole.isDoubtful, max(column.length, row.length) > rereadSide else { return whole.fragments }

    let halves = row.length >= column.length
        ? row.halves(overlap: verticalOverlap).map { (column, $0) }
        : column.halves(overlap: horizontalOverlap).map { ($0, row) }
    var again = Reading()
    for (column, row) in halves {
        let half = try recognize(image, column: column, row: row)
        again.fragments += half.fragments
        again.score += half.score
    }
    return again.score > whole.score ? again.fragments : whole.fragments
}

private func recognize(_ image: CGImage, column: Span, row: Span) throws -> Reading {
    let bounds = CGRect(x: column.start, y: row.start, width: column.length, height: row.length)
    guard let tile = image.cropping(to: bounds) else { return Reading() }

    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["vi-VT", "en-US"]
    try VNImageRequestHandler(cgImage: tile).perform([request])

    /// From Vision's unit square with a bottom-left origin.
    func inImage(_ box: CGRect) -> CGRect {
        CGRect(
            x: bounds.minX + box.minX * bounds.width, y: bounds.minY + (1 - box.maxY) * bounds.height,
            width: box.width * bounds.width, height: box.height * bounds.height
        )
    }

    let observations = request.results ?? []
    let fragments = observations.compactMap { observation -> Fragment? in
        guard let candidate = observation.topCandidates(1).first else { return nil }
        let frame = inImage(observation.boundingBox)
        // Both tiles may place a line on the seam slightly differently; letting both keep it
        // and dropping the repeat is better than losing it.
        guard row.owned.contains(frame.midY - 4) || row.owned.contains(frame.midY + 4) else { return nil }
        if column.owned.contains(frame.minX), column.owned.contains(frame.maxX) {
            return Fragment(text: candidate.string, frame: frame)
        }
        return ownedPart(of: candidate, frame: frame, column: column, inImage: inImage)
    }
    let upright = observations.filter { $0.topRight.x >= $0.topLeft.x }
    return Reading(
        fragments: fragments,
        isDoubtful: upright.isEmpty || upright.count < observations.count,
        score: upright.reduce(0) { $0 + $1.confidence }
    )
}

/// The words of a line that the tile keeps.
private func ownedPart(
    of candidate: VNRecognizedText, frame: CGRect, column: Span, inImage: (CGRect) -> CGRect
) -> Fragment? {
    let words = candidate.string.split(separator: " ").map { word -> (text: Substring, frame: CGRect) in
        let box = try? candidate.boundingBox(for: word.startIndex..<word.endIndex)
        return (word, box.map { inImage($0.boundingBox) } ?? frame)
    }
    let kept = words.indices.filter { column.keeps(words[$0].frame) }
    guard let first = kept.first, let last = kept.last else { return nil }
    return Fragment(
        text: words[first...last].map(\.text).joined(separator: " "),
        frame: words[first...last].reduce(CGRect.null) { $0.union($1.frame) },
        isCutLeft: first > words.startIndex || column.cuts(words[first].frame).left,
        isCutRight: last < words.endIndex - 1 || column.cuts(words[last].frame).right
    )
}
