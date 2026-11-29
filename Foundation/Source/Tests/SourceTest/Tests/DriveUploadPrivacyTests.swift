import CoreGraphics
import Foundation
import ImageIO
@testable import Network
import XCTest

// Builds multipart requests with synthetic files only; no server, login or simulator.
final class DriveUploadPrivacyTests: XCTestCase {
    private let network = Network(base: URL(string: "https://example.invalid")!, credential: "fixture-token")
    private let marker = Data("KIMIS-PRIVATE-TEST-MARKER".utf8)

    func testJPEGMultipartDropsEXIFAndGPSAndBakesOrientationEvenWithWrongExtension() throws {
        let raw = try makeImage(type: "public.jpeg", properties: [
            kCGImagePropertyOrientation as String: 6,
            kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifUserComment as String: "PRIVATE-EXIF-COMMENT"],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 12.5, kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 42.5, kCGImagePropertyGPSLongitudeRef as String: "W",
            ],
        ])
        let originalProperties = try properties(raw)
        XCTAssertNotNil(originalProperties[kCGImagePropertyExifDictionary as String])
        XCTAssertNotNil(originalProperties[kCGImagePropertyGPSDictionary as String])
        XCTAssertEqual(originalProperties[kCGImagePropertyOrientation as String] as? Int, 6)

        let uploaded = try payload(for: raw, name: "image.bin")
        XCTAssertNotEqual(uploaded, raw)
        try assertClean(uploaded, type: "public.jpeg", width: 4, height: 8)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try source(uploaded), 0, nil))
        let pixels = try XCTUnwrap(CGContext(
            data: nil, width: 4, height: 8, bitsPerComponent: 8, bytesPerRow: 16,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
        ))
        pixels.draw(image, in: CGRect(x: 0, y: 0, width: 4, height: 8))
        let bytes = try XCTUnwrap(pixels.data).assumingMemoryBound(to: UInt8.self)
        // Orientation 6 makes the original red left half the top of the image.
        XCTAssertGreaterThan(bytes[16], bytes[18])
        XCTAssertGreaterThan(bytes[96 + 2], bytes[96])
    }

    func testPNGMultipartRemovesEXIFAndTextWithoutChangingAlphaOrPixels() throws {
        // An 8x4 RGBA image with opaque red and half-transparent blue halves.
        let clean = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAECAYAAACzzX7wAAAAFUlEQVR4nGP4z8DwHxkDUQMKpr0CAJB+N9GSCHBfAAAAAElFTkSuQmCC"))
        let raw = insertingPNGChunks(into: clean)
        XCTAssertNotNil(raw.range(of: marker))
        let uploaded = try payload(for: raw, name: "transparent.png")
        XCTAssertNil(uploaded.range(of: marker))
        XCTAssertNil(uploaded.range(of: Data("eXIf".utf8)))
        try assertClean(uploaded, type: "public.png", width: 8, height: 4)
        let original = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try source(clean), 0, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try source(uploaded), 0, nil))
        XCTAssertEqual(image.alphaInfo, original.alphaInfo)
        XCTAssertEqual(image.dataProvider?.data, original.dataProvider?.data)
    }

    func testAPNGMultipartKeepsOriginalFramesBlendDisposalAndTiming() throws {
        // Two RGBA frames, second frame is a partially transparent 1x1 overlay.
        let clean = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAACGFjVEwAAAACAAAAA2qEwsoAAAAaZmNUTAAAAAAAAAACAAAAAQAAAAAAAAAAAAwAZAAAQ/CU4gAAAA9JREFUeJxj+M/AAEQMDAAM/AH/XP0UlQAAABpmY1RMAAAAAQAAAAEAAAABAAAAAQAAAAAAGQBkAQF8Rz56AAAAEWZkQVQAAAACeJxjYGD43wAAAoMBgFC3VnoAAAAASUVORK5CYII="))
        XCTAssertEqual(CGImageSourceGetCount(try source(clean)), 2)
        XCTAssertEqual(try payload(for: insertingPNGChunks(into: clean), name: "animation.png"), clean)
    }

    func testGIFMultipartKeepsFramesAndLoopButDropsCommentsAndApplicationMetadata() throws {
        let header = Data("GIF89a".utf8) + Data([1, 0, 1, 0, 0x80, 0, 0, 255, 0, 0, 0, 0, 255])
        let loop = Data([0x21, 0xff, 0x0b]) + Data("NETSCAPE2.0".utf8) + Data([3, 1, 2, 0, 0])
        let comment = Data([0x21, 0xfe, UInt8(marker.count)]) + marker + Data([0])
        let app = Data([0x21, 0xff, 0x0b]) + Data("PRIVATEAPP1".utf8) + Data([UInt8(marker.count)]) + marker + Data([0])
        func frame(_ duration: UInt8, _ pixels: UInt8) -> Data {
            Data([0x21, 0xf9, 4, 9, duration, 0, 1, 0, 0x2c, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, pixels, 1, 0])
        }
        let frames = frame(7, 0x44) + frame(19, 0x4c) + Data([0x3b])
        let clean = header + loop + frames
        XCTAssertEqual(CGImageSourceGetCount(try source(clean)), 2)
        XCTAssertEqual(try payload(for: header + loop + comment + app + frames, name: "animation.gif"), clean)
    }

    func testAnimatedWebPKeepsImageChunksAndClearsEXIFAndXMPBits() throws {
        let clean = try XCTUnwrap(Data(base64Encoded: "UklGRoQAAABXRUJQVlA4WAoAAAASAAAAAQAAAAAAQU5JTQYAAAAAAAAAAwBBTk1GKAAAAAAAAAAAAAEAAAAAAFAAAABWUDhMEAAAAC8BAAAQDxDzH/MfjIzofwBBTk1GKAAAAAAAAAAAAAEAAAAAAKAAAAFWUDhMEAAAAC8BAAAQDxAx//MfjIzofwA="))
        // On systems without a WebP decoder, recognized WebP must still be blocked.
        guard CGImageSourceCreateWithData(clean as CFData, nil) != nil else {
            XCTAssertThrowsError(try payload(for: clean, name: "animated.webp"))
            throw XCTSkip("No WebP decoder on this host; verified the upload is blocked")
        }
        var raw = clean
        raw[20] |= 0x0c
        raw.append(webPChunk("EXIF", data: tiffOrientation(1) + marker))
        raw.append(webPChunk("XMP ", data: marker))
        for (offset, byte) in bytes(UInt32(raw.count - 8), littleEndian: true).enumerated() { raw[4 + offset] = byte }
        XCTAssertEqual(try payload(for: raw, name: "animated.webp"), clean)
    }

    func testHEICStaysHEICWhenEncoderAvailable() throws {
        guard (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains("public.heic") == true
        else { throw XCTSkip("No HEIC writer on this host") }
        let image = try makeImage(type: "public.heic", properties: [
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 12.5, kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 42.5, kCGImagePropertyGPSLongitudeRef as String: "W",
            ],
        ], width: 96, height: 64)
        XCTAssertNotNil(try properties(image)[kCGImagePropertyGPSDictionary as String])
        try assertClean(payload(for: image, name: "camera.heic"), type: "public.heic", width: 96, height: 64)
    }

    func testNonImageBytesAreUnchanged() throws {
        XCTAssertEqual(try payload(for: marker, name: "text.txt"), marker)
        let audio = Data("RIFF\u{04}\0\0\0WAVE".utf8)
        XCTAssertEqual(try payload(for: audio, name: "recording.wav"), audio)
    }

    func testCorruptAndUnsupportedImagesFailBeforeATaskExists() throws {
        let corrupt = Data([0xff, 0xd8, 0xff, 0xe1, 0xff]) + marker
        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\"/>".utf8)
        let tiff = try makeImage(type: "public.tiff")
        for (data, name) in [(corrupt, "unknown.bin"), (marker, "broken.png"), (svg, "vector.bin"), (tiff, "unknown.bin")] {
            try withAsset(data, name: name) { url in
                dispatchAndWait {
                    XCTAssertThrowsError(try self.network.prepareDriveFileCreateRequest(asset: url))
                    var message: String?
                    XCTAssertNil(self.network.requestDriveFileCreate(asset: url, onPreparationError: { message = $0 }, setTask: { task in
                        task.cancel() // Keep this test offline even if the rejection regresses.
                        XCTFail("No task may be created for an unsafe image")
                    }, setProgress: { _ in
                        XCTFail("No upload may start for an unsafe image")
                    }))
                    XCTAssertEqual(try XCTUnwrap(message), DriveUploadImage.PreparationError.unsafeImage.errorDescription)
                }
            }
        }
    }

    func testRenamedJPEGXLContainerAndCodestreamAreNeverSentRaw() throws {
        let container = Data([0x00, 0x00, 0x00, 0x0c, 0x4a, 0x58, 0x4c, 0x20, 0x0d, 0x0a, 0x87, 0x0a])
        let codestream = Data([0xff, 0x0a])
        // Deliberately incomplete so the bytes alone must identify the file,
        // regardless of whether ImageIO supports JPEG XL on the test host.
        for signature in [container, codestream] {
            XCTAssertThrowsError(try payload(for: signature + marker, name: "private.bin")) { error in
                XCTAssertEqual(error as? DriveUploadImage.PreparationError, .unsafeImage)
            }
        }
    }

    func testPreparationErrorsHaveEnglishFallbackWithoutAppCatalog() {
        XCTAssertEqual(
            DriveUploadImage.PreparationError.invalidFileURL.localizedDescription,
            "Couldn’t read the image file. Please select the image again."
        )
        XCTAssertEqual(
            DriveUploadImage.PreparationError.unsafeImage.localizedDescription,
            "The original image wasn’t uploaded because its capture details and location information couldn’t be safely removed. Export the image as a JPEG or PNG and try again."
        )
    }

    private func payload(for data: Data, name: String) throws -> Data {
        try withAsset(data, name: name) { asset in
            var prepared: Result<URLRequest, Error>?
            dispatchAndWait {
                prepared = Result { try self.network.prepareDriveFileCreateRequest(asset: asset) }
            }
            let request = try XCTUnwrap(prepared).get()
            XCTAssertEqual(request.url?.path, "/api/drive/files/create")
            XCTAssertEqual(request.httpMethod, "POST")
            let body = try XCTUnwrap(request.httpBody)
            let header = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
            let boundary = try XCTUnwrap(header.components(separatedBy: "boundary=").last)
            let file = try XCTUnwrap(body.range(of: Data("name=\"file\"; filename=\"blob\"\r\n\r\n".utf8)))
            let next = try XCTUnwrap(body.range(of: Data("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"name\"\r\n\r\n\(name)".utf8)))
            XCTAssertNotNil(body.range(of: Data("name=\"i\"\r\n\r\nfixture-token".utf8)))
            XCTAssertEqual(try Data(contentsOf: asset), data, "Never mutate the selected file")
            return Data(body[file.upperBound ..< next.lowerBound])
        }
    }

    private func withAsset<T>(_ data: Data, name: String, body: (URL) throws -> T) throws -> T {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let asset = dir.appendingPathComponent(name)
        try data.write(to: asset)
        return try body(asset)
    }

    private func makeImage(type: String, properties: [String: Any] = [:], width: Int = 8, height: Int = 4) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data as CFMutableData, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func source(_ data: Data) throws -> CGImageSource {
        try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
    }

    private func properties(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source(data), 0, nil) as? [String: Any])
    }

    private func assertClean(_ data: Data, type: String, width: Int, height: Int) throws {
        XCTAssertEqual(CGImageSourceGetType(try source(data)) as String?, type)
        let props = try properties(data)
        XCTAssertNil(props[kCGImagePropertyExifDictionary as String])
        XCTAssertNil(props[kCGImagePropertyGPSDictionary as String])
        XCTAssertEqual(props[kCGImagePropertyOrientation as String] as? Int ?? 1, 1)
        XCTAssertEqual(props[kCGImagePropertyPixelWidth as String] as? Int, width)
        XCTAssertEqual(props[kCGImagePropertyPixelHeight as String] as? Int, height)
    }

    private func insertingPNGChunks(into data: Data) -> Data {
        Data(data.prefix(33)) + pngChunk("eXIf", data: tiffOrientation(1) + marker)
            + pngChunk("tEXt", data: Data("Comment\0".utf8) + marker) + Data(data.dropFirst(33))
    }

    private func tiffOrientation(_ value: UInt8) -> Data {
        Data([0x49, 0x49, 42, 0, 8, 0, 0, 0, 1, 0, 0x12, 1, 3, 0, 1, 0, 0, 0, value, 0, 0, 0, 0, 0, 0, 0])
    }

    private func pngChunk(_ type: String, data: Data) -> Data {
        let contents = Data(type.utf8) + data
        var crc = UInt32.max
        for byte in contents {
            crc ^= UInt32(byte)
            for _ in 0 ..< 8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xedb8_8320 : 0) }
        }
        return bytes(UInt32(data.count)) + contents + bytes(~crc)
    }

    private func webPChunk(_ type: String, data: Data) -> Data {
        Data(type.utf8) + bytes(UInt32(data.count), littleEndian: true) + data + Data(repeating: 0, count: data.count & 1)
    }

    private func bytes(_ value: UInt32, littleEndian: Bool = false) -> Data {
        Data((0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * (littleEndian ? $0 : 3 - $0))) })
    }
}
