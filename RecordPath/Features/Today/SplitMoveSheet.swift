import SwiftUI
import SwiftData
import MapKit

/// Cuts one stretch of travel into parts, each with its own way of travelling: a drive and
/// then a boat that were read as one. The way is drawn on a map; tapping it, or sliding along
/// the bar under it, puts the marker where to cut, so the moment needn't be remembered.
struct SplitMoveSheet: View {
    let move: Move
    var onSplit: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    private let points: [TrackPoint]
    /// Where the marker is: an index into `points`.
    @State private var cursor: Int
    /// Where the way is cut, as indices into `points`, in order.
    @State private var cuts: [Int] = []
    /// How each part was travelled: one more than there are cuts.
    @State private var modes: [MovementMode]
    @State private var camera: MapCameraPosition = .automatic

    init(move: Move, onSplit: @escaping () -> Void) {
        self.move = move
        self.onSplit = onSplit
        let points = move.chunks.flatMap(\.points)
        self.points = points
        // Halfway through in time, where a first cut is likeliest.
        let middle = move.start.addingTimeInterval(move.end.timeIntervalSince(move.start) / 2)
        _cursor = State(initialValue: points.firstIndex { $0.timestamp >= middle } ?? max(0, points.count / 2))
        _modes = State(initialValue: [move.mode == .unknown ? .walking : move.mode])
    }

    /// Each part as a range of points; neighbours share the point at the cut.
    private var parts: [ClosedRange<Int>] {
        let bounds = [0] + cuts + [max(0, points.count - 1)]
        return zip(bounds, bounds.dropFirst()).map { $0...$1 }
    }

    /// Every part keeps two minutes and some ground of its own, so no part is a moment long:
    /// two cuts within a minute would read as the same time.
    private var canCutHere: Bool {
        guard points.indices.contains(cursor) else { return false }
        let time = points[cursor].timestamp
        let taken = [0, points.count - 1] + cuts
        return taken.allSatisfy { abs(points[$0].timestamp.timeIntervalSince(time)) >= 120 && distance(min($0, cursor), max($0, cursor)) >= 50 }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                map
                    .frame(maxHeight: .infinity)
                controls
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("拆分路线")
            .solidSheetBarWhenScrolled()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "checkmark") {
                        MoveSplit.split(move.chunks, at: cuts.map { points[$0].timestamp }, modes: modes, in: context)
                        try? context.save()
                        dismiss()
                        onSplit()
                    }
                    .disabled(cuts.isEmpty && modes == [move.mode])
                }
            }
        }
        .presentationDetents([.large])
    }

    // MARK: Map

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    MapPolyline(coordinates: points[part].map(\.coordinate))
                        .stroke(modes[index].color, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                ForEach(cuts, id: \.self) { cut in
                    Annotation("", coordinate: points[cut].coordinate, anchor: .center) {
                        Circle().fill(.white).frame(width: 12, height: 12)
                            .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: 1))
                    }
                }
                if points.indices.contains(cursor) {
                    Annotation("", coordinate: points[cursor].coordinate, anchor: .center) {
                        Circle().fill(TrackMap.light).frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                            .shadow(color: .black.opacity(0.4), radius: 4)
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            .onTapGesture { location in
                guard let coordinate = proxy.convert(location, from: .local) else { return }
                cursor = nearest(to: coordinate)
            }
        }
    }

    /// The point of the way nearest a spot on the map.
    private func nearest(to coordinate: CLLocationCoordinate2D) -> Int {
        let scale = cos(coordinate.latitude * .pi / 180)
        return points.indices.min { a, b in
            func d(_ i: Int) -> Double {
                let dx = (points[i].longitude - coordinate.longitude) * scale, dy = points[i].latitude - coordinate.latitude
                return dx * dx + dy * dy
            }
            return d(a) < d(b)
        } ?? cursor
    }

    // MARK: Controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: points.indices.contains(cursor) ? Format.time(points[cursor].timestamp) : "")
                        .font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                    Text(verbatim: String(localized: "离起点 \(Format.distance(distance(0, cursor)))", bundle: .appLanguage))
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                cutButton
            }
            Scrubber(points: points, parts: parts, colors: modes.map(\.color), cuts: cuts, cursor: $cursor)
                .frame(height: 36)
            VStack(spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    if index > 0 { Divider().padding(.leading, 52) }
                    partRow(index, part)
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: CardSection<EmptyView, EmptyView, EmptyView>.corner, style: .continuous))
        }
        .padding(.horizontal)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    /// Cuts the way at the marker, or, on a cut already made, joins the parts again.
    @ViewBuilder private var cutButton: some View {
        if let at = cuts.firstIndex(of: cursor) {
            Button("在这里合并", systemImage: "arrow.triangle.merge") {
                withAnimation(Theme.quick) {
                    cuts.remove(at: at)
                    modes.remove(at: at + 1)
                }
            }
            .buttonStyle(.bordered).buttonBorderShape(.capsule)
        } else {
            Button("在这里拆开", systemImage: "scissors") {
                withAnimation(Theme.quick) {
                    let at = cuts.firstIndex { $0 > cursor } ?? cuts.count
                    cuts.insert(cursor, at: at)
                    modes.insert(modes[at], at: at + 1)
                }
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            .foregroundStyle(Theme.onBrand)
            .disabled(!canCutHere)
        }
    }

    private func partRow(_ index: Int, _ part: ClosedRange<Int>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: modes[index].symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(modes[index].color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "\(Format.time(points[part.lowerBound].timestamp)) – \(Format.time(points[part.upperBound].timestamp))")
                    .font(.subheadline.weight(.medium)).monospacedDigit()
                Text(verbatim: Format.distance(distance(part.lowerBound, part.upperBound)))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 8)
            Picker(selection: $modes[index]) {
                ForEach(MovementMode.choosable, id: \.self) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            } label: { EmptyView() }
                .pickerStyle(.menu).labelsHidden().tint(.secondary)
                .padding(.trailing, -10)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(.rect)
        // Tapping a part puts the marker at its start, to cut it again or join it to the one before.
        .onTapGesture { cursor = part.lowerBound }
    }

    private func distance(_ from: Int, _ to: Int) -> Double {
        guard from < to, points.indices.contains(to) else { return 0 }
        return TrackPoint.distance(of: Array(points[from...to]))
    }
}

/// The way laid out in time along a bar, each part in its colour, the cuts as gaps and the
/// marker a knob to slide.
private struct Scrubber: View {
    let points: [TrackPoint]
    let parts: [ClosedRange<Int>]
    let colors: [Color]
    let cuts: [Int]
    @Binding var cursor: Int

    private var start: Date { points.first?.timestamp ?? .now }
    private var span: TimeInterval { max(1, (points.last?.timestamp ?? .now).timeIntervalSince(start)) }
    private func x(_ index: Int, _ width: CGFloat) -> CGFloat {
        guard points.indices.contains(index) else { return 0 }
        return width * points[index].timestamp.timeIntervalSince(start) / span
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    let from = x(part.lowerBound, width), to = x(part.upperBound, width)
                    Capsule()
                        .fill(colors[index].opacity(0.85))
                        .frame(width: max(4, to - from - (index < parts.count - 1 ? 3 : 0)), height: 8)
                        .offset(x: from)
                }
                ForEach(cuts, id: \.self) { cut in
                    Capsule().fill(.white).frame(width: 3, height: 18).offset(x: x(cut, width) - 1.5)
                }
                Circle()
                    .fill(.white)
                    .frame(width: 26, height: 26)
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                    .offset(x: x(cursor, width) - 13)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let moment = start.addingTimeInterval(span * min(max(value.location.x / width, 0), 1))
                let next = points.firstIndex { $0.timestamp >= moment } ?? points.count - 1
                // Close to a cut, the marker settles on it, so it can be joined again.
                let near = cuts.first { abs(x($0, width) - value.location.x) < 8 }
                cursor = near ?? next
            })
        }
        .sensoryFeedback(.selection, trigger: cuts.contains(cursor))
        .accessibilityElement()
        .accessibilityLabel(Text("拆分位置"))
        .accessibilityValue(Text(verbatim: points.indices.contains(cursor) ? Format.time(points[cursor].timestamp) : ""))
        .accessibilityAdjustableAction { direction in
            let step = max(1, points.count / 50)
            switch direction {
            case .increment: cursor = min(points.count - 1, cursor + step)
            case .decrement: cursor = max(0, cursor - step)
            @unknown default: break
            }
        }
    }
}

enum MoveSplit {
    /// Cuts a journey at `cuts` into one more part than there are cuts, the n-th part
    /// travelled the n-th way in `modes`. A stretch running across a cut is cut in two there;
    /// both halves keep the point at the cut, so the line on the map stays unbroken. Ways set
    /// here are the person's and stay as set.
    static func split(_ chunks: [TrackChunk], at cuts: [Date], modes: [MovementMode], in context: ModelContext) {
        let cuts = cuts.sorted()
        guard modes.count == cuts.count + 1 else { return }
        func mode(at moment: Date) -> MovementMode { modes[cuts.filter { $0 <= moment }.count] }
        for chunk in chunks {
            cut(chunk, at: cuts.filter { $0 > chunk.startDate && $0 < chunk.endDate }, byHand: true, in: context) { span in
                mode(at: span.lowerBound.addingTimeInterval(span.upperBound.timeIntervalSince(span.lowerBound) / 2))
            }
        }
    }

    /// Two parts: every stretch before `time` one way, every one after it another.
    static func split(_ chunks: [TrackChunk], at time: Date, before: MovementMode, after: MovementMode, in context: ModelContext) {
        split(chunks, at: [time], modes: [before, after], in: context)
    }

    /// Cuts one stretch at `times`, each piece travelled the way `mode` gives for its span of
    /// time; with no cut that falls between two of its points it keeps one way, the one for
    /// its whole span. Pieces too short to have a line of their own are left joined.
    static func cut(_ chunk: TrackChunk, at times: [Date], byHand: Bool, in context: ModelContext,
                    mode: (ClosedRange<Date>) -> MovementMode) {
        let points = chunk.points
        var bounds = [0]
        for time in times.sorted() {
            guard let next = points.firstIndex(where: { $0.timestamp > time }) else { break }
            let at = next - 1
            if at > bounds[bounds.count - 1], at < points.count - 1 { bounds.append(at) }
        }
        guard bounds.count > 1 else {
            chunk.modeRaw = mode(chunk.startDate...max(chunk.startDate, chunk.endDate)).rawValue
            if byHand { ManualModes.mark(chunk) }
            return
        }
        bounds.append(points.count - 1)
        for (from, to) in zip(bounds, bounds.dropFirst()) {
            let slice = Array(points[from...to])
            let piece = TrackChunk(points: slice, mode: mode(slice[0].timestamp...slice[slice.count - 1].timestamp), tripID: chunk.tripID)
            context.insert(piece)
            if byHand { ManualModes.mark(piece) }
        }
        context.delete(chunk)
    }
}

/// Ways of travelling the person set by hand, which reading a journey again never changes.
/// Kept on this device by each part's start time, for two weeks: a journey is only read again
/// while it is under way.
enum ManualModes {
    private static let key = "tracks.manualModes"
    private static let keep: TimeInterval = 14 * 86_400

    static func mark(_ chunk: TrackChunk) {
        var marked = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        marked = marked.filter { now - $0.value < keep }
        marked[id(chunk)] = now
        UserDefaults.standard.set(marked, forKey: key)
    }

    static func isMarked(_ chunk: TrackChunk) -> Bool {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Double])?[id(chunk)] != nil
    }

    private static func id(_ chunk: TrackChunk) -> String {
        String(Int(chunk.startDate.timeIntervalSince1970 * 10))
    }
}
