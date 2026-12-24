import Foundation
import ImageIO
import Vision

// Reads one image on stdin, prints an `OCRResponse` as JSON and exits. Vision keeps
// ~100 MB once used, so it lives in this short-lived process and never in the app.

func finish(_ text: String) -> Never {
    guard let json = try? JSONEncoder().encode(OCRResponse(text: text)) else { exit(1) }
    FileHandle.standardOutput.write(json)
    exit(0)
}

let input = FileHandle.standardInput.readDataToEndOfFile()
guard let source = CGImageSourceCreateWithData(input as CFData, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
else {
    exit(OCRExitCode.unreadableImage)
}

// Vision refuses images under 3 pixels a side with an error. That is not a failure:
// nothing that small holds text.
guard image.width > 2, image.height > 2 else { finish("") }

let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
let orientation = (properties?[kCGImagePropertyOrientation] as? UInt32)
    .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up

let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.recognitionLanguages = ["vi-VT", "en-US"]

do {
    try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
} catch {
    exit(1)
}

finish((request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n"))
