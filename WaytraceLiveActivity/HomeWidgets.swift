import AppIntents
import SwiftUI
import WidgetKit

// Home Screen widgets: the counts, a map of where you've been, and today. The app draws the
// maps and leaves them, with the figures, in the App Group; nothing here reads the store.

private enum Night {
    static let sky = LinearGradient(colors: [Color(red: 0.055, green: 0.075, blue: 0.15), Color(red: 0.012, green: 0.016, blue: 0.035)],
                                    startPoint: .top, endPoint: .bottom)
    static let floor = Color(red: 0.012, green: 0.016, blue: 0.035)
    static let glow = Color(red: 1, green: 0.78, blue: 0.42)
    static let secondary = Color.white.opacity(0.58)
    static let tertiary = Color.white.opacity(0.34)
    static let hairline = Color.white.opacity(0.12)
}

private func word(_ key: String.LocalizationValue) -> String { String(localized: key, bundle: .appLanguage) }

/// Where a tap on a widget leads: today's page, or Footprints.
enum WidgetLink {
    static let today = URL(string: "waytrace://today")!
    static let footprints = URL(string: "waytrace://footprints")!
}

struct FootprintEntry: TimelineEntry {
    var date = Date()
    var snapshot: WidgetSnapshot?
    var region = MapRegion.world

    static var sample: FootprintEntry {
        var snapshot = WidgetSnapshot()
        snapshot.countries = 6; snapshot.cities = 28; snapshot.sights = 41; snapshot.days = 312
        snapshot.chinaProvinces = 9; snapshot.chinaCities = 21
        snapshot.distance = 38_400_000
        snapshot.todayDistance = 6_400; snapshot.todaySteps = 5_600; snapshot.todayPlaces = 3
        snapshot.todayPictureDay = Calendar.current.startOfDay(for: Date())
        return FootprintEntry(snapshot: snapshot)
    }

    @MainActor
    static func current(region: MapRegion = .world) -> FootprintEntry {
        let snapshot = WidgetSnapshot.load()
        if let snapshot { LanguageSettings.shared.set(AppLanguage(rawValue: snapshot.language) ?? .system) }
        return FootprintEntry(snapshot: snapshot, region: region)
    }

    func picture(_ picture: WidgetSnapshot.Picture) -> Art? {
        WidgetSnapshot.url(for: picture).flatMap { UIImage(contentsOfFile: $0.path) }.map(Art.init)
    }

    /// Today's figures, or none once the day they were written on is over.
    var today: WidgetSnapshot? {
        guard var snapshot else { return nil }
        if !Calendar.current.isDate(snapshot.generatedAt, inSameDayAs: date) {
            snapshot.todayDistance = 0; snapshot.todaySteps = 0; snapshot.todayPlaces = 0; snapshot.todayPictureDay = nil
        }
        return snapshot
    }
}

/// One of the app's pictures, in full colour on a tinted or clear Home Screen too: flattened
/// to one tint, a map is a blot.
struct Art: View {
    let image: UIImage

    var body: some View {
        Image(uiImage: image).resizable().widgetAccentedRenderingMode(.fullColor)
    }
}

/// Now, and again at midnight when today starts over. The app reloads the widgets itself
/// whenever it has something new.
private func timeline(from entry: FootprintEntry) -> Timeline<FootprintEntry> {
    let calendar = Calendar.current
    var tomorrow = entry
    tomorrow.date = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: entry.date)) ?? entry.date.addingTimeInterval(86_400)
    return Timeline(entries: [entry, tomorrow], policy: .atEnd)
}

struct FootprintProvider: TimelineProvider {
    func placeholder(in context: Context) -> FootprintEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (FootprintEntry) -> Void) {
        if context.isPreview { return completion(.sample) }
        Task { @MainActor in completion(.current()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FootprintEntry>) -> Void) {
        Task { @MainActor in completion(timeline(from: .current())) }
    }
}

// MARK: Counts

struct FootprintCountsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "footprint.counts", provider: FootprintProvider()) { entry in
            CountsView(entry: entry).containerBackground(for: .widget) { Night.sky }
                .widgetURL(WidgetLink.footprints)
        }
        .configurationDisplayName("足迹")
        .description("去过的国家和城市，和一颗转向你足迹的地球。")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

/// A number set large and light, and what it counts beneath it.
private struct Figure: View {
    let value: Int
    let label: String
    var size: CGFloat = 34
    var alignment = HorizontalAlignment.leading

    var body: some View {
        VStack(alignment: alignment, spacing: size > 40 ? -2 : 1) {
            Text(value, format: .number)
                .font(.system(size: size, weight: .light, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.6).lineLimit(1)
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Night.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

private func percent(_ share: Double) -> String {
    share.formatted(.percent.precision(.fractionLength(share > 0 && share < 0.1 ? 1 : 0)).locale(appLocale))
}

private struct CountsView: View {
    let entry: FootprintEntry

    var body: some View {
        let snapshot = entry.snapshot ?? WidgetSnapshot()
        ZStack(alignment: .topLeading) {
            // The globe rises from the lower right corner, most of it out of sight.
            if let globe = entry.picture(.globe) {
                GeometryReader { box in
                    globe.frame(width: box.size.width * 1.16, height: box.size.width * 1.16)
                        .position(x: box.size.width * 0.85, y: box.size.height * 0.77)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Figure(value: snapshot.countries, label: word("国家和地区"), size: 46)
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(snapshot.cities, format: .number)
                        .font(.system(size: 22, weight: .regular, design: .rounded)).foregroundStyle(.white)
                    Text(word("城市")).font(.system(size: 11, weight: .medium)).foregroundStyle(Night.secondary)
                }
                .shadow(color: .black.opacity(0.6), radius: 4)
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 14)
        }
    }
}

// MARK: Map

enum MapRegion: String, AppEnum {
    case world, china, footprint

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "范围"
    static let caseDisplayRepresentations: [MapRegion: DisplayRepresentation] = [
        .world: "世界", .china: "中国", .footprint: "去过的地方",
    ]

    var picture: WidgetSnapshot.Picture {
        switch self {
        case .world: .world
        case .china: .china
        case .footprint: .footprint
        }
    }
}

struct MapWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "足迹地图"
    static let description = IntentDescription("选择地图显示的范围。")

    @Parameter(title: "范围", default: .world)
    var region: MapRegion
}

struct MapProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FootprintEntry { .sample }

    func snapshot(for configuration: MapWidgetIntent, in context: Context) async -> FootprintEntry {
        if context.isPreview { return .sample }
        return await FootprintEntry.current(region: configuration.region)
    }

    func timeline(for configuration: MapWidgetIntent, in context: Context) async -> Timeline<FootprintEntry> {
        await WaytraceLiveActivity.timeline(from: FootprintEntry.current(region: configuration.region))
    }
}

struct FootprintMapWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "footprint.map", intent: MapWidgetIntent.self, provider: MapProvider()) { entry in
            MapView(entry: entry).containerBackground(for: .widget) { Night.sky }
                .widgetURL(WidgetLink.footprints)
        }
        .configurationDisplayName("足迹地图")
        .description("去过的国家亮起来，每个到过的地方一盏灯。长按可以换成中国，或只看去过的地方。")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct MapView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FootprintEntry

    private var snapshot: WidgetSnapshot { entry.snapshot ?? WidgetSnapshot() }
    private var china: Bool { entry.region == .china }

    var body: some View {
        if family == .systemLarge {
            VStack(spacing: 0) {
                map.aspectRatio(1092 / 510, contentMode: .fit).padding(.top, 12)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    ForEach(Array(figures.enumerated()), id: \.offset) { index, figure in
                        if index > 0 { Rectangle().fill(Night.hairline).frame(width: 0.5, height: 30) }
                        Figure(value: figure.value, label: figure.label, size: 30, alignment: .center).frame(maxWidth: .infinity)
                    }
                }
                Spacer(minLength: 0)
                explored.padding(.horizontal, 18).padding(.bottom, 18)
            }
        } else {
            ZStack(alignment: .bottomLeading) {
                map
                // The figures stand on the dark at the foot of the sky, whatever land lies under them.
                LinearGradient(colors: [Night.floor.opacity(0), Night.floor.opacity(0.9)], startPoint: UnitPoint(x: 0.5, y: 0.38), endPoint: .bottom)
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(figures.prefix(2).enumerated()), id: \.offset) { _, figure in
                        Figure(value: figure.value, label: figure.label, size: 28).frame(minWidth: 52, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(percent(china ? snapshot.chinaShare : snapshot.worldShare))
                            .font(.system(size: 28, weight: .light, design: .rounded))
                            .foregroundStyle(Night.glow)
                            .minimumScaleFactor(0.6).lineLimit(1)
                        Text(china ? word("已探索中国") : word("已探索世界"))
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Night.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 13)
            }
        }
    }

    @ViewBuilder
    private var map: some View {
        if let picture = entry.picture(entry.region.picture) {
            picture.scaledToFill().frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        } else {
            Image(systemName: "globe.asia.australia.fill").font(.system(size: 54)).foregroundStyle(.white.opacity(0.14))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var figures: [(value: Int, label: String)] {
        if china {
            return [(snapshot.chinaProvinces, word("省份")), (snapshot.chinaCities, word("城市"))]
        }
        return [(snapshot.countries, word("国家和地区")), (snapshot.cities, word("城市")), (snapshot.sights, word("景点")),
                (snapshot.days, daysHeading)]
    }

    /// As under the globe in the app: the share explored, what it is a share of, and the distance behind it.
    private var explored: some View {
        let share = china ? snapshot.chinaShare : snapshot.worldShare
        let reached = china ? snapshot.chinaCities : snapshot.countries
        let total = china ? snapshot.chinaCityTotal : snapshot.countryTotal
        let distance = china ? snapshot.chinaDistance : snapshot.distance
        let laps = distance / (china ? 5_200_000 : 40_075_000)
        let lapsText = laps.formatted(.number.precision(.fractionLength(laps < 10 ? 1 : 0)).locale(appLocale))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(china ? word("已探索中国") : word("已探索世界")).font(.footnote).foregroundStyle(Night.secondary)
                Text(percent(share)).font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(Night.glow)
                Spacer(minLength: 8)
                Text(verbatim: "\(reached.formatted(.number.locale(appLocale))) / \(total.formatted(.number.locale(appLocale)))")
                    .font(.footnote).monospacedDigit().foregroundStyle(Night.tertiary)
            }
            GeometryReader { bar in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(Night.glow).frame(width: reached > 0 ? max(6, bar.size.width * share) : 0)
                }
            }
            .frame(height: 3)
            if distance >= 1_000 {
                Text(china
                     ? String(localized: "在中国走过 \(Format.distance(distance))，约横穿中国 \(lapsText) 次", bundle: .appLanguage)
                     : String(localized: "走过 \(Format.distance(distance))，约绕地球 \(lapsText) 圈", bundle: .appLanguage))
                    .font(.footnote).foregroundStyle(Night.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.top, 2)
            }
        }
    }
}

// MARK: Today

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today.route", provider: FootprintProvider()) { entry in
            TodayView(entry: entry).containerBackground(for: .widget) { Night.sky }
                .widgetURL(WidgetLink.today)
        }
        .configurationDisplayName("今天的足迹")
        .description("今天走了多远、此刻在哪，路线画成一条光。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

/// Today's figures as the widgets word them.
private struct TodayWords {
    let today: WidgetSnapshot

    var status: String {
        if today.isPaused { return word("记录已暂停") }
        return today.place ?? word("在路上")
    }

    /// "6.4" and "公里" apart, to set the number large and its unit small.
    var distance: (number: String, unit: String) {
        let text = Format.distance(today.todayDistance)
        let number = text.prefix { $0.isNumber || $0 == "." || $0 == "," }
        return (String(number), text.dropFirst(number.count).trimmingCharacters(in: .whitespaces))
    }

    /// "5,600 步 · 3 个地方", leaving out what there's none of.
    var tally: String? {
        var parts: [String] = []
        if today.todaySteps >= 1 { parts.append(String(localized: "\(Format.steps(today.todaySteps)) 步", bundle: .appLanguage)) }
        if today.todayPlaces > 0 { parts.append(String(localized: "\(today.todayPlaces) 个地方", bundle: .appLanguage)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

private struct TodayView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FootprintEntry

    private var today: WidgetSnapshot { entry.today ?? WidgetSnapshot() }
    private var words: TodayWords { TodayWords(today: today) }
    private var route: Art? { today.todayPictureDay == nil ? nil : entry.picture(.today) }

    var body: some View {
        let medium = family == .systemMedium
        ZStack(alignment: .topLeading) {
            if let route {
                // The route keeps to the part the words leave free.
                route.scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: medium ? .center : .topTrailing)
                    .padding(medium ? EdgeInsets(top: 14, leading: 168, bottom: 14, trailing: 14)
                                    : EdgeInsets(top: 4, leading: 46, bottom: 62, trailing: 2))
            } else if let globe = entry.picture(.globe) {
                // No route yet today: the globe waits in the corner.
                GeometryReader { box in
                    let side = box.size.height * (medium ? 1.5 : 1.05)
                    globe.frame(width: side, height: side)
                        .position(x: box.size.width * (medium ? 0.82 : 0.92), y: box.size.height * (medium ? 0.9 : 0.1))
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(word("今天")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Night.glow)
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(words.distance.number).font(.system(size: medium ? 44 : 36, weight: .light, design: .rounded)).foregroundStyle(.white)
                    Text(words.distance.unit).font(.system(size: 13, weight: .medium)).foregroundStyle(Night.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                if medium, let tally = words.tally {
                    Text(tally).font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(Night.tertiary).lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.bottom, 6)
                }
                HStack(spacing: 5) {
                    if today.isPaused {
                        Image(systemName: "pause.fill").font(.system(size: 8)).foregroundStyle(Night.secondary)
                    } else {
                        Circle().fill(Night.glow).frame(width: 5, height: 5).shadow(color: Night.glow, radius: 3)
                    }
                    Text(words.status).font(.system(size: 12, weight: .medium)).foregroundStyle(Night.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 14)
            .frame(maxWidth: medium ? 168 : .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: Lock Screen

struct TodayLockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today.lock", provider: FootprintProvider()) { entry in
            TodayLockView(entry: entry).containerBackground(.clear, for: .widget).widgetURL(WidgetLink.today)
        }
        .configurationDisplayName("今天的足迹")
        .description("今天走了多远，现在在哪里。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct TodayLockView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FootprintEntry

    private var today: WidgetSnapshot { entry.today ?? WidgetSnapshot() }
    private var words: TodayWords { TodayWords(today: today) }
    private var symbol: String { today.isPaused ? "pause.fill" : "shoeprints.fill" }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).widgetAccentable()
                    Text(words.distance.number)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .minimumScaleFactor(0.5).lineLimit(1)
                    Text(words.distance.unit).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(words.distance.number).font(.system(size: 24, weight: .semibold, design: .rounded)).widgetAccentable()
                    Text(words.distance.unit).font(.system(size: 12, weight: .medium))
                    if today.todaySteps >= 1 {
                        Text(verbatim: "· " + String(localized: "\(Format.steps(today.todaySteps)) 步", bundle: .appLanguage))
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                Label(words.status, systemImage: today.isPaused ? "pause.fill" : "mappin")
                    .font(.system(size: 13, weight: .medium)).lineLimit(1)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            Label("\(Format.distance(today.todayDistance)) · \(words.status)", systemImage: symbol)
        }
    }
}

struct FootprintLockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "footprint.lock", provider: FootprintProvider()) { entry in
            FootprintLockView(entry: entry).containerBackground(.clear, for: .widget).widgetURL(WidgetLink.footprints)
        }
        .configurationDisplayName("足迹")
        .description("去过多少国家和城市，探索了世界的多少。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

private struct FootprintLockView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FootprintEntry

    private var snapshot: WidgetSnapshot { entry.snapshot ?? WidgetSnapshot() }

    var body: some View {
        if family == .accessoryCircular {
            // The share of the world explored goes round the ring; the countries sit inside.
            Gauge(value: snapshot.worldShare) {
                Image(systemName: "globe.asia.australia.fill")
            } currentValueLabel: {
                VStack(spacing: 0) {
                    Image(systemName: "globe.asia.australia.fill").font(.system(size: 10, weight: .semibold))
                    Text(snapshot.countries, format: .number).font(.system(size: 17, weight: .semibold, design: .rounded))
                        .minimumScaleFactor(0.6).lineLimit(1)
                }
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    count(snapshot.countries, word("国家和地区"))
                    count(snapshot.cities, word("城市"))
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                Text(verbatim: "\(word("已探索世界")) \(percent(snapshot.worldShare))")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func count(_ value: Int, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value, format: .number).font(.system(size: 24, weight: .semibold, design: .rounded)).widgetAccentable()
            Text(label).font(.system(size: 12, weight: .medium))
        }
    }
}
