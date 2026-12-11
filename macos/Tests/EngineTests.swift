import AppKit
import ImageIO
import UniformTypeIdentifiers

@main
struct EngineTests {
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw WatermarkError.message("FAIL: " + message) }
        print("PASS: " + message)
    }

    static func fixture(_ url: URL, width: Int = 800, height: Int = 600, metadata: [String: Any] = [:]) throws {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.12, green: 0.28, blue: 0.38, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.8, green: 0.4, blue: 0.15, alpha: 1))
        context.fill(CGRect(x: 0, y: height / 2, width: width / 2, height: height / 2))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, metadata as CFDictionary)
        if !CGImageDestinationFinalize(destination) { throw WatermarkError.message("Cannot write fixture") }
    }

    static func main() throws {
        WatermarkEngine.registerFont()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("watermark-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("camera.JPG")
        let metadata: [String: Any] = [
            kCGImagePropertyOrientation as String: 6,
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFMake as String: "SONY", kCGImagePropertyTIFFModel as String: "ILCE-7RM5"],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2023:10:19 12:34:56",
                kCGImagePropertyExifLensModel as String: "FE 35mm F1.4 GM",
                kCGImagePropertyExifFNumber as String: 1.4,
                kCGImagePropertyExifFocalLength as String: 35,
                kCGImagePropertyExifExposureTime as String: 0.005,
                kCGImagePropertyExifISOSpeedRatings as String: [100]
            ]
        ]
        try fixture(input, metadata: metadata)
        let inputBytes = try Data(contentsOf: input)
        var options = WatermarkOptions()
        let rendered = try WatermarkEngine.render(input, options: options)
        try expect(rendered.image.width == 600 && rendered.image.height == 800, "EXIF orientation transforms pixels")
        try expect(rendered.properties[kCGImagePropertyOrientation as String] as? Int == 1, "Output orientation is normalized")
        try expect(rendered.summary.contains("1/200s") && rendered.summary.contains("ILCE-7RM5"), "Camera and exposure metadata formatted")
        let preview = try WatermarkEngine.render(input, options: options, maxDimension: 200)
        try expect(preview.image.width == 150 && preview.image.height == 200, "Preview uses correctly oriented reduced dimensions")
        let first = try WatermarkEngine.export(input, directory: root, options: options)
        let firstBytes = try Data(contentsOf: first)
        let second = try WatermarkEngine.export(input, directory: root, options: options)
        try expect(first.lastPathComponent == "camera-sig.jpg" && second.lastPathComponent == "camera-sig-1.jpg", "Repeated exports choose unique filenames")
        let unchangedOutput = try Data(contentsOf: first)
        let unchangedInput = try Data(contentsOf: input)
        try expect(firstBytes == unchangedOutput && inputBytes == unchangedInput, "Existing outputs and originals remain unchanged")
        let exportedSource = CGImageSourceCreateWithURL(first as CFURL, nil)!
        let exportedMetadata = CGImageSourceCopyPropertiesAtIndex(exportedSource, 0, nil) as! [String: Any]
        try expect(WatermarkEngine.metadataText(exportedMetadata).contains("ILCE-7RM5"), "Export preserves camera EXIF")
        let attributes = try FileManager.default.attributesOfItem(atPath: first.path)
        let expectedDate = WatermarkEngine.captureDate(metadata)!
        try expect(abs((attributes[.modificationDate] as! Date).timeIntervalSince(expectedDate)) < 1, "Modification time matches capture time")
        try expect(abs((attributes[.creationDate] as! Date).timeIntervalSince(expectedDate)) < 1, "Creation time matches capture time")
        options.style = .bar
        let bar = try WatermarkEngine.render(input, options: options)
        try expect(bar.image.height == 837, "Sony information bar extends the canvas")
        let plain = root.appendingPathComponent("plain.jpeg")
        try fixture(plain)
        let plainRender = try WatermarkEngine.render(plain, options: options)
        try expect(plainRender.summary.isEmpty && plainRender.image.height == 650, "Missing EXIF uses a generic bar without failure")
        options.style = .embed
        options.center = true
        options.showExif = false
        let noExif = try WatermarkEngine.export(plain, directory: root, options: options)
        try expect(FileManager.default.fileExists(atPath: noExif.path), "Centered signature works without EXIF")
        options.showExif = true
        _ = try WatermarkEngine.render(plain, options: options)
        print("PASS: Missing metadata also works with EXIF display enabled")
        let tiny = root.appendingPathComponent("tiny.jpg")
        try fixture(tiny, width: 1, height: 1)
        _ = try WatermarkEngine.render(tiny, options: options)
        print("PASS: Tiny image renders without zero-sized font or signature failure")
        let nested = root.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let signal = nested.appendingPathComponent("my-signal.jpg")
        try fixture(signal)
        let found = WatermarkEngine.discover([root, input])
        try expect(found.count == 4 && found.contains(signal), "Recursive discovery deduplicates, accepts JPEG variants, excludes outputs")
        options.signature = root.appendingPathComponent("missing.png")
        do {
            _ = try WatermarkEngine.export(plain, directory: root, options: options)
            throw WatermarkError.message("FAIL: Missing signature should fail")
        } catch WatermarkError.message(let message) {
            try expect(message.contains("签名"), "Invalid signature returns an actionable error")
        }
        options.signature = nil
        let corrupt = root.appendingPathComponent("broken.jpg")
        try Data("not an image".utf8).write(to: corrupt)
        do {
            _ = try WatermarkEngine.export(corrupt, directory: root, options: options)
            throw WatermarkError.message("FAIL: Corrupt image should fail")
        } catch WatermarkError.message(let message) {
            try expect(message.contains("读取"), "Corrupt image reports an error")
        }
        let remaining = try FileManager.default.contentsOfDirectory(atPath: root.path)
        try expect(!remaining.contains { $0.hasPrefix(".watermark-") }, "No temporary output files remain")
        print("All engine checks passed.")
    }
}
