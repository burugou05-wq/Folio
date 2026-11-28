import AppKit
import Foundation
import ImageIO

public actor ThumbnailCache {
    public static let shared = ThumbnailCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 400
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()

    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    public init() {}

    public func cachedImage(for key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    public func thumbnail(for url: URL, maxPixelSize: Int) async -> NSImage? {
        let key = "\(url.path)#\(maxPixelSize)"
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }

        if let existingTask = inFlight[key] {
            return await existingTask.value
        }

        let task = Task.detached(priority: .utility) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                return nil
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }

        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil

        if let image {
            let cost = Int(image.size.width * image.size.height * 4)
            cache.setObject(image, forKey: key as NSString, cost: cost)
        }
        return image
    }

    public func invalidate(url: URL) {
        // Known sizes used in UI
        for size in [360, 640, 1200] {
            cache.removeObject(forKey: "\(url.path)#\(size)" as NSString)
        }
    }
}
