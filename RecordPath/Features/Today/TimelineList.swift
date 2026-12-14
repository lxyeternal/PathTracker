import SwiftUI
import Photos

/// The day as a story, in the map's own terms: one line of light down the page, each place a
/// bead on it, and between them a line of text for the way you went.
struct TimelineList: View {
    let entries: [TimelineEntry]
    var day: Date = Date()
    /// The entries come latest first, so what's above a move is where it ended.
    var newestFirst = false
    var onSelect: (Stay) -> Void
    var onSelectMove: (MoveSelection) -> Void = { _ in }
    /// Each entry's top and bottom in the named space, so the page can tell which is being read.
    var space: String?
    var onFrame: (String, ClosedRange<CGFloat>) -> Void = { _, _ in }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                switch entry {
                case .stay(let stay, let rest):
                    if index > 0, case .stay = entries[index - 1] { GapConnector() }
                    // Not a Button: the photos inside the card take their own taps.
                    StayRow(stay: stay, rest: rest, showsCity: stay.city != neighbourStay(before: index)?.city,
                            day: day, isFirst: index == 0, isLast: index == entries.count - 1)
                        .onTapGesture { onSelect(stay) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { onSelect(stay) }
                        .modifier(FrameReport(id: entry.id, space: space, report: onFrame))
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                case .move(let move):
                    Button {
                        let above = neighbourStay(before: index), below = neighbourStay(after: index)
                        onSelectMove(MoveSelection(move: move, from: newestFirst ? below : above, to: newestFirst ? above : below))
                    } label: {
                        MoveRow(move: move, isFirst: index == 0, isLast: index == entries.count - 1)
                    }
                    .buttonStyle(PressableStyle())
                    .modifier(FrameReport(id: entry.id, space: space, report: onFrame))
                }
            }
        }
        .animation(.smooth, value: entries.map(\.id))
    }

    private func neighbourStay(before index: Int) -> Stay? {
        entries[..<index].reversed().lazy.compactMap { if case .stay(let s, _) = $0 { s } else { nil } }.first
    }

    private func neighbourStay(after index: Int) -> Stay? {
        entries[(index + 1)...].lazy.compactMap { if case .stay(let s, _) = $0 { s } else { nil } }.first
    }
}

/// Tells the page where an entry sits as it is laid out, in the page's own space.
private struct FrameReport: ViewModifier {
    let id: String
    let space: String?
    let report: (String, ClosedRange<CGFloat>) -> Void

    func body(content: Content) -> some View {
        if let space {
            content.onGeometryChange(for: ClosedRange<CGFloat>.self) { proxy in
                let frame = proxy.frame(in: .named(space))
                return frame.minY...max(frame.minY, frame.maxY)
            } action: { report(id, $0) }
        } else {
            content
        }
    }
}

/// The day's spine: a fine line of the route's light down the left, each place a bead on it.
private enum Rail {
    /// Wide enough for a place's sign and the ring around the one you're at.
    static let width: CGFloat = 30
    /// Between the line and the text.
    static let beforeText: CGFloat = 12
    static let bead: CGFloat = 9
    static let sign: CGFloat = 26
    /// Where the middle of a bead sits: level with the middle of the place's name.
    static let beadCentre: CGFloat = 21
    static let light = TrackMap.light
    static let line = TrackMap.light.opacity(0.3)
}

/// The fine line through a row, fading out where the day starts and ends.
private struct RailLine: View {
    var color: Color = Rail.line
    var width: CGFloat = 2
    var dashed = false
    var fadesIn = false
    var fadesOut = false

    var body: some View {
        GeometryReader { proxy in
            Path { $0.move(to: CGPoint(x: proxy.size.width / 2, y: 0)); $0.addLine(to: CGPoint(x: proxy.size.width / 2, y: proxy.size.height)) }
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dashed ? [2, 5] : []))
                .mask {
                    LinearGradient(stops: [.init(color: fadesIn ? .clear : .black, location: 0), .init(color: .black, location: fadesIn ? 0.35 : 0),
                                           .init(color: .black, location: fadesOut ? 0.65 : 1), .init(color: fadesOut ? .clear : .black, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
        .frame(width: Rail.width)
    }
}

// MARK: - Places

private struct StayRow: View {
    let stay: Stay
    /// Later stays of the same visit; the visit ends when the last of them does.
    var rest: [Stay] = []
    /// Only where the day reaches another city: a day in Shanghai says "上海" once.
    var showsCity = true
    let day: Date
    let isFirst: Bool
    let isLast: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var libraryPhotos: [PHAsset] = []
    @State private var viewingAsset: AssetPagerStart?
    @State private var viewingPhoto: TripPhoto?
    /// Coming back after a long time, or a first, kept on the row after its ceremony.
    @State private var moment: StayMoment?
    @State private var replaying: Celebrations.Item?

    private var departure: Date? { (rest.last ?? stay).departure }
    private var isHere: Bool { departure == nil }
    private var duration: TimeInterval { (departure ?? Date()).timeIntervalSince(stay.arrival) }
    private var posted: [TripPhoto] { ([stay] + rest).flatMap { $0.photos ?? [] }.sorted { $0.takenAt < $1.takenAt } }
    private var notes: [String] { ([stay] + rest).compactMap { $0.note?.nilIfEmpty } }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .top) {
                // A day with one place has a bead and no line to hang from it.
                if isFirst && isLast { Color.clear.frame(width: Rail.width) } else { RailLine(fadesIn: isFirst, fadesOut: isLast && !isHere) }
                bead
            }
            card.padding(.leading, Rail.beforeText)
        }
        .contentShape(.rect)
        .foregroundStyle(.primary)
        .task(id: "\(stay.arrival.timeIntervalSince1970)-\(departure?.timeIntervalSince1970 ?? 0)") {
            libraryPhotos = DayPhotos.assets(in: DateInterval(start: stay.arrival, end: max(departure ?? Date(), stay.arrival)), near: stay.location)
        }
        .task(id: "\(stay.id)-\(stay.tagStateRaw)-\(PlaceSummaries.shared.revision)") {
            let summaries = PlaceSummaries.shared
            moment = StayMoment.of(stay, stays: summaries.stays, firsts: summaries.firsts)
        }
        .fullScreenCover(item: $replaying) { CeremonyView(items: [$0]) }
        .accessibilityElement(children: .combine)
    }

    /// The moment, in the warm light of its ceremony. A reunion plays its page again.
    @ViewBuilder private var momentLine: some View {
        if let moment {
            let replays = moment.ceremony(for: stay) != nil
            let label = HStack(spacing: 6) {
                Image(systemName: moment.symbol).font(.caption.weight(.bold))
                Text(verbatim: moment.text(arrival: stay.arrival)).lineLimit(2)
                if replays { Image(systemName: "chevron.right").font(.caption2.weight(.bold)).opacity(0.7) }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Self.warm)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Self.warm.opacity(0.16)))
            .overlay(Capsule().strokeBorder(Self.warm.opacity(0.35), lineWidth: 0.75))
            if let item = moment.ceremony(for: stay) {
                Button { replaying = item } label: { label.contentShape(.rect) }
                    .buttonStyle(.plain)
            } else {
                label
            }
        }
    }

    static let warm = Color(red: 1, green: 0.78, blue: 0.5)

    /// "08:36": a time on the clock, with its date when it was on another day.
    private func stamp(_ date: Date) -> String {
        (otherDay(date).map { "\($0) " } ?? "") + Self.clock(date, zone: stay.localTimeZone)
    }

    /// 24-hour in the margin: "14:37" reads at a glance and lines up, where "下午 2:37" crowds it.
    private static func clock(_ date: Date, zone: TimeZone?) -> String {
        date.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                 timeZone: zone ?? .current, calendar: .current))
    }

    private func otherDay(_ date: Date) -> String? {
        Calendar.current.isDate(date, inSameDayAs: day) ? nil
            : date.formatted(Date.FormatStyle(locale: appLocale, timeZone: stay.localTimeZone ?? .current).month(.defaultDigits).day())
    }

    /// The place on the line: a bead of the route's light, as on the map; the one you're at
    /// is larger and breathes.
    @ViewBuilder private var bead: some View {
        // A place of no particular kind is a bead of the route's light, as on the map.
        Group {
            if stay.isLandmark || stay.category != .other { iconBead } else { lightBead }
        }
        .overlay(alignment: .top) { if moment != nil && !isHere { halo } }
    }

    /// A reunion or a first: the bead wears a ring of the ceremony's warm light, so the day's
    /// moments stand out on the line before a word is read.
    private var halo: some View {
        let size = Rail.sign + 6
        return Circle()
            .strokeBorder(Self.warm, lineWidth: 1.75)
            .frame(width: size, height: size)
            .shadow(color: Self.warm.opacity(0.7), radius: 5)
            .padding(.top, Rail.beadCentre - size / 2)
            .allowsHitTesting(false)
    }

    /// The place on the line as what kind of place it is: its sign in its own colour, on a
    /// disc of the page's colour so the line seems to pass behind.
    private var iconBead: some View {
        let size = Rail.sign
        return Image(systemName: stay.isLandmark ? "star.fill" : stay.category.symbol)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(Circle().fill(tint.opacity(0.18)))
            .background(Circle().fill(Color(.systemBackground)).frame(width: size + 6, height: size + 6))
            .overlay { if isHere { Circle().stroke(Rail.light, lineWidth: 1.5) } }
            .background { if isHere { NowRing(color: Rail.light).frame(width: size + 6, height: size + 6) } }
            .frame(width: Rail.width, height: size)
            .padding(.top, Rail.beadCentre - size / 2)
            .accessibilityLabel((stay.isLandmark ? PlaceCategory.landmark.label : stay.category.label) ?? "")
    }

    private var lightBead: some View {
        let size = isHere ? Rail.bead + 4 : Rail.bead
        return Circle().fill(Rail.light)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1.5))
            // The line seems to stop at the bead and go on beneath it.
            .background(Circle().fill(Color(.systemBackground)).frame(width: size + 8, height: size + 8))
            .background { if isHere { NowRing(color: Rail.light).frame(width: size + 10, height: size + 10) } }
            .frame(width: Rail.width, height: size)
            .padding(.top, Rail.beadCentre - size / 2)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Two lines: the place and how long; then when and, when the day has moved to
            // another city, which. The words stay plain: the colour is in the sign on the line.
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    nameAndMarks
                    Spacer(minLength: 6)
                    if isHere {
                        HStack(spacing: 5) {
                            PulsingDot(color: Rail.light)
                            Text("现在").font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(Rail.light)
                    } else if stay.tagState != .pending && !stay.isRecalled {
                        Text(Format.duration(duration)).font(.footnote).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    }
                }
                inlineMeta.font(.footnote).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
            }
            momentLine
            ForEach(notes, id: \.self) { note in
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !posted.isEmpty || !libraryPhotos.isEmpty { photos }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var nameAndMarks: some View {
        Text(stay.displayName)
            .font(.headline)
            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
    }

    /// "19:35 – 07:58 · 上海": when, then whatever else is worth saying. What kind of place it
    /// is, the sign on the line says.
    private var inlineMeta: Text {
        // Where the record came from: a photo has its moment, a visit put in by hand has no
        // time of its own, and only a stay recorded live has a span.
        let times = if stay.isFromPhotos {
            String(localized: "拍摄于 \(stamp(stay.arrival))", bundle: .appLanguage)
        } else if stay.sourceRaw == ManualVisit.source {
            String(localized: "手动补记", bundle: .appLanguage)
        } else {
            departure.map { "\(stamp(stay.arrival)) – \(stamp($0))" } ?? stamp(stay.arrival)
        }
        var rest = [times]
        if stay.tagState == .pending {
            rest.append(String(localized: "正在识别地点…", bundle: .appLanguage))
        } else {
            if showsCity, let city = stay.city { rest.append(city) }
            if isHere { rest.append(String(localized: "已停留 \(Format.duration(duration))", bundle: .appLanguage)) }
            if stay.localTimeZone != nil { rest.append(String(localized: "当地时间", bundle: .appLanguage)) }
        }
        return Text(verbatim: rest.joined(separator: " · ")).foregroundStyle(.secondary)
    }

    private var tint: Color { stay.isLandmark ? PlaceCategory.landmark.tint : stay.category.tint }

    /// Posted photos, else the ones taken here, laid out by how many there are.
    private var photos: some View {
        Group {
            if posted.isEmpty {
                PhotoSpread(count: libraryPhotos.count) { index, size in
                    AssetFill(asset: libraryPhotos[index], size: size)
                } open: { viewingAsset = AssetPagerStart(id: libraryPhotos[$0].localIdentifier) }
            } else {
                PhotoSpread(count: posted.count) { index, size in
                    PhotoThumbnail(photo: posted[index], square: false, pixels: max(size.width, size.height) * 3)
                } open: { viewingPhoto = posted[$0] }
            }
        }
        .padding(.top, 2)
        .fullScreenCover(item: $viewingAsset) { AssetPager(assets: libraryPhotos, selection: $0.id) }
        .fullScreenCover(item: $viewingPhoto) { PhotoPager(photos: posted, selection: $0.id) }
    }
}

/// A place's photos as laid on a page: one shown large; two or three side by side in
/// different sizes, their tops staggered; more, a little pile with how many are underneath.
private struct PhotoSpread<Tile: View>: View {
    let count: Int
    @ViewBuilder let tile: (Int, CGSize) -> Tile
    let open: (Int) -> Void

    static var gap: CGFloat { 8 }
    static var corner: CGFloat { 12 }

    var body: some View {
        Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxWidth: count > 3 ? 280 : .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    switch count {
                    case 1: photo(0, CGRect(x: 0, y: 0, width: width, height: width * 3 / 4))
                    case 2, 3: ForEach(Self.row(count: count, width: width).indices, id: \.self) { index in
                        photo(index, Self.row(count: count, width: width)[index])
                    }
                    default: pile(width: width)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Width over height of the whole spread.
    private var ratio: CGFloat {
        switch count {
        case 1: return 4 / 3
        case 2, 3: return 1000 / (Self.row(count: count, width: 1000).map(\.maxY).max() ?? 750)
        default: return 280 / (280 * Self.pileFront * 3 / 4 + Self.pileLift * 2)
        }
    }

    /// Two: a square one and a smaller square, their bottoms level. Three: a tall one, a
    /// square and a narrow one, stepping down the row. Neither taller than one photo at 4:3.
    static func row(count: Int, width: CGFloat) -> [CGRect] {
        if count == 2 {
            let available = width - gap
            let a = CGSize(width: available * 0.56, height: available * 0.56)
            let b = CGSize(width: available * 0.44, height: available * 0.44)
            return [CGRect(origin: .zero, size: a),
                    CGRect(x: a.width + gap, y: a.height - b.height, width: b.width, height: b.height)]
        }
        let available = width - gap * 2
        let a = CGSize(width: available * 0.42, height: available * 0.42 * 5 / 4)
        let b = CGSize(width: available * 0.32, height: available * 0.32)
        let c = CGSize(width: available * 0.26, height: available * 0.26 * 4 / 3)
        return [CGRect(origin: .zero, size: a),
                CGRect(x: a.width + gap, y: a.height * 0.12, width: b.width, height: b.height),
                CGRect(x: a.width + b.width + gap * 2, y: a.height - c.height, width: c.width, height: c.height)]
    }

    private func photo(_ index: Int, _ frame: CGRect) -> some View {
        Button { open(index) } label: {
            tile(index, frame.size)
                .frame(width: frame.width, height: frame.height)
                .clipShape(.rect(cornerRadius: Self.corner, style: .continuous))
                .contentShape(.rect(cornerRadius: Self.corner, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .offset(x: frame.minX, y: frame.minY)
    }

    /// The front photo's share of the width; the ones under it peek out at an angle.
    static var pileFront: CGFloat { 0.78 }
    static var pileLift: CGFloat { 10 }

    private func pile(width: CGFloat) -> some View {
        let size = CGSize(width: width * Self.pileFront, height: width * Self.pileFront * 3 / 4)
        let under: [(angle: Double, x: CGFloat, y: CGFloat)] = [(5, width * 0.15, Self.pileLift * 0.4), (-4, width * 0.08, Self.pileLift * 1.6)]
        return Button { open(0) } label: {
            ZStack(alignment: .topLeading) {
                ForEach(Array(under.prefix(min(count, 3) - 1).enumerated().reversed()), id: \.offset) { order, placement in
                    tile(order + 1, size)
                        .frame(width: size.width, height: size.height)
                        .clipShape(.rect(cornerRadius: Self.corner, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Self.corner, style: .continuous).strokeBorder(Color(.systemBackground), lineWidth: 2.5))
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                        .rotationEffect(.degrees(placement.angle))
                        .offset(x: placement.x, y: placement.y)
                }
                tile(0, size)
                    .frame(width: size.width, height: size.height)
                    .clipShape(.rect(cornerRadius: Self.corner, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Self.corner, style: .continuous).strokeBorder(Color(.systemBackground), lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
                    .overlay(alignment: .bottomTrailing) {
                        Text(verbatim: "+\(count - 1)")
                            .font(.footnote.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(.black.opacity(0.45)))
                            .padding(8)
                    }
                    .offset(y: Self.pileLift)
            }
            .frame(width: width, alignment: .topLeading)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(Text("\(count) 张照片"))
    }
}

/// A library photo filling the frame it's given, loaded at that size.
private struct AssetFill: View {
    let asset: PHAsset
    let size: CGSize
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        Color.secondary.opacity(0.15)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .task(id: "\(asset.localIdentifier)|\(Int(size.width))x\(Int(size.height))") {
                guard size.width > 0, size.height > 0 else { return }
                for await next in AssetLoader.images(for: asset, size: CGSize(width: size.width * scale, height: size.height * scale)) {
                    image = next
                }
            }
            .accessibilityLabel("照片")
    }
}

// MARK: - The way between

/// The way between two places, kept light: the line takes the colour of how you went, and a
/// single line of text says how far and how long, with the route traced beside it.
private struct MoveRow: View {
    let move: Move
    let isFirst: Bool
    let isLast: Bool

    var body: some View {
        HStack(spacing: 0) {
            // The way travelled is where the line is brightest.
            RailLine(color: Rail.light.opacity(0.85), width: 2.5, dashed: move.mode == .subway, fadesIn: isFirst, fadesOut: isLast)
            HStack(spacing: 7) {
                Image(systemName: move.mode.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(move.mode.color)
                    .frame(width: 20)
                Text(move.mode.title)
                    .font(.footnote.weight(.medium))
                    .fixedSize()
                Text("\(Format.distance(move.distance)) · \(Format.duration(move.duration))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                // The route's shape says it can be opened; no chevron, like the cards.
                RouteSketch(lines: lines, tint: move.mode.color, bare: true)
                    .frame(width: 44, height: 30)
            }
            .padding(.leading, Rail.beforeText)
            .padding(.vertical, 8)
        }
        .frame(minHeight: 46)
        .contentShape(.rect)
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
    }

    private var lines: [RouteImage.Line] {
        move.chunks.map { RouteImage.Line(coordinates: $0.points.simplified(tolerance: 8).map(\.coordinate), color: $0.mode.color) }
    }
}

/// Between two places with no recorded travel: the line continues, dotted.
private struct GapConnector: View {
    var body: some View {
        HStack(spacing: 0) {
            RailLine(dashed: true)
            Spacer()
        }
        .frame(height: 14)
    }
}

/// A soft ring breathing around the place you're at now.
private struct NowRing: View {
    let color: Color
    @State private var breathe = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .stroke(color.opacity(breathe ? 0 : 0.55), lineWidth: 2)
            .scaleEffect(breathe ? 1.5 : 1)
            .onAppear {
                // With Reduce Motion the ring stays still around the place.
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { breathe = true }
            }
            .allowsHitTesting(false)
    }
}
