import Foundation

/// Something a page said last time, kept in the caches folder: read once, the first time anyone asks, and written a
/// moment after it changes. The page opens with it and looks everything up again behind it. Lost, it is worked out anew.
@MainActor
final class KeptFile<Value: Codable & Equatable & Sendable> {
    private let url: URL
    private let empty: Value
    private var loaded: Value?
    private var writing: Task<Void, Never>?

    init(_ name: String, empty: Value, in folder: URL = .cachesDirectory) {
        url = folder.appending(path: name)
        self.empty = empty
    }

    var value: Value {
        get {
            if let loaded { return loaded }
            let read = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) } ?? empty
            loaded = read
            return read
        }
        set {
            guard newValue != value else { return }
            loaded = newValue
            writeSoon()
        }
    }

    /// A list filling in changes it a card at a time; one write takes them all.
    private func writeSoon() {
        guard writing == nil else { return }
        writing = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            writing = nil
            write()
        }
    }

    private func write() {
        let value = value, url = url
        Task.detached(priority: .utility) { try? JSONEncoder().encode(value).write(to: url, options: .atomic) }
    }

    func remove() {
        writing?.cancel()
        writing = nil
        loaded = empty
        try? FileManager.default.removeItem(at: url)
    }
}
