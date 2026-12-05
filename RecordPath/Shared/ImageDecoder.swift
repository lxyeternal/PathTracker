import Foundation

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
}
