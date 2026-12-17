import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Only the bytes returned by this helper may be used in the Drive multipart body.
enum DriveUploadImage {
    // The uploader allows several simultaneous sends; do not decode several large
    // still images (and their encoder buffers) in memory at the same time.
    private static let stillEncoderLock = NSLock()

    enum PreparationError: LocalizedError {
        case invalidFileURL, unsafeImage

        var errorDescription: String? {
            // Kimis owns these strings in its main bundle; standalone SwiftPM
            // clients without the catalog fall back to the English keys.
            switch self {
            case .invalidFileURL:
                NSLocalizedString(
                    "Couldn’t read the image file. Please select the image again.",
                    bundle: .main,
                    comment: "Drive upload error when the selected file is not local"
                )
            case .unsafeImage:
                NSLocalizedString(
                    "The original image wasn’t uploaded because its capture details and location information couldn’t be safely removed. Export the image as a JPEG or PNG and try again.",
                    bundle: .main,
                    comment: "Drive upload error when image metadata cannot be safely removed"
                )
            }
        }
    }

    static func prepare(_ data: Data, filename: String) throws -> Data {
        try autoreleasepool {
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            let source = CGImageSourceCreateWithData(data as CFData, options)
            // Prefer the bytes over the extension. An image-looking filename or header is
            // still a reason to reject an unsupported or damaged file, not send it raw.
            let hint = signature(in: data)
            let type = source.flatMap { CGImageSourceGetType($0) }.map { $0 as String }
            guard hint != nil || isImageType(type) || hasImageExtension(filename) || hasOtherImageHeader(data)
            else { return data }
            guard let source, let type, hint == nil || hint == type,
                  CGImageSourceGetStatus(source) == .statusComplete,
                  CGImageSourceGetCount(source) > 0
            else { throw PreparationError.unsafeImage }

            switch type {
            case "public.png":
                return try cleanPNG(data, source: source)
            case "com.compuserve.gif":
                guard try orientation(of: source) == 1 else { throw PreparationError.unsafeImage }
                return try cleanGIF(data)
            case "org.webmproject.webp":
                guard try orientation(of: source) == 1 else { throw PreparationError.unsafeImage }
                return try cleanWebP(data)
            case "public.jpeg", "public.heic", "public.heif":
                return try encodeStill(source, as: type)
            default:
                throw PreparationError.unsafeImage
            }
        }
    }

    private static func isImageType(_ identifier: String?) -> Bool {
        guard let identifier else { return false }
        if #available(macOS 11.0, iOS 14.0, *) {
            return UTType(identifier)?.conforms(to: .image) == true
        }
        // The app deploys to iOS 16; keep standalone Source compatible with macOS 10.15.
        return identifier != "com.adobe.pdf" && (CGImageSourceCopyTypeIdentifiers() as? [String])?.contains(identifier) == true
    }

    private static func hasImageExtension(_ filename: String) -> Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        if #available(macOS 11.0, iOS 14.0, *), UTType(filenameExtension: ext)?.conforms(to: .image) == true {
            return true
        }
        return ["jpg", "jpeg", "jpe", "jfif", "jxl", "png", "apng", "gif", "heic", "heif", "heics", "avif", "webp",
                "bmp", "tif", "tiff", "dng", "raw", "ico", "svg", "svgz", "psd", "jp2"].contains(ext)
    }

    private static func signature(in data: Data) -> String? {
        if data.starts(with: [0xff, 0xd8]) { return "public.jpeg" }
        if data.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) { return "public.png" }
        if data.starts(with: "GIF87a".utf8) || data.starts(with: "GIF89a".utf8) { return "com.compuserve.gif" }
        if data.starts(with: "RIFF".utf8), data.dropFirst(8).starts(with: "WEBP".utf8) { return "org.webmproject.webp" }
        return nil
    }

    private static func hasOtherImageHeader(_ data: Data) -> Bool {
        // JPEG XL can carry EXIF even where ImageIO lacks a decoder. Recognize
        // both the boxed container and the raw codestream before passing bytes through.
        if data.starts(with: [0x00, 0x00, 0x00, 0x0c, 0x4a, 0x58, 0x4c, 0x20, 0x0d, 0x0a, 0x87, 0x0a])
            || data.starts(with: [0xff, 0x0a])
        {
            return true
        }
        if data.starts(with: [0x49, 0x49, 42, 0]) || data.starts(with: [0x4d, 0x4d, 0, 42]) { return true }
        if data.count >= 16, data.dropFirst(4).starts(with: "ftyp".utf8) {
            // Image-only ISO BMFF brands. Do not classify ordinary MP4/MOV as images.
            let brands = ["avif", "avis", "heic", "heix", "hevc", "hevx", "mif1", "msf1"]
            let end = min(data.count, integer(data, at: 0, size: 4, littleEndian: false), 64)
            for offset in stride(from: 8, through: end - 4, by: 4) where offset != 12 {
                if brands.contains(String(decoding: data[offset ..< offset + 4], as: UTF8.self)) { return true }
            }
        }
        let prefix = String(decoding: data.prefix(512), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        return prefix.hasPrefix("<svg ") || prefix.hasPrefix("<svg>") || prefix.hasPrefix("<svg\n")
    }

    private static func properties(of source: CGImageSource, at index: Int = 0) -> [String: Any] {
        CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] ?? [:]
    }

    private static func orientation(of source: CGImageSource, at index: Int = 0) throws -> Int {
        let value = properties(of: source, at: index)[kCGImagePropertyOrientation as String] as? Int ?? 1
        guard (1 ... 8).contains(value) else { throw PreparationError.unsafeImage }
        return value
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly: true
        default: false
        }
    }

    private static func encodeStill(_ source: CGImageSource, as type: String) throws -> Data {
        // A camera HEIC or JPEG can hold more than one image (the second eye of a spatial
        // photo, say), besides hidden gain maps, depth and thumbnails. Only the primary
        // image, the one Photos shows, is decoded and re-encoded; nothing else is sent.
        let count = CGImageSourceGetCount(source)
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let properties = properties(of: source, at: index)
        let orientation = try orientation(of: source, at: index)
        // Transparency the source declares must survive the re-encode. An opaque photo
        // may still decode with an alpha channel (macOS and Mac Catalyst do this when
        // applying orientation), which the HEIC encoder rightly drops again.
        let sourceHasAlpha = properties[kCGImagePropertyHasAlpha as String] as? Bool == true
        guard index < count, type != "public.png" || count == 1,
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int, height > 0,
              // Bound full-resolution decoding, especially with concurrent uploads.
              width <= 64_000_000 / height
        else { throw PreparationError.unsafeImage }

        stillEncoderLock.lock()
        defer { stillEncoderLock.unlock() }
        let image: CGImage?
        if orientation == 1 {
            image = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        } else {
            // Generate from the main image, never the embedded thumbnail. The maximum
            // is the original long edge, so ImageIO applies orientation without downsizing.
            image = CGImageSourceCreateThumbnailAtIndex(source, index, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            ] as CFDictionary)
        }
        let swapped = orientation >= 5
        guard let image, image.width == (swapped ? height : width), image.height == (swapped ? width : height),
              !sourceHasAlpha || hasAlpha(image),
              CGImageSourceGetStatusAtIndex(source, index) == .statusComplete
        else { throw PreparationError.unsafeImage }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, type as CFString, 1, nil)
        else { throw PreparationError.unsafeImage }
        // Do not copy source properties, thumbnails, auxiliary images, or metadata.
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw PreparationError.unsafeImage }
        let rendered = output as Data
        // ImageIO can generate fresh EXIF even when no metadata was supplied.
        let clean: Data
        switch type {
        case "public.jpeg":
            clean = try stripGeneratedJPEGMetadata(rendered)
        case "public.png":
            guard let source = CGImageSourceCreateWithData(rendered as CFData, nil) else { throw PreparationError.unsafeImage }
            clean = try cleanPNG(rendered, source: source, normalizeOrientation: false)
        default:
            clean = rendered
        }
        guard let check = CGImageSourceCreateWithData(clean as CFData, nil),
              CGImageSourceGetType(check) as String? == type,
              CGImageSourceGetStatus(check) == .statusComplete,
              CGImageSourceGetCount(check) == 1, try self.orientation(of: check) == 1
        else { throw PreparationError.unsafeImage }
        let cleanProperties = self.properties(of: check)
        guard cleanProperties[kCGImagePropertyExifDictionary as String] == nil,
              cleanProperties[kCGImagePropertyGPSDictionary as String] == nil,
              cleanProperties[kCGImagePropertyIPTCDictionary as String] == nil,
              cleanProperties[kCGImagePropertyMakerAppleDictionary as String] == nil,
              cleanProperties[kCGImagePropertyPixelWidth as String] as? Int == image.width,
              cleanProperties[kCGImagePropertyPixelHeight as String] as? Int == image.height,
              type == "public.jpeg" || !sourceHasAlpha || cleanProperties[kCGImagePropertyHasAlpha as String] as? Bool == true
        else { throw PreparationError.unsafeImage }
        return clean
    }

    // Only used on a freshly encoded JPEG, never on an untrusted input scan. Drop
    // APP1 (EXIF/XMP), APP13 (IPTC) and other private markers while retaining color
    // support (JFIF, ICC, Adobe). Pixel scan bytes have already been regenerated.
    private static func stripGeneratedJPEGMetadata(_ data: Data) throws -> Data {
        guard signature(in: data) == "public.jpeg" else { throw PreparationError.unsafeImage }
        var output = Data(data.prefix(2))
        var index = 2
        while data.count - index >= 4, data[index] == 0xff {
            let marker = data[index + 1]
            let length = integer(data, at: index + 2, size: 2, littleEndian: false)
            guard length >= 2, length <= data.count - index - 2 else { break }
            if marker == 0xda {
                output.append(contentsOf: data[index...])
                return output
            }
            let end = index + 2 + length
            if marker != 0xfe, !(0xe0 ... 0xef).contains(marker) || [0xe0, 0xe2, 0xee].contains(marker) {
                output.append(contentsOf: data[index ..< end])
            }
            index = end
        }
        throw PreparationError.unsafeImage
    }
}

// Allowlist rendering blocks instead of re-encoding animation: this preserves the original
// frame rectangles, blend/disposal, timing, looping and transparency, even on OS versions
// where ImageIO can't reliably write the animation. Never copy comments or private extensions.
private extension DriveUploadImage {
    static func cleanPNG(_ data: Data, source: CGImageSource, normalizeOrientation: Bool = true) throws -> Data {
        var output = Data(data.prefix(8))
        let rendering: Set<String> = [
            "IHDR", "PLTE", "IDAT", "IEND", "tRNS", "cHRM", "gAMA", "iCCP", "sBIT", "sRGB",
            "cICP", "mDCV", "cLLI", "bKGD", "pHYs",
        ]
        var index = 8
        var exifOrientation: Int?
        var animated = false
        while data.count - index >= 12 {
            let length = integer(data, at: index, size: 4, littleEndian: false)
            guard length <= data.count - index - 12 else { break }
            let type = String(decoding: data[index + 4 ..< index + 8], as: UTF8.self)
            let end = index + 12 + length
            switch type {
            case "eXIf":
                guard exifOrientation == nil else { throw PreparationError.unsafeImage }
                exifOrientation = try tiffOrientation(data[index + 8 ..< end - 4])
            case "acTL", "fcTL", "fdAT":
                animated = true
                output.append(contentsOf: data[index ..< end])
            default:
                if rendering.contains(type) {
                    output.append(contentsOf: data[index ..< end])
                } else if data[index + 4] & 0x20 == 0 { // Unknown critical chunk.
                    throw PreparationError.unsafeImage
                }
            }
            if type == "IEND", length == 0 {
                let imageOrientation = try orientation(of: source)
                if imageOrientation == 1, exifOrientation ?? 1 == 1 { return output }
                // Let ImageIO bake a recognized rotation/reflection for a still image.
                guard normalizeOrientation, !animated, exifOrientation == nil || exifOrientation == imageOrientation
                else { throw PreparationError.unsafeImage }
                return try encodeStill(source, as: "public.png")
            }
            index = end
        }
        throw PreparationError.unsafeImage
    }

    static func cleanGIF(_ data: Data) throws -> Data {
        guard data.count >= 13 else { throw PreparationError.unsafeImage }
        var index = 13 + gifPaletteSize(data[10])
        guard index <= data.count else { throw PreparationError.unsafeImage }
        var output = Data(data.prefix(index))
        var sawImage = false
        while index < data.count {
            let start = index
            switch data[index] {
            case 0x2c: // Image descriptor, optional local palette, LZW code size, sub-blocks.
                guard data.count - index >= 10 else { throw PreparationError.unsafeImage }
                let blocks = index + 11 + gifPaletteSize(data[index + 9])
                index = try gifSubBlocksEnd(data, from: blocks)
                output.append(contentsOf: data[start ..< index])
                sawImage = true
            case 0x21: // Extension; keep graphic control and canonical loop extensions only.
                guard data.count - index >= 3 else { throw PreparationError.unsafeImage }
                let label = data[index + 1]
                index = try gifSubBlocksEnd(data, from: start + 2)
                if label == 0xf9 {
                    guard index - start == 8, data[start + 2] == 4 else { throw PreparationError.unsafeImage }
                    output.append(contentsOf: data[start ..< index])
                } else if label == 0xff, index - start >= 15,
                          [Data("NETSCAPE2.0".utf8), Data("ANIMEXTS1.0".utf8)].contains(Data(data[start + 3 ..< start + 14]))
                {
                    guard index - start == 19, data[start + 2] == 11,
                          data[start + 14] == 3, data[start + 15] == 1
                    else { throw PreparationError.unsafeImage }
                    output.append(contentsOf: data[start ..< index])
                } else if label == 0x01 { // Plain text is itself a rendered graphic.
                    throw PreparationError.unsafeImage
                }
            case 0x3b where sawImage:
                output.append(0x3b)
                return output
            default:
                throw PreparationError.unsafeImage
            }
        }
        throw PreparationError.unsafeImage
    }

    static func gifPaletteSize(_ flags: UInt8) -> Int {
        flags & 0x80 == 0 ? 0 : 3 << (Int(flags & 7) + 1)
    }

    static func gifSubBlocksEnd(_ data: Data, from start: Int) throws -> Int {
        var index = start
        while index < data.count {
            let count = Int(data[index])
            index += 1
            if count == 0 { return index }
            index += count
        }
        throw PreparationError.unsafeImage
    }

    static func cleanWebP(_ data: Data) throws -> Data {
        guard data.count >= 12 else { throw PreparationError.unsafeImage }
        let end = 8 + integer(data, at: 4, size: 4, littleEndian: true)
        guard (12 ... data.count).contains(end) else { throw PreparationError.unsafeImage }
        var output = Data(data.prefix(12))
        var index = 12
        var sawImage = false
        var sawExif = false
        while index < end {
            let chunk = try webPChunk(data, at: index, end: end)
            switch chunk.type {
            case "VP8X":
                guard chunk.payload.count == 10, index == 12 else { throw PreparationError.unsafeImage }
                let flagsIndex = output.count + 8
                output.append(contentsOf: data[index ..< chunk.payload.upperBound])
                output[flagsIndex] &= ~0x0c // Clear EXIF and XMP presence bits.
            case "EXIF":
                guard !sawExif, try tiffOrientation(data[chunk.payload]) == 1 else { throw PreparationError.unsafeImage }
                sawExif = true
            case "ANMF":
                guard chunk.payload.count >= 16 else { throw PreparationError.unsafeImage }
                // A frame may contain only alpha and image data. Reject extra nested
                // chunks rather than accidentally copying unfiltered frame metadata.
                var frameIndex = chunk.payload.lowerBound + 16
                var frameHasImage = false
                while frameIndex < chunk.payload.upperBound {
                    let child = try webPChunk(data, at: frameIndex, end: chunk.payload.upperBound)
                    guard ["ALPH", "VP8 ", "VP8L"].contains(child.type) else { throw PreparationError.unsafeImage }
                    if child.type != "ALPH" { frameHasImage = true }
                    guard child.next == child.payload.upperBound || data[child.payload.upperBound] == 0
                    else { throw PreparationError.unsafeImage }
                    frameIndex = child.next
                }
                guard frameHasImage else { throw PreparationError.unsafeImage }
                sawImage = true
                appendWebPChunk(data, to: &output, from: index, payload: chunk.payload)
            case "VP8 ", "VP8L", "ICCP", "ALPH", "ANIM":
                if chunk.type == "ANIM", chunk.payload.count != 6 { throw PreparationError.unsafeImage }
                if chunk.type == "VP8 " || chunk.type == "VP8L" { sawImage = true }
                appendWebPChunk(data, to: &output, from: index, payload: chunk.payload)
            default:
                break
            }
            index = chunk.next
        }
        guard sawImage else { throw PreparationError.unsafeImage }
        for byte in 0 ..< 4 { output[4 + byte] = UInt8(truncatingIfNeeded: (output.count - 8) >> (8 * byte)) }
        return output
    }

    static func webPChunk(_ data: Data, at index: Int, end: Int) throws -> (type: String, payload: Range<Int>, next: Int) {
        guard end - index >= 8 else { throw PreparationError.unsafeImage }
        let length = integer(data, at: index + 4, size: 4, littleEndian: true)
        let next = index + 8 + length + (length & 1)
        guard next <= end else { throw PreparationError.unsafeImage }
        return (String(decoding: data[index ..< index + 4], as: UTF8.self), index + 8 ..< index + 8 + length, next)
    }

    static func appendWebPChunk(_ data: Data, to output: inout Data, from start: Int, payload: Range<Int>) {
        output.append(contentsOf: data[start ..< payload.upperBound])
        if payload.count & 1 == 1 { output.append(0) }
    }

    // Some ImageIO versions ignore orientation in PNG/WebP EXIF. Read just IFD0's
    // orientation to avoid removing it blindly. No TIFF data is copied into the upload.
    static func tiffOrientation(_ data: Data) throws -> Int {
        let start = data.startIndex + (data.starts(with: [69, 120, 105, 102, 0, 0]) ? 6 : 0)
        guard data.endIndex - start >= 8 else { throw PreparationError.unsafeImage }
        let little = data[start] == 0x49 && data[start + 1] == 0x49
        func read(_ offset: Int, _ size: Int) -> Int { integer(data, at: offset, size: size, littleEndian: little) }
        guard (little || (data[start] == 0x4d && data[start + 1] == 0x4d)), read(start + 2, 2) == 42
        else { throw PreparationError.unsafeImage }
        let ifd = start + read(start + 4, 4)
        guard ifd >= start + 8, ifd <= data.endIndex - 2 else { throw PreparationError.unsafeImage }
        let count = read(ifd, 2)
        guard count <= (data.endIndex - ifd - 2) / 12 else { throw PreparationError.unsafeImage }
        var value: Int?
        for index in 0 ..< count {
            let entry = ifd + 2 + index * 12
            if read(entry, 2) == 0x0112 {
                let candidate = read(entry + 8, 2)
                guard value == nil, read(entry + 2, 2) == 3, read(entry + 4, 4) == 1, (1 ... 8).contains(candidate)
                else { throw PreparationError.unsafeImage }
                value = candidate
            }
        }
        return value ?? 1
    }

    static func integer(_ data: Data, at index: Int, size: Int, littleEndian: Bool) -> Int {
        (0 ..< size).reduce(0) { value, byte in
            (value << 8) | Int(data[index + (littleEndian ? size - 1 - byte : byte)])
        }
    }
}
