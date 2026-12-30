import AppKit
import ClipboardCore
import LinkPresentation
import Vision

enum ImageTools {
    static func thumbnail(_ data: Data, maxPixels: Int = 700) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels] as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    static func pixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        // From 5 on, the orientation turns the picture on its side.
        let isTurned = info[kCGImagePropertyOrientation] as? Int ?? 1 >= 5
        return isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// The picture in full size, the way up it is shown.
    private static func upright(_ data: Data) -> CGImage? {
        guard let size = pixelSize(data), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height)] as CFDictionary)
    }

    static func rotated(_ data: Data, clockwise: Bool) -> Data? {
        guard let image = upright(data),
              let context = CGContext(data: nil, width: image.height, height: image.width, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        if clockwise {
            context.translateBy(x: 0, y: width)
            context.rotate(by: -.pi / 2)
        } else {
            context.translateBy(x: height, y: 0)
            context.rotate(by: .pi / 2)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}

enum TextRecognition {
    static func text(in data: Data) async -> String? {
        await Task.detached(priority: .utility) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            try? VNImageRequestHandler(data: data).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        }.value
    }
}

enum LinkPreview {
    @MainActor
    static func fetch(_ url: URL) async -> (title: String?, image: Data?) {
        let provider = LPMetadataProvider()
        provider.timeout = 12
        guard let metadata = try? await provider.startFetchingMetadata(for: url) else { return (nil, nil) }
        let image: Data? = await withCheckedContinuation { continuation in
            guard let item = metadata.imageProvider ?? metadata.iconProvider else { return continuation.resume(returning: nil) }
            item.loadDataRepresentation(forTypeIdentifier: "public.image") { data, _ in
                continuation.resume(returning: data.flatMap { ImageTools.thumbnail($0) })
            }
        }
        return (metadata.title, image)
    }
}
