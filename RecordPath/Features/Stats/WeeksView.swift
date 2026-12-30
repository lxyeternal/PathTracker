import SwiftUI
import MapKit

/// The weeks gone by. The latest opens the page on its map; below it every other is a line of its
/// own, with its roads small, its days, and the cities or places that set it apart.
struct WeeksView: View {
    private var atlas = RouteAtlas.shared
    private var summaries = PlaceSummaries.shared
    @State private var stories = Self.told
    /// The weeks as last told, there at once when the page is opened again.
    private static var told: [WeekStory]?

    static func forget() { told = nil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let stories, let latest = stories.first {
                    NavigationLink(value: WeekRoute(start: latest.start)) { LatestWeek(story: latest) }
                        .buttonStyle(.plain)
                        .padding(.bottom, 18)
                    let earlier = Array(stories.dropFirst())
                    ForEach(Array(earlier.enumerated()), id: \.element.id) { index, story in
                        // The days alone don't say which year; weeks of earlier ones go under theirs.
                        let year = WeekRecap.year(of: story.recap.week)
                        if year != Calendar.current.component(.year, from: Date()), index == 0 || WeekRecap.year(of: earlier[index - 1].recap.week) != year {
                            Text(verbatim: String(year))
                                .font(.title2.bold())
                                .padding(.top, 28).padding(.bottom, 6)
                                .padding(.horizontal, 20)
                                .accessibilityAddTraits(.isHeader)
                        }
                        NavigationLink(value: WeekRoute(start: story.start)) { WeekRow(story: story) }
                            .buttonStyle(PressableStyle())
                            .padding(.horizontal, 20)
                    }
                }
            }
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(.container, edges: stories?.isEmpty == false ? .top : [])
        .overlay {
            if stories == nil {
                ProgressView()
            } else if stories?.isEmpty == true {
                ContentUnavailableView("还没有过完的一周", systemImage: "calendar",
                                       description: Text("每周一，上一周会出现在这里。"))
            }
        }
        .navigationTitle("每周回顾")
        .navigationBarTitleDisplayMode(.inline)
        .solidBarWhenScrolled()
        .task(id: "\(summaries.revision)-\(atlas.lines.count)") {
            await atlas.load()
            let lines = atlas.lines
            let told = await summaries.compute { stays in
                let names = CityNames.canonical(for: stays)
                return WeekStory.tell(WeekRecap.weeks(stays: stays, lines: lines).map { WeekRecap.make(week: $0, stays: stays, lines: lines, cityNames: names) }, lines: lines)
            }
            guard let told, !Task.isCancelled else { return }
            stories = told
            Self.told = told
        }
    }
}

/// The latest week, its map across the top of the page and melting into it.
private struct LatestWeek: View {
    let story: WeekStory

    private static let height: CGFloat = 520

    private var days: String { WeekRecap.title(story.recap.week) }
    private var isLastWeek: Bool { story.start == WeekRecap.lastWeek().start }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Spacer()
            if story.cities != nil || isLastWeek {
                Text(verbatim: [isLastWeek ? String(localized: "上周", bundle: .appLanguage) : nil, story.cities == nil ? nil : days].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
            }
            Text(verbatim: story.cities ?? days)
                .font(.system(size: 34, weight: .bold))
                .lineLimit(2).minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                Distance(meters: story.distance, size: 26)
                if !story.recap.places.isEmpty {
                    count("\(story.recap.places.count) 个地方", story.recap.places.count)
                }
                if story.recap.newPlaces > 0 { count("\(story.recap.newPlaces) 个新地方", story.recap.newPlaces) }
            }
            .padding(.top, 6)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        .background {
            WeekMap(story: story, insets: EdgeInsets(top: 130, leading: 44, bottom: 190, trailing: 44), lineWidth: 2.2)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.52), .init(color: .clear, location: 0.94)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .top) {
                    LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).frame(height: 140)
                }
        }
        .contentShape(.rect)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }

    /// "7 个地方", the number as large as the distance beside it.
    private func count(_ text: String.LocalizationValue, _ value: Int) -> some View {
        BigFigure(text: String(localized: text, bundle: .appLanguage), size: 26)
    }
}

/// A week in the list: its roads small, its days, and the cities it went to, or else the places that weren't every week's.
private struct WeekRow: View {
    let story: WeekStory

    private var told: String { story.cities ?? story.places.joined(separator: " · ") }

    var body: some View {
        HStack(spacing: 14) {
            WeekMap(story: story, insets: EdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 9), lineWidth: 1.4, detail: 3)
                .frame(width: 64, height: 64)
                .overlay {
                    if story.roads.isEmpty, story.spots.isEmpty { Image(systemName: "house.fill").font(.title3).foregroundStyle(.white.opacity(0.25)) }
                }
                .clipShape(.tile)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: WeekRecap.title(story.recap.week)).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    if story.distance > 0 {
                        Text(verbatim: Format.distance(story.distance)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    }
                }
                if !told.isEmpty {
                    Text(verbatim: told).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// "180 公里" with the number large and the unit beside it.
private struct Distance: View {
    let meters: Double
    let size: CGFloat

    var body: some View { BigFigure(text: Format.distance(meters), size: size) }
}

private struct BigFigure: View {
    let text: String
    let size: CGFloat

    var body: some View {
        let cut = text.firstIndex { !($0.isNumber || $0 == "." || $0 == ",") } ?? text.endIndex
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: String(text[..<cut])).font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
            Text(verbatim: String(text[cut...]).trimmingCharacters(in: .whitespaces)).font(.system(size: size * 0.54, weight: .semibold)).opacity(0.7)
        }
        .lineLimit(1)
    }
}

// MARK: - The map of a week

/// A week's roads alight on a dark map, drawn once and kept.
private struct WeekMap: View {
    let story: WeekStory
    /// The part of the picture the roads keep to.
    let insets: EdgeInsets
    let lineWidth: CGFloat
    /// How many times larger the map is drawn than shown: in a small picture its names would be cut off, and louder than the roads.
    var detail: CGFloat = 1
    @State private var picture: UIImage?

    private func key(_ size: CGSize) -> String { WeekPicture.key(story, size: CGSize(width: size.width * detail, height: size.height * detail)) }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color(red: 0.05, green: 0.07, blue: 0.13)
                if let picture = picture ?? PictureStore.readyImage(key(proxy.size)) { Image(uiImage: picture).resizable().transition(.opacity) }
            }
            .task(id: key(proxy.size)) {
                let atHand = PictureStore.readyImage(key(proxy.size)) != nil
                let made = await WeekPicture.make(story, size: proxy.size, insets: insets, lineWidth: lineWidth, detail: detail)
                guard !Task.isCancelled else { return }
                withAnimation(atHand ? nil : Theme.quick) { picture = made }
            }
        }
        .accessibilityHidden(true)
    }
}

enum WeekPicture {
    static func key(_ story: WeekStory, size: CGSize) -> String {
        "week-\(story.start.timeIntervalSince1970)-\(story.looks)-\(Int(size.width))x\(Int(size.height))"
    }

    @MainActor
    static func make(_ story: WeekStory, size shown: CGSize, insets: EdgeInsets, lineWidth: CGFloat, detail: CGFloat = 1) async -> UIImage? {
        let size = CGSize(width: shown.width * detail, height: shown.height * detail)
        guard size.width > 0, size.height > 0, !story.roads.isEmpty || !story.spots.isEmpty else { return nil }
        return await PictureStore.image(key(story, size: size)) { await draw(story, size: size, insets: insets, lineWidth: lineWidth, detail: detail) }
    }

    @MainActor
    private static func draw(_ story: WeekStory, size: CGSize, insets: EdgeInsets, lineWidth: CGFloat, detail: CGFloat) async -> UIImage? {
        let room = CGRect(x: insets.leading * detail, y: insets.top * detail,
                          width: size.width - (insets.leading + insets.trailing) * detail, height: size.height - (insets.top + insets.bottom) * detail)
        let options = MKMapSnapshotter.Options()
        options.mapRect = frame(story.roads, spots: story.spots, size: size, room: room)
        options.size = size
        options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration
        guard let snapshot = try? await MKMapSnapshotter(options: options).start(), !Task.isCancelled else { return nil }
        struct Scene: @unchecked Sendable { let snapshot: MKMapSnapshotter.Snapshot; let roads: [AtlasLine]; let spots: [CLLocationCoordinate2D] }
        let scene = Scene(snapshot: snapshot, roads: story.roads, spots: story.spots)
        return await Task.detached(priority: .userInitiated) { paint(scene.roads, scene.spots, on: scene.snapshot, size: size, lineWidth: lineWidth * detail, detail: detail) }.value
    }

    /// The part of the map that puts the roads in `room` of a picture of `size`.
    static func frame(_ roads: [AtlasLine], spots: [CLLocationCoordinate2D] = [], size: CGSize, room: CGRect) -> MKMapRect {
        // The lines are in the map's own coordinates already.
        var extent = roads.reduce(MKMapRect.null) { all, line in
            let a = MKMapPoint(CLLocationCoordinate2D(latitude: Double(line.box.maxLat), longitude: Double(line.box.minLon)))
            let b = MKMapPoint(CLLocationCoordinate2D(latitude: Double(line.box.minLat), longitude: Double(line.box.maxLon)))
            return all.union(MKMapRect(x: a.x, y: a.y, width: max(b.x - a.x, 1), height: max(b.y - a.y, 1)))
        }
        for spot in spots.map(MKMapPoint.init) { extent = extent.union(MKMapRect(x: spot.x, y: spot.y, width: 1, height: 1)) }
        let middle = MKMapPoint(x: extent.midX, y: extent.midY)
        // No closer than a kilometre across: a walk round the block still has streets about it. A city with its surroundings.
        let least = (roads.isEmpty ? 60_000 : 1_000) * MKMapPointsPerMeterAtLatitude(middle.coordinate.latitude)
        let scale = max(extent.width / room.width, extent.height / room.height, least / size.width)
        return MKMapRect(x: middle.x - room.midX * scale, y: middle.y - room.midY * scale, width: size.width * scale, height: size.height * scale)
    }

    private static func paint(_ roads: [AtlasLine], _ spots: [CLLocationCoordinate2D], on snapshot: MKMapSnapshotter.Snapshot, size: CGSize, lineWidth: CGFloat, detail: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3 / detail
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            snapshot.image.draw(in: CGRect(origin: .zero, size: size))
            // The map is the ground the roads lie on, not something to read.
            UIColor(red: 0.02, green: 0.03, blue: 0.09, alpha: detail > 1 ? 0.55 : 0.42).setFill()
            renderer.fill(CGRect(origin: .zero, size: size), blendMode: .normal)
            let path = UIBezierPath()
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            for road in roads {
                let points = road.coordinates(road.box.span > 0.3 ? .city : .street).map(snapshot.point(for:))
                guard points.count > 1 else { continue }
                path.move(to: points[0])
                points.dropFirst().forEach(path.addLine)
            }
            let gold = UIColor(red: 1, green: 0.76, blue: 0.36, alpha: 1)
            for (width, colour) in [(lineWidth * 5, gold.withAlphaComponent(0.1)), (lineWidth * 2.6, gold.withAlphaComponent(0.2)), (lineWidth, gold)] {
                path.lineWidth = width
                colour.setStroke()
                path.stroke()
            }
            for spot in spots.map(snapshot.point(for:)) {
                // Drawn larger than shown, they'd come out as specks.
                let k = detail > 1 ? detail * 0.7 : 1
                for (radius, colour) in [(13.0 * k, gold.withAlphaComponent(0.16)), (8 * k, gold.withAlphaComponent(0.3)), (4.5 * k, gold)] {
                    colour.setFill()
                    UIBezierPath(ovalIn: CGRect(x: spot.x - radius, y: spot.y - radius, width: radius * 2, height: radius * 2)).fill()
                }
            }
        }
    }
}
