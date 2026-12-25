import Foundation

/// What `ClipwiseOCR` prints on stdout when it exits 0. Compiled into the app and the
/// helper, so the two cannot disagree about it.
struct OCRResponse: Codable {
    let text: String
}

enum OCRExitCode {
    /// stdin held no image Vision could be given, so it was not run; retrying cannot help.
    /// Every other non-zero status is a failure that might not repeat.
    static let unreadableImage: Int32 = 2
}
