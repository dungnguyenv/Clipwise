import CoreGraphics
import Foundation
import ImageIO

/// The image upright and with nothing transparent behind its text, or `nil` when there is
/// nothing Vision could be given.
func loadImage(_ data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          // Vision refuses anything under 3 pixels a side with an error.
          image.width > 2, image.height > 2
    else { return nil }
    return flattened(upright(image, from: source))
}

/// Applies the EXIF orientation photos carry.
private func upright(_ image: CGImage, from source: CGImageSource) -> CGImage {
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    guard let orientation = properties?[kCGImagePropertyOrientation] as? Int, orientation != 1 else { return image }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: max(image.width, image.height),
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) ?? image
}

/// Vision treats transparent pixels as black, so dark text on a transparent background (an
/// exported equation, a logo) reads as nothing. Puts such an image on white, or on black
/// when what it shows is mostly light.
private func flattened(_ image: CGImage) -> CGImage {
    guard ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) else { return image }

    // A small copy is enough to tell whether anything is see-through and how light the rest is.
    let side = 64
    guard let sample = rgbContext(width: side, height: side) else { return image }
    sample.interpolationQuality = .medium
    sample.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    guard let bytes = sample.data?.assumingMemoryBound(to: UInt8.self) else { return image }
    var color = 0, alpha = 0
    for pixel in stride(from: 0, to: side * side * 4, by: 4) {
        // Premultiplied, so see-through pixels add little to either sum.
        color += (Int(bytes[pixel]) + Int(bytes[pixel + 1]) + Int(bytes[pixel + 2])) / 3
        alpha += Int(bytes[pixel + 3])
    }
    guard alpha < side * side * 255, let context = rgbContext(width: image.width, height: image.height) else {
        return image
    }

    let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    let background: CGFloat = color * 2 < alpha ? 1 : 0
    context.setFillColor(red: background, green: background, blue: background, alpha: 1)
    context.fill(bounds)
    context.draw(image, in: bounds)
    return context.makeImage() ?? image
}

private func rgbContext(width: Int, height: Int) -> CGContext? {
    CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
}
