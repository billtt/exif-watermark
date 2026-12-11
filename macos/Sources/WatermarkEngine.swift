import AppKit
import ImageIO
import UniformTypeIdentifiers

enum WatermarkStyle: String, CaseIterable, Identifiable {
    case embed = "签名叠加", bar = "相机信息栏"
    var id: String { rawValue }
}

struct WatermarkOptions: Equatable {
    var style: WatermarkStyle = .embed
    var showExif = true
    var center = false
    var size = 0.15
    var signatureLeft = 0.0
    var signatureBottom = 0.0
    var exifRight = 0.0
    var exifBottom = 0.0
    var quality = 0.95
    var signature: URL?
}

enum WatermarkError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let message): return message }
    }
}

struct RenderedPhoto {
    let image: CGImage
    let properties: [String: Any]
    let captureDate: Date?
    let summary: String
}

enum WatermarkEngine {
    static var resourceDirectory: URL {
        let bundled = Bundle.main.resourceURL!
        if FileManager.default.fileExists(atPath: bundled.appendingPathComponent("sig.png").path) { return bundled }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static func asset(_ name: String) -> URL { resourceDirectory.appendingPathComponent(name) }

    static func registerFont() {
        CTFontManagerRegisterFontsForURL(asset("RobotoMono.ttf") as CFURL, .process, nil)
    }

    static func discover(_ urls: [URL]) -> [URL] {
        var result = Set<URL>()
        func add(_ url: URL) {
            guard ["jpg", "jpeg"].contains(url.pathExtension.lowercased()),
                  url.deletingPathExtension().lastPathComponent.range(of: "-sig(-[0-9]+)?$", options: [.regularExpression, .caseInsensitive]) == nil,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return }
            result.insert(url.standardizedFileURL.resolvingSymlinksInPath())
        }
        for url in urls {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                    for case let file as URL in enumerator { add(file) }
                }
            } else { add(url) }
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    static func metadataText(_ properties: [String: Any]) -> String {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        var camera = [String]()
        if let model = tiff[kCGImagePropertyTIFFModel as String] as? String { camera.append(model.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if let lens = exif[kCGImagePropertyExifLensModel as String] as? String { camera.append(lens) }
        var values = [String]()
        if let focal = exif[kCGImagePropertyExifFocalLength as String] as? NSNumber { values.append("\(focal.stringValue)mm") }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first { values.append("ISO \(iso)") }
        if let aperture = exif[kCGImagePropertyExifFNumber as String] as? NSNumber { values.append("f/\(aperture.stringValue)") }
        if let time = exif[kCGImagePropertyExifExposureTime as String] as? NSNumber, time.doubleValue > 0 {
            let seconds = time.doubleValue
            values.append(seconds < 1 ? "1/\(Int((1 / seconds).rounded()))s" : "\(time.stringValue)s")
        }
        return [camera.joined(separator: " + "), values.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: "  |  ")
    }

    static func captureDate(_ properties: [String: Any]) -> Date? {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        guard let value = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let offset = exif["OffsetTimeOriginal"] as? String {
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
            return formatter.date(from: value + offset)
        }
        return formatter.date(from: value)
    }

    static func render(_ input: URL, options: WatermarkOptions, maxDimension: Int? = nil) throws -> RenderedPhoto {
        guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
              var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            throw WatermarkError.message("无法读取照片：\(input.lastPathComponent)")
        }
        let fullSize = max((properties[kCGImagePropertyPixelWidth as String] as? Int) ?? 1, (properties[kCGImagePropertyPixelHeight as String] as? Int) ?? 1)
        guard let original = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension.map { min($0, fullSize) } ?? fullSize
        ] as CFDictionary) else { throw WatermarkError.message("无法解码照片") }
        let width = original.width
        let photoHeight = original.height
        let barHeight = options.style == .bar ? max(1, Int(Double(width) * 400 / 6400)) : 0
        let height = photoHeight + barHeight
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw WatermarkError.message("照片过大，无法分配图像内存")
        }
        context.interpolationQuality = .high
        context.draw(original, in: CGRect(x: 0, y: barHeight, width: width, height: photoHeight))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        let summary = metadataText(properties)
        let w = CGFloat(width)
        let h = CGFloat(height)
        let fontSize = max(1, w * (options.style == .bar ? 80 / 6400 : 60 / 5120))
        var textHeight: CGFloat = 0
        if options.style == .bar {
            let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
            let make = (tiff[kCGImagePropertyTIFFMake as String] as? String ?? "").lowercased()
            let template = make.contains("sony") ? "watermark-sony.png" : make.contains("hasselblad") ? "watermark-hasselblad.png" : nil
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: width, height: barHeight).fill()
            if let template, let image = NSImage(contentsOf: asset(template)) {
                image.draw(in: NSRect(x: 0, y: 0, width: width, height: barHeight))
            }
        }
        if options.showExif && !summary.isEmpty {
            let availableWidth = options.style == .bar ? w * 0.88 : max(1, w * (0.98 - options.exifRight))
            var font = NSFont(name: "RobotoMono-Regular", size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            let measured = (summary as NSString).size(withAttributes: [.font: font]).width
            if measured > availableWidth { font = NSFont(descriptor: font.fontDescriptor, size: max(1, fontSize * availableWidth / measured)) ?? font }
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(white: options.style == .bar ? 0.55 : 0.65, alpha: 1)]
            let size = (summary as NSString).size(withAttributes: attributes)
            textHeight = size.height
            let x: CGFloat
            let y: CGFloat
            if options.style == .bar {
                x = w * 0.1
                y = (CGFloat(barHeight) - size.height) / 2
            } else {
                x = options.center ? (w - size.width) / 2 : w - size.width - w * options.exifRight - fontSize / 5
                y = size.height * 0.7 + w * options.exifBottom
            }
            (summary as NSString).draw(at: NSPoint(x: max(0, x), y: min(h - size.height, y)), withAttributes: attributes)
        }
        if options.style == .embed {
            guard let signature = NSImage(contentsOf: options.signature ?? asset("sig.png")), signature.size.width > 0 else {
                throw WatermarkError.message("无法读取签名图片，请选择有效的 PNG 文件")
            }
            let sw = min(w * 0.95, max(CGFloat(width), CGFloat(photoHeight)) * options.size,
                         CGFloat(photoHeight) * 0.9 * signature.size.width / signature.size.height)
            let sh = sw * signature.size.height / signature.size.width
            let x = options.center ? (w - sw) / 2 : w * (0.01 + options.signatureLeft)
            let y = options.center ? w * 0.01 + (textHeight > 0 ? textHeight * 1.7 + w * options.exifBottom : 0) : w * (0.01 + options.signatureBottom)
            signature.draw(in: NSRect(x: min(w - sw, x), y: min(h - sh, y), width: sw, height: sh), from: .zero, operation: .plusLighter, fraction: 0.6)
        }
        guard let output = context.makeImage() else { throw WatermarkError.message("无法生成水印图片") }
        // Pixels have already been rotated by ImageIO; normalize all orientation/dimension tags.
        properties[kCGImagePropertyOrientation as String] = 1
        properties[kCGImagePropertyPixelWidth as String] = width
        properties[kCGImagePropertyPixelHeight as String] = height
        var tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        tiff[kCGImagePropertyTIFFOrientation as String] = 1
        properties[kCGImagePropertyTIFFDictionary as String] = tiff
        var exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        exif[kCGImagePropertyExifPixelXDimension as String] = width
        exif[kCGImagePropertyExifPixelYDimension as String] = height
        properties[kCGImagePropertyExifDictionary as String] = exif
        return RenderedPhoto(image: output, properties: properties, captureDate: captureDate(properties), summary: summary)
    }

    static func export(_ input: URL, directory: URL, options: WatermarkOptions) throws -> URL {
        let rendered = try render(input, options: options)
        let temporary = directory.appendingPathComponent(".watermark-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw WatermarkError.message("无法写入输出文件夹")
        }
        var metadata = rendered.properties
        metadata[kCGImageDestinationLossyCompressionQuality as String] = options.quality
        CGImageDestinationAddImage(destination, rendered.image, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw WatermarkError.message("保存 JPEG 失败") }
        if let date = rendered.captureDate {
            try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: temporary.path)
        }
        let base = input.deletingPathExtension().lastPathComponent + "-sig"
        // moveItem refuses to replace an existing file, including files created during export.
        for index in 0..<100_000 {
            let name = base + (index == 0 ? "" : "-\(index)") + ".jpg"
            let target = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: target.path) { continue }
            do { try FileManager.default.moveItem(at: temporary, to: target); return target }
            catch { if FileManager.default.fileExists(atPath: target.path) { continue }; throw error }
        }
        throw WatermarkError.message("同名输出文件过多")
    }
}
