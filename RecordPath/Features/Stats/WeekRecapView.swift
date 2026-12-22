import SwiftUI

struct WeeksRoute: Hashable {}

struct WeekRoute: Hashable {
    let start: Date
}

/// Every week there has been, the latest first: the weekly notification's weeks, kept to look
/// back on.
struct WeeksView: View {
    private var atlas = RouteAtlas.shared
    private var summaries = PlaceSummaries.shared
    @State private var recaps: [WeekRecap]?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if let recaps {
                    let thisYear = Calendar.current.component(.year, from: Date())
                    ForEach(Array(recaps.enumerated()), id: \.element.week.start) { index, recap in
                        let year = WeekRecap.year(of: recap.week)
                        // Weeks of earlier years under their year.
                        if year != thisYear, index == 0 || WeekRecap.year(of: recaps[index - 1].week) != year {
                            Text(verbatim: String(year))
                                .font(.title3.bold())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4).padding(.top, 14)
                        }
                        NavigationLink(value: WeekRoute(start: recap.week.start)) { WeekRow(recap: recap) }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .buttonStyle(PressableStyle())
        .overlay {
            if recaps == nil {
                ProgressView()
            } else if recaps?.isEmpty == true {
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
            let made = await summaries.compute { stays in
                WeekRecap.weeks(stays: stays, lines: lines).map { WeekRecap.make(week: $0, stays: stays, lines: lines) }
            }
            if let made, !Task.isCancelled { recaps = made }
        }
    }
}

private struct WeekRow: View {
    let recap: WeekRecap

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: WeekRecap.title(recap.week))
                    .font(.system(.headline, design: .serif, weight: .bold))
                    .foregroundStyle(.white)
                Text(verbatim: recap.summaryLine)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 8)
            WeekBars(daily: recap.daily, barWidth: 5)
                .frame(width: 64, height: 30)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(StoryTile<EmptyView>.night, in: .card)
        .overlay(RoundedRectangle.card.strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .contentShape(.card)
    }
}

/// Last week across the page: what it came to on the left, its seven days as bars on the
/// right, the busiest one lit.
struct WeekTile: View {
    let recap: WeekRecap

    /// Monday first, as short as the language writes them: 一, M, 月.
    private var weekdays: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = appLocale
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return Array(symbols[1...]) + [symbols[0]]
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                Text("每周回顾")
                    .font(.system(.headline, design: .serif, weight: .bold))
                    .foregroundStyle(.white)
                Text(verbatim: String(localized: "上周 · \(WeekRecap.title(recap.week))", bundle: .appLanguage))
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.top, 3)
                Spacer(minLength: 12)
                if recap.isEmpty {
                    Text("每周一，上一周会出现在这里。")
                        .font(.footnote).foregroundStyle(.white.opacity(0.6))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    figure
                    if !recap.places.isEmpty {
                        Text(verbatim: String(localized: "\(recap.places.count) 个地方", bundle: .appLanguage))
                            .font(.caption).foregroundStyle(.white.opacity(0.6))
                            .padding(.top, 2)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            days
                .frame(maxWidth: .infinity)
        }
        .padding(16)
        .frame(height: 150)
        .background {
            ZStack {
                StoryTile<EmptyView>.night
                RadialGradient(colors: [TrackMap.light.opacity(0.16), TrackMap.light.opacity(0)], center: .topLeading, startRadius: 0, endRadius: 260)
            }
        }
        .clipShape(.card)
        .overlay(RoundedRectangle.card.strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .contentShape(.card)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("每周回顾"))
        .accessibilityValue(Text(verbatim: recap.isEmpty ? "" : recap.summaryLine))
    }

    /// The ground covered, the number large and the unit beside it.
    private var figure: some View {
        let text = Format.distance(recap.distance)
        let cut = text.firstIndex { !($0.isNumber || $0 == "." || $0 == ",") } ?? text.endIndex
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: String(text[..<cut]))
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .foregroundStyle(TrackMap.light)
            Text(verbatim: String(text[cut...]).trimmingCharacters(in: .whitespaces))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }

    /// Seven bars, each over its day's letter.
    private var days: some View {
        let most = recap.daily.max() ?? 0
        let busiest = most > 0 ? recap.daily.firstIndex(of: most) : nil
        return HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(recap.daily.prefix(7).enumerated()), id: \.offset) { index, value in
                VStack(spacing: 6) {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(value > 0 ? TrackMap.light.opacity(index == busiest ? 1 : 0.5) : .white.opacity(0.12))
                            .frame(width: 8, height: max(8, proxy.size.height * (most > 0 ? value / most : 0)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                    Text(verbatim: weekdays.indices.contains(index) ? weekdays[index] : "")
                        .font(.caption2.weight(index == busiest ? .bold : .regular))
                        .foregroundStyle(.white.opacity(index == busiest ? 0.9 : 0.45))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 4)
    }
}

/// A week's seven days side by side, Monday first.
struct WeekBars: View {
    let daily: [Double]
    var barWidth: CGFloat = 6

    var body: some View {
        let most = max(daily.max() ?? 0, 1)
        GeometryReader { proxy in
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(daily.indices, id: \.self) { index in
                    Capsule()
                        .fill(daily[index] > 0 ? TrackMap.light : .white.opacity(0.15))
                        .frame(width: barWidth, height: max(barWidth, proxy.size.height * daily[index] / most))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

extension WeekRecap {
    /// "12.3 公里 · 8 个地方".
    var summaryLine: String {
        var parts = [Format.distance(distance)]
        if !places.isEmpty { parts.append(String(localized: "\(places.count) 个地方", bundle: .appLanguage)) }
        return parts.joined(separator: " · ")
    }
}

/// One week: its roads on the map, its days, how it got around and where it went.
struct WeekRecapView: View {
    let start: Date
    private var atlas = RouteAtlas.shared
    private var summaries = PlaceSummaries.shared
    @Environment(ActivityProvider.self) private var activityProvider
    @State private var recap: WeekRecap?
    @State private var steps: Double = 0
    @State private var showingMap = false

    init(start: Date) { self.start = start }

    private var week: DateInterval { WeekRecap.week(containing: start) }
    /// "上周" for last week; the year for a week of an earlier one.
    private var subtitle: String {
        if week.start == WeekRecap.lastWeek().start { return String(localized: "上周", bundle: .appLanguage) }
        let year = WeekRecap.year(of: week)
        return year == Calendar.current.component(.year, from: Date()) ? "" : String(year)
    }

    private var lines: [AtlasLine] { atlas.lines.filter { week.start <= $0.start && $0.start < week.end } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                mapCard
                if let recap {
                    figures(recap)
                    days(recap)
                    if !recap.modes.isEmpty { modes(recap) }
                    if !recap.places.isEmpty { places(recap) }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 32)
        }
        .navigationTitle(Text(verbatim: WeekRecap.title(week)))
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        .solidBarWhenScrolled()
        .fullScreenCover(isPresented: $showingMap) { RouteAtlasScreen(span: .custom(week)) }
        .task(id: "\(summaries.revision)-\(atlas.lines.count)") {
            await atlas.load()
            let lines = atlas.lines, week = week
            let made = await summaries.compute { WeekRecap.make(week: week, stays: $0, lines: lines) }
            if let made, !Task.isCancelled { recap = made }
        }
        .task {
            steps = await activityProvider.activity(from: week.start, days: 7).reduce(0) { $0 + $1.steps }
        }
    }

    // MARK: Map

    private var mapCard: some View {
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.11)
            if atlas.isLoaded {
                RouteAtlasMap(lines: lines, kind: .all, focus: recap == nil ? "" : "week-\(week.start.timeIntervalSince1970)",
                              everywhere: atlas.lines, compact: true, closeUp: true)
            } else {
                ProgressView().tint(.white)
            }
            LinearGradient(stops: [.init(color: Color(red: 0.02, green: 0.03, blue: 0.08).opacity(0.92), location: 0),
                                   .init(color: Color(red: 0.02, green: 0.03, blue: 0.08).opacity(0.7), location: 0.55),
                                   .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 120)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
            if let recap { heading(recap) }
            Button { showingMap = true } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.footnote.weight(.bold))
                    .frame(width: 38, height: 38)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("查看地图")
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .foregroundStyle(.white)
        .frame(height: 380)
        .clipShape(.card)
        .environment(\.colorScheme, .dark)
        .animation(Theme.quick, value: recap == nil)
    }

    private func heading(_ recap: WeekRecap) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: Format.distance(recap.distance))
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .monospacedDigit()
            if let comparison = recap.comparison {
                Text(verbatim: comparison).font(.subheadline.weight(.medium)).opacity(0.7)
            }
        }
        .shadow(color: .black.opacity(0.55), radius: 6)
        .padding(.horizontal, 18).padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    // MARK: Figures

    private func figures(_ recap: WeekRecap) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if steps > 0 { figure(Format.steps(steps), String(localized: "步", bundle: .appLanguage)) }
            figure("\(recap.places.count)", String(localized: "个地方", bundle: .appLanguage))
            if recap.newPlaces > 0 { figure("\(recap.newPlaces)", String(localized: "个新地方", bundle: .appLanguage)) }
            if recap.flown > 0 { figure(Format.distance(recap.flown), String(localized: "飞行", bundle: .appLanguage)) }
        }
        .padding(.horizontal, 4)
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .font(.system(.title2, design: .rounded, weight: .bold))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(verbatim: label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Days

    private func days(_ recap: WeekRecap) -> some View {
        let calendar = WeekRecap.calendar
        let most = max(recap.daily.max() ?? 0, 1)
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "每一天")
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(0..<7, id: \.self) { index in
                    let day = calendar.date(byAdding: .day, value: index, to: week.start) ?? week.start
                    NavigationLink(value: DayRoute(day: day)) {
                        VStack(spacing: 8) {
                            Spacer(minLength: 0)
                            Capsule()
                                .fill(recap.daily[index] > 0 ? TrackMap.light : .white.opacity(0.12))
                                .frame(width: 10, height: max(10, 84 * recap.daily[index] / most))
                            Text(verbatim: day.formatted(.dateTime.weekday(.narrow).locale(appLocale)))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 112)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "\(day.formatted(.dateTime.weekday(.wide).locale(appLocale))) \(Format.distance(recap.daily[index]))"))
                }
            }
        }
    }

    // MARK: Ways of getting around

    private func modes(_ recap: WeekRecap) -> some View {
        let total = max(recap.modes.reduce(0) { $0 + $1.distance }, 1)
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "怎么走的")
            GeometryReader { proxy in
                HStack(spacing: 3) {
                    ForEach(recap.modes, id: \.mode) { part in
                        Capsule().fill(part.mode.color)
                            .frame(width: max(4, (proxy.size.width - CGFloat(recap.modes.count - 1) * 3) * part.distance / total))
                    }
                }
            }
            .frame(height: 8)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 12) {
                ForEach(recap.modes, id: \.mode) { part in
                    HStack(spacing: 10) {
                        Image(systemName: part.mode.symbol)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(part.mode.color)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: part.mode.title).font(.subheadline.weight(.semibold))
                            Text(verbatim: Format.distance(part.distance)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Places

    private func places(_ recap: WeekRecap) -> some View {
        // A week in one city doesn't need its name on every row.
        let showsCity = Set(recap.places.compactMap(\.city)).count > 1
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "去过的地方")
            VStack(spacing: 0) {
                ForEach(Array(recap.places.prefix(12).enumerated()), id: \.element.id) { index, place in
                    if index > 0 { Divider().padding(.leading, 16) }
                    NavigationLink(value: DayRoute(day: place.day)) { placeRow(place, showsCity: showsCity) }
                        .buttonStyle(.plain)
                }
            }
            .background(.background.secondary, in: .card)
            if recap.places.count > 12 {
                Text("还有 \(recap.places.count - 12) 个地方")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func placeRow(_ place: WeekRecap.Place, showsCity: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: place.name).font(.body.weight(.medium)).lineLimit(1)
                    if place.isNew {
                        Text("新")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(TrackMap.light, in: .capsule)
                    }
                }
                if showsCity, let city = place.city {
                    Text(verbatim: city).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(verbatim: Format.duration(place.time))
                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(.rect)
    }
}

extension WeekRecap {
    /// How the week's distance stood beside the week before's.
    var comparison: String? {
        guard previousDistance > 0, distance > 0 else { return nil }
        let change = distance - previousDistance
        if abs(change) < previousDistance * 0.05 { return String(localized: "和前一周差不多", bundle: .appLanguage) }
        let amount = Format.distance(abs(change))
        return change > 0 ? String(localized: "比前一周多 \(amount)", bundle: .appLanguage)
                          : String(localized: "比前一周少 \(amount)", bundle: .appLanguage)
    }
}
