import SwiftUI
import SwiftData

/// Splits one stretch of travel in two at a moment the person picks, each part with its own
/// way of travelling: a drive and then a bicycle ride that were read as one.
struct SplitMoveSheet: View {
    let move: Move
    var onSplit: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var time: Date
    @State private var before: MovementMode
    @State private var after: MovementMode

    init(move: Move, onSplit: @escaping () -> Void) {
        self.move = move
        self.onSplit = onSplit
        _time = State(initialValue: move.start.addingTimeInterval(move.end.timeIntervalSince(move.start) / 2))
        let mode = move.mode == .unknown ? MovementMode.walking : move.mode
        _before = State(initialValue: mode)
        _after = State(initialValue: mode)
    }

    private var range: ClosedRange<Date> {
        let lower = move.start.addingTimeInterval(60)
        return lower...max(lower, move.end.addingTimeInterval(-60))
    }

    var body: some View {
        NavigationStack {
            CardForm {
                CardSection {
                    DatePicker("在这个时间拆开", selection: $time, in: range, displayedComponents: .hourAndMinute)
                }
                CardSection {
                    picker("前一段", selection: $before)
                    picker("后一段", selection: $after)
                }
            }
            .navigationTitle("拆成两段")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("拆分", systemImage: "checkmark") {
                        MoveSplit.split(move.chunks, at: time, before: before, after: after, in: context)
                        try? context.save()
                        dismiss()
                        onSplit()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func picker(_ title: LocalizedStringKey, selection: Binding<MovementMode>) -> some View {
        CardPickerRow(title, selection: selection) {
            ForEach(MovementMode.allCases.filter { $0 != .unknown }, id: \.self) { mode in
                Label(mode.title, systemImage: mode.symbol).tag(mode)
            }
        }
    }
}

enum MoveSplit {
    /// Gives every part before `time` one way of travelling and every part after it another,
    /// cutting the part that runs across it in two. Both halves keep the point at the cut, so
    /// the line on the map stays unbroken. Ways set here are the person's and stay as set.
    static func split(_ chunks: [TrackChunk], at time: Date, before: MovementMode, after: MovementMode, in context: ModelContext) {
        for chunk in chunks {
            if chunk.endDate <= time {
                set(chunk, before)
            } else if chunk.startDate >= time {
                set(chunk, after)
            } else {
                let points = chunk.points
                let cut = points.firstIndex { $0.timestamp > time } ?? points.count
                guard cut >= 2, points.count - cut >= 1 else {
                    set(chunk, time.timeIntervalSince(chunk.startDate) > chunk.endDate.timeIntervalSince(time) ? before : after)
                    continue
                }
                let first = TrackChunk(points: Array(points[..<cut]), mode: before, tripID: chunk.tripID)
                let second = TrackChunk(points: Array(points[(cut - 1)...]), mode: after, tripID: chunk.tripID)
                context.insert(first)
                context.insert(second)
                ManualModes.mark(first)
                ManualModes.mark(second)
                context.delete(chunk)
            }
        }
    }

    private static func set(_ chunk: TrackChunk, _ mode: MovementMode) {
        chunk.modeRaw = mode.rawValue
        ManualModes.mark(chunk)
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
