import SwiftUI

/// Which stamps have been seen landing. A stamp shown for the first time is pressed in front
/// of you; after that it simply sits on its page. Kept in iCloud too, so a new phone doesn't
/// press them all again.
@MainActor
enum SeenStamps {
    private static let key = "stamps.seen"
    private static let store = SyncedSet(key: key)

    static var all: [String] { store.stored.map(Array.init) ?? [] }
    static func contains(_ id: String) -> Bool { store.contains(id) }
    static func insert(_ id: String) { store.insert([id]) }
    static func insert(_ ids: [String]) { store.insert(ids) }
}

/// A set of ids kept in this device's defaults and in iCloud's key-value store, merged both
/// ways. Saves are gathered up, since a page of stamps lands at once.
@MainActor
final class SyncedSet {
    private let key: String
    private var values: Set<String>
    private var pendingSave: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private let cloud = NSUbiquitousKeyValueStore.default

    init(key: String) {
        self.key = key
        values = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
            .union(NSUbiquitousKeyValueStore.default.array(forKey: key) as? [String] ?? [])
        observer = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                          object: cloud, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.merge() }
        }
    }

    /// Nil until anything has been stored, on this device or another.
    var stored: Set<String>? {
        UserDefaults.standard.stringArray(forKey: key) == nil && cloud.array(forKey: key) == nil ? nil : values
    }

    func contains(_ id: String) -> Bool { values.contains(id) }

    func insert(_ ids: [String], now: Bool = false) {
        let before = values.count
        values.formUnion(ids)
        guard values.count != before || stored == nil else { return }
        pendingSave?.cancel()
        if now { save(); return }
        pendingSave = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    private func merge() {
        values.formUnion(cloud.array(forKey: key) as? [String] ?? [])
        let kept = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        if kept != values { UserDefaults.standard.set(Array(values), forKey: key) }
    }

    private func save() {
        let list = Array(values)
        UserDefaults.standard.set(list, forKey: key)
        // The key-value store holds a megabyte in all; plenty for ids, but stop well short.
        if list.count < 6000 { cloud.set(list, forKey: key) }
    }
}

/// Lands a stamp the first time it's on screen, each kind in its own way: a rubber stamp
/// comes down hard; a stone seal is pressed and rocked; a city's date stamp is a light tap;
/// a keepsake settles and a line of light runs across it.
private struct StampIn: ViewModifier {
    let id: String
    let kind: Stamp.Kind
    let delay: Double
    let tilt: Double
    @State private var phase: Phase
    @State private var rock: Double = 0
    @State private var glint: CGFloat = -1

    enum Phase { case resting, raised, pressed }

    init(id: String, kind: Stamp.Kind, delay: Double, tilt: Double, printed: Bool) {
        self.id = id
        self.kind = kind
        self.delay = delay
        self.tilt = tilt
        _phase = State(initialValue: printed || SeenStamps.contains(id) ? .resting : .raised)
    }

    private var raisedScale: CGFloat {
        switch kind {
        case .entry, .exit: 1.4
        case .province: 1.22
        case .city: 1.14
        case .special, .set: 1.3
        }
    }

    private var isKeepsake: Bool { kind == .special || kind == .set }

    func body(content: Content) -> some View {
        content
            .scaleEffect(phase == .raised ? raisedScale : (phase == .pressed ? 0.96 : 1))
            .opacity(phase == .raised ? 0 : 1)
            .rotationEffect(.degrees(tilt + rock + (phase == .raised ? (kind == .province ? 0 : -6) : 0)))
            .blur(radius: phase == .raised ? 3 : 0)
            .overlay {
                if isKeepsake && glint < 1 && glint > -1 {
                    LinearGradient(colors: [.clear, .white.opacity(0.8), .clear], startPoint: .leading, endPoint: .trailing)
                        .rotationEffect(.degrees(24))
                        .scaleEffect(x: 0.5, y: 1.6)
                        .offset(x: glint * 120)
                        .mask(content)
                        .blendMode(.plusLighter)
                        .allowsHitTesting(false)
                }
            }
            .task {
                guard phase == .raised else { return }
                guard (try? await Task.sleep(for: .seconds(delay))) != nil else { return }
                await land()
                SeenStamps.insert(id)
            }
    }

    private func land() async {
        switch kind {
        case .entry, .exit:
            withAnimation(.easeIn(duration: 0.16)) { phase = .pressed }
            try? await Task.sleep(for: .seconds(0.16))
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.9)
            withAnimation(.spring(response: 0.38, dampingFraction: 0.72)) { phase = .resting }
        case .province:
            withAnimation(.easeIn(duration: 0.3)) { phase = .pressed }
            try? await Task.sleep(for: .seconds(0.3))
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.6)
            for angle in [1.3, -1.3, 0.0] {
                withAnimation(.easeInOut(duration: 0.16)) { rock = angle }
                try? await Task.sleep(for: .seconds(0.16))
            }
            withAnimation(.smooth(duration: 0.5)) { phase = .resting }
        case .city:
            withAnimation(.easeIn(duration: 0.12)) { phase = .pressed }
            try? await Task.sleep(for: .seconds(0.12))
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.8)
            withAnimation(.smooth(duration: 0.3)) { phase = .resting }
        case .special, .set:
            withAnimation(.easeIn(duration: 0.24)) { phase = .pressed }
            try? await Task.sleep(for: .seconds(0.24))
            UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
            withAnimation(.smooth(duration: 0.6)) { phase = .resting }
            try? await Task.sleep(for: .seconds(0.3))
            glint = -0.99
            withAnimation(.easeInOut(duration: 1.0)) { glint = 0.99 }
        }
    }
}

extension View {
    /// Tilts the stamp as it lies on the page, landing it first if it hasn't been seen. `printed`
    /// is for a picture, where nothing moves: every stamp is already down.
    func stampIn(_ stamp: Stamp, delay: Double = 0, tilt: Double? = nil, printed: Bool = false) -> some View {
        modifier(StampIn(id: stamp.id, kind: stamp.kind, delay: delay, tilt: tilt ?? stamp.tilt, printed: printed))
    }
}

/// Holds the route for a city stamp, loading it the first time the stamp is drawn.
struct StampWithRoute: View {
    let stamp: Stamp
    var night = false
    @Environment(\.modelContext) private var context
    @State private var route: [CGPoint]

    init(stamp: Stamp, night: Bool = false) {
        self.stamp = stamp
        self.night = night
        _route = State(initialValue: StampRoute.cached(stamp) ?? [])
    }

    var body: some View {
        StampArt(stamp: stamp, route: route, night: night)
            .task(id: stamp.id) {
                guard stamp.kind == .city, StampRoute.cached(stamp) == nil else { return }
                route = StampRoute.load(stamp, context: context)
            }
    }
}
