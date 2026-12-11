import SwiftUI
import ImageIO

// Decode away from the main actor. Serial loading bounds concurrent image memory;
// the cache avoids decoding again as rows scroll into view or the sidebar resizes.
actor PhotoThumbnailCache {
    static let shared = PhotoThumbnailCache()
    private let cache = NSCache<NSURL, CGImage>()

    init() {
        cache.totalCostLimit = 64 * 1024 * 1024
        cache.countLimit = 100
    }

    func image(for url: URL) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        return autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary), !Task.isCancelled else { return nil }
            cache.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
            return image
        }
    }
}

@MainActor
final class PhotoThumbnailState: ObservableObject {
    @Published var image: NSImage?
    @Published var failed = false

    func load(_ url: URL) async {
        let decoded = await PhotoThumbnailCache.shared.image(for: url)
        guard !Task.isCancelled else { return }
        if let decoded {
            image = NSImage(cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
        } else {
            failed = true
        }
    }
}

struct PhotoThumbnailRow: View {
    let url: URL
    @StateObject private var thumbnail = PhotoThumbnailState()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let image = thumbnail.image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    ZStack {
                        Color(nsColor: .controlBackgroundColor)
                        if thumbnail.failed {
                            Image(systemName: "photo.badge.exclamationmark")
                                .foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .aspectRatio(4 / 3, contentMode: .fit)
                }
            }
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(url.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle)
                Text(thumbnail.failed ? "无法读取缩略图" : url.deletingLastPathComponent().lastPathComponent)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .task(id: url) { await thumbnail.load(url) }
    }
}
