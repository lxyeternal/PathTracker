import ImageIO
import UIKit
import os

/// Where pictures are decoded: a queue of their own, a few at a time. Decoding blocks its
/// thread, and a page of fifty pictures decoded in Swift's shared pool took every thread of
/// it; MapKit, waiting on that pool to tear down a map, then held the main thread and the
/// whole app froze.
enum ImageDecoder {
    nonisolated(unsafe) private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.addOperation { continuation.resume(returning: work()) }
        }
    }

    /// The same for a picture in a list: one scrolled past before its turn is left out, so the ones on screen don't
    /// wait behind it.
    static func runWhileWanted<T: Sendable>(_ work: @escaping @Sendable () -> T?) async -> T? {
        let gone = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await run { gone.withLock { $0 } ? nil : work() }
        } onCancel: {
            gone.withLock { $0 = true }
        }
    }

    /// A photo read no larger than it is shown, at a fraction of the work of reading it whole. `pixels` is its longer
    /// side, or its shorter one when it has to fill a square.
    static func thumbnail(_ data: Data, pixels: CGFloat, fillsSquare: Bool) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        var longest = pixels
        if fillsSquare, let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = about[kCGImagePropertyPixelWidth] as? CGFloat, let height = about[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 {
            // A panorama isn't read many times over for the little of it that shows.
            longest *= min(max(width, height) / min(width, height), 2.5)
        }
        let made = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longest] as CFDictionary)
        return made.map { UIImage(cgImage: $0) }
    }
}

/// Photos in the size lists show them, at hand: one scrolled back to is there in its first frame.
enum Thumbnails {
    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 60 * 1024 * 1024
        return cache
    }()

    static func ready(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    static func keep(_ image: UIImage, for key: String) {
        cache.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.scale * image.size.height * image.scale) * 4)
    }
}
