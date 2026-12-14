import SwiftUI

/// The stories of everyday life under the stats page's own: each a page of the same book,
/// night ink lit in the roads' gold, and each there only when the records can say it.
struct LifeStoriesSection: View {
    let stories: LifeStories

    var body: some View {
        if !stories.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "生活的样子")
                if let radius = stories.radius { RadiusCard(radius: radius) }
                if !stories.cities.isEmpty { CityTimeCard(cities: stories.cities) }
                if let route = stories.route { RouteCard(route: route) }
                if !stories.lapsed.isEmpty { LapsedCard(places: stories.lapsed) }
                if !stories.years.isEmpty { YearsCard(years: stories.years) }
            }
        }
    }
}

private let gold = TrackMap.light

/// A figure large in gold with its unit small beside it: "8.2" "公里".
private struct GoldFigure: View {
    let text: String
    var size: CGFloat = 34

    var body: some View {
        let cut = text.firstIndex { !($0.isNumber || $0 == "." || $0 == ",") } ?? text.endIndex
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: String(text[..<cut]))
                .font(.system(size: size, weight: .heavy, design: .rounded))
                .foregroundStyle(gold)
            Text(verbatim: String(text[cut...]).trimmingCharacters(in: .whitespaces))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .monospacedDigit()
    }
}

// MARK: Life radius

/// How far the everyday reached: this year's ring in gold, last year's faint around or
/// inside it, and each day's farthest point as a speck between them.
private struct RadiusCard: View {
    let radius: LifeStories.Radius

    var body: some View {
        StoryCard(label: String(localized: "生活半径", bundle: .appLanguage), tint: gold, opens: false) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    GoldFigure(text: Format.distance(radius.current.meters))
                    Text(verbatim: String(localized: "\(String(radius.current.year)) 年，八成的日子在这个范围里", bundle: .appLanguage))
                        .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                    if let previous = radius.previous {
                        Text(verbatim: comparison(previous))
                            .font(.footnote).foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.top, 2)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                RadiusRings(radius: radius)
                    .frame(width: 112, height: 112)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func comparison(_ previous: LifeStories.Radius.Reach) -> String {
        let last = String(localized: "\(String(previous.year)) 年 \(Format.distance(previous.meters))", bundle: .appLanguage)
        let change = radius.current.meters - previous.meters
        // Within a tenth either way it's the same everyday.
        guard abs(change) > max(previous.meters, 1) * 0.1 else {
            return "\(last) · \(String(localized: "差不多", bundle: .appLanguage))"
        }
        let amount = Format.distance(abs(change))
        return "\(last) · " + (change > 0 ? String(localized: "大了 \(amount)", bundle: .appLanguage)
                                         : String(localized: "小了 \(amount)", bundle: .appLanguage))
    }
}

private struct RadiusRings: View {
    let radius: LifeStories.Radius

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = max(radius.current.meters, radius.previous?.meters ?? 0, 1)
            let scale = (min(size.width, size.height) / 2 - 8) / outer
            // Each day's farthest point; days far beyond the rings leave the picture.
            for point in radius.points where point.meters <= outer * 1.3 {
                let r = point.meters * scale
                let p = CGPoint(x: centre.x + sin(point.bearing) * r, y: centre.y - cos(point.bearing) * r)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 1.2, y: p.y - 1.2, width: 2.4, height: 2.4)), with: .color(gold.opacity(0.45)))
            }
            if let previous = radius.previous {
                let r = previous.meters * scale
                context.stroke(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2)),
                               with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            let r = radius.current.meters * scale
            let ring = Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
            context.drawLayer { glow in
                glow.addFilter(.blur(radius: 4))
                glow.stroke(ring, with: .color(gold.opacity(0.6)), lineWidth: 3)
            }
            context.stroke(ring, with: .color(gold), lineWidth: 1.5)
            context.fill(Path(ellipseIn: CGRect(x: centre.x - 3, y: centre.y - 3, width: 6, height: 6)), with: .color(.white))
        }
        .accessibilityHidden(true)
    }
}

// MARK: City time

private struct CityTimeCard: View {
    let cities: [LifeStories.CityDays]

    var body: some View {
        let most = Double(max(cities.first?.days ?? 1, 1))
        StoryCard(label: String(localized: "待得最久的城市", bundle: .appLanguage), tint: gold, opens: false) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(cities.enumerated()), id: \.element.name) { index, city in
                    HStack(alignment: .center, spacing: 12) {
                        Text(verbatim: "\(index + 1)")
                            .font(.system(.subheadline, design: .serif, weight: .bold))
                            .foregroundStyle(index == 0 ? gold : .white.opacity(0.45))
                            .frame(width: 14, alignment: .leading)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(verbatim: city.name)
                                    .font(.system(index == 0 ? .headline : .subheadline, design: .serif, weight: .bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(verbatim: String(localized: "\(city.days) 天", bundle: .appLanguage))
                                    .font(.footnote.weight(index == 0 ? .semibold : .regular))
                                    .foregroundStyle(.white.opacity(index == 0 ? 0.85 : 0.55))
                                    .monospacedDigit()
                            }
                            GeometryReader { proxy in
                                Capsule().fill(gold.opacity(index == 0 ? 1 : 0.45))
                                    .frame(width: max(4, proxy.size.width * Double(city.days) / most), height: 3)
                            }
                            .frame(height: 3)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: Most travelled

private struct RouteCard: View {
    let route: LifeStories.Route

    var body: some View {
        StoryCard(label: String(localized: "走得最多的路", bundle: .appLanguage), tint: gold, opens: false) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: route.from)
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.left.arrow.right").font(.caption.weight(.bold)).foregroundStyle(gold)
                            Text(verbatim: route.to)
                        }
                    }
                    .font(.system(.title3, design: .serif, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.75)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(verbatim: "\(route.times)")
                            .font(.system(size: 26, weight: .heavy, design: .rounded))
                            .foregroundStyle(gold)
                        Text(verbatim: String(localized: "次 · 相距 \(Format.distance(route.span))", bundle: .appLanguage))
                            .font(.footnote).foregroundStyle(.white.opacity(0.6))
                    }
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .monospacedDigit()
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                RouteLine(points: route.path.count > 1 ? route.path : route.ends)
                    .frame(width: 104, height: 76)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The way itself, drawn alone: a gold line with a light at each end.
private struct RouteLine: View {
    let points: [SIMD2<Float>]

    var body: some View {
        Canvas { context, size in
            guard points.count > 1 else { return }
            let lat = Double(points.map(\.x).reduce(0, +)) / Double(points.count)
            let squash = cos(lat * .pi / 180)
            let xs = points.map { Double($0.y) * squash }, ys = points.map { Double($0.x) }
            let (minX, maxX, minY, maxY) = (xs.min()!, xs.max()!, ys.min()!, ys.max()!)
            let inset = 8.0
            let scale = min((size.width - inset * 2) / max(maxX - minX, 1e-9), (size.height - inset * 2) / max(maxY - minY, 1e-9))
            let offset = CGPoint(x: (size.width - (maxX - minX) * scale) / 2, y: (size.height - (maxY - minY) * scale) / 2)
            func at(_ i: Int) -> CGPoint { CGPoint(x: offset.x + (xs[i] - minX) * scale, y: offset.y + (maxY - ys[i]) * scale) }
            var path = Path()
            path.move(to: at(0))
            for i in points.indices.dropFirst() { path.addLine(to: at(i)) }
            let style = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            context.drawLayer { glow in
                glow.addFilter(.blur(radius: 4))
                glow.stroke(path, with: .color(gold.opacity(0.7)), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            context.stroke(path, with: .color(gold), style: style)
            for end in [at(0), at(points.count - 1)] {
                context.fill(Path(ellipseIn: CGRect(x: end.x - 3.5, y: end.y - 3.5, width: 7, height: 7)), with: .color(.white))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Not been in a while

private struct LapsedCard: View {
    let places: [LifeStories.Lapsed]

    var body: some View {
        StoryCard(label: String(localized: "好久没去了", bundle: .appLanguage), tint: gold, opens: false) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(places.enumerated()), id: \.offset) { _, place in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: place.name)
                                .font(.system(.headline, design: .serif, weight: .bold))
                                .foregroundStyle(.white)
                            Text(verbatim: [place.city, String(localized: "去过 \(place.visits) 次", bundle: .appLanguage)]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.footnote).foregroundStyle(.white.opacity(0.55))
                        }
                        .lineLimit(1)
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(verbatim: lastTime(place.last))
                                .font(.subheadline.weight(.semibold)).foregroundStyle(gold)
                            Text("上次去").font(.caption2).foregroundStyle(.white.opacity(0.45))
                        }
                        .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// The month, with the year when it wasn't this one.
    private func lastTime(_ date: Date) -> String {
        Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
            ? date.formatted(.dateTime.month(.abbreviated).day().locale(appLocale))
            : date.formatted(.dateTime.year().month(.abbreviated).locale(appLocale))
    }
}

// MARK: How life changed

private struct YearsCard: View {
    let years: [LifeStories.Year]

    /// "从杭州到上海" when the main city moved; "这几年都在上海" when it stayed.
    private var headline: String {
        guard let newest = years.first, let oldest = years.last else { return "" }
        return newest.city == oldest.city
            ? String(localized: "这几年都在\(newest.city)", bundle: .appLanguage)
            : String(localized: "从\(oldest.city)到\(newest.city)", bundle: .appLanguage)
    }

    var body: some View {
        StoryCard(label: String(localized: "生活的变化", bundle: .appLanguage), tint: gold, opens: false) {
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: headline)
                    .font(.system(.title2, design: .serif, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(years.enumerated()), id: \.element.year) { index, year in
                        row(year, isFirst: index == 0, isLast: index == years.count - 1)
                    }
                }
            }
        }
    }

    /// One year beside a thread that runs down through the years.
    private func row(_ year: LifeStories.Year, isFirst: Bool, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: String(year.year))
                .font(.system(.subheadline, design: .serif, weight: .bold))
                .foregroundStyle(isFirst ? gold : .white.opacity(0.55))
                .monospacedDigit()
                .frame(width: 44, alignment: .leading)
            VStack(spacing: 0) {
                Circle().fill(isFirst ? gold : .white.opacity(0.35)).frame(width: 7, height: 7).padding(.top, 6)
                if !isLast { Rectangle().fill(.white.opacity(0.15)).frame(width: 1).frame(maxHeight: .infinity) }
            }
            .frame(width: 7)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: year.city)
                        .font(.system(.headline, design: .serif, weight: .bold)).foregroundStyle(.white)
                    Text(verbatim: String(localized: "\(year.cityDays) 天", bundle: .appLanguage))
                        .font(.footnote).foregroundStyle(.white.opacity(0.55)).monospacedDigit()
                }
                if let route = year.route {
                    Text(verbatim: "\(route.from) ⇄ \(route.to)")
                        .font(.footnote).foregroundStyle(.white.opacity(0.55))
                }
            }
            .lineLimit(1)
            .padding(.bottom, isLast ? 0 : 14)
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
