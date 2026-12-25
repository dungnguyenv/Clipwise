import Foundation

// Reads one image on stdin, prints an `OCRResponse` as JSON and exits. Vision keeps
// ~100 MB once used, so it lives in this short-lived process and never in the app.

guard let image = loadImage(FileHandle.standardInput.readDataToEndOfFile()) else {
    exit(OCRExitCode.unreadableImage)
}

do {
    let json = try JSONEncoder().encode(OCRResponse(text: readText(in: image)))
    try FileHandle.standardOutput.write(contentsOf: json)
} catch {
    exit(1)
}
