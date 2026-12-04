import SwiftUI

/// Every city's stamp on the night, gathered by country. The stamps carry their own names and
/// dates, so nothing is written under them; a tap opens the stamp with what it stands for.
struct CityStampWall: View {
    let book: StampBook
    let onOpen: (Stamp) -> Void
    /// Countries opened past their first two rows.
    @State private var expanded: Set<String> = []

    /// Two rows of three; a country with more folds the rest away.
    private static let folded = 6

    private var groups: [(code: String, stamps: [Stamp])] {
        var order: [String] = []
        var byCountry: [String: [Stamp]] = [:]
        for stamp in book.cities {
            let code = stamp.countryCode ?? ""
            if byCountry[code] == nil { order.append(code) }
            byCountry[code, default: []].append(stamp)
        }
        // Home first, then most cities; newest stamp first within a country.
        return order.map { ($0, (byCountry[$0] ?? []).sorted { $0.date > $1.date }) }
            .sorted { ($0.code == book.home ? 1 : 0, $0.stamps.count) > ($1.code == book.home ? 1 : 0, $1.stamps.count) }
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 30) {
            ForEach(groups, id: \.code) { group in
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: "\(String.flag(for: group.code)) \(WorldInsights.countryName(code: group.code, fallback: nil))")
                            .font(.headline)
                        Spacer()
                        Text("\(group.stamps.count) 枚").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(.horizontal, 4)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 6) {
                        let open = expanded.contains(group.code)
                        let shown = open ? group.stamps : Array(group.stamps.prefix(Self.folded))
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, stamp in
                            Button { onOpen(stamp) } label: {
                                GlowingStamp(stamp: stamp)
                                    .frame(height: 106)
                                    .padding(6)
                                    .stampIn(stamp, delay: 0.15 + Double(index % 9) * 0.12, tilt: stamp.tilt)
                                    // The middle column sits a little lower, so the rows don't read as a table.
                                    .offset(y: index % 3 == 1 ? 16 : 0)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                    .padding(.bottom, 16)

                    if group.stamps.count > Self.folded {
                        let open = expanded.contains(group.code)
                        Button {
                            withAnimation(.smooth(duration: 0.4)) {
                                if open { expanded.remove(group.code) } else { expanded.insert(group.code) }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(open ? "收起" : "全部")
                                Image(systemName: "chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .rotationEffect(.degrees(open ? 180 : 0))
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.glass)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

/// What opens from a stamp: the stamp large, pressed again, with when, and for a city how long.
struct StampCard: View {
    let stamp: Stamp
    let days: Int?
    let onOpen: () -> Void
    let onClose: () -> Void
    @State private var pressed = false

    var body: some View {
        VStack(spacing: 0) {
            GlowingStamp(stamp: stamp, glow: pressed ? 18 : 0)
                .frame(width: 150, height: 150)
                .rotationEffect(.degrees(stamp.tilt * 0.3))
                .scaleEffect(pressed ? 1 : 1.25)
                .opacity(pressed ? 1 : 0)
                .blur(radius: pressed ? 0 : 2)
                .padding(.top, 30)

            Text(verbatim: Self.title(stamp))
                .font(.title2.weight(.bold))
                .padding(.top, 18)

            HStack(spacing: 6) {
                if stamp.kind == .city { Text("首次到访") }
                Text(stamp.date.formatted(.dateTime.year().month().day().locale(appLocale)))
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.top, 6)

            let country = WorldInsights.countryName(code: stamp.countryCode ?? "", fallback: nil)
            // Singapore the city and Singapore the country are said once.
            let showsCountry = !country.isEmpty && (stamp.kind != .city || country != CityStampStyle.displayName(stamp))
            // A keepsake is titled by what it marks, so where it was pressed goes here.
            let place = stamp.kind == .city ? nil : Optional(CityStampStyle.displayName(stamp)).flatMap { $0.isEmpty ? nil : $0 }
            Text(verbatim: ([days.map { String(localized: "去过 \($0) 天", bundle: .appLanguage) }, place,
                             showsCountry && country != place ? country : nil]
                    .compactMap { $0 }).joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 4)

            Spacer(minLength: 16)
            Button(action: onOpen) {
                HStack(spacing: 4) {
                    Text("详情")
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .font(.body.weight(.semibold))
                .padding(.horizontal, 26)
                .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(StampArt.glow(for: stamp).mix(with: .black, by: 0.15))
            .padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            Button("关闭", systemImage: "xmark", action: onClose)
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .padding()
        }
        .sensoryFeedback(.impact(weight: .heavy, intensity: 0.8), trigger: pressed) { _, now in now }
        .task {
            try? await Task.sleep(for: .milliseconds(220))
            withAnimation(.spring(response: 0.28, dampingFraction: 0.62)) { pressed = true }
        }
    }

    /// A city by its name; a keepsake by what it marks: 赤道, 2026 跨年, 最北.
    static func title(_ stamp: Stamp) -> String {
        guard stamp.kind == .special, let code = stamp.code else { return CityStampStyle.displayName(stamp) }
        let key: String.LocalizationValue? = switch code {
        case "equator": "赤道"
        case "dateline": "日期变更线"
        case "arctic": "北极圈"
        case "antarctic": "南极圈"
        case "record.north": "最北"
        case "record.south": "最南"
        case "record.east": "最东"
        case "record.west": "最西"
        case "record.high": "最高"
        default: nil
        }
        if let key { return String(localized: key, bundle: .appLanguage) }
        if code.hasPrefix("newyear.") {
            let year = String(code.dropFirst("newyear.".count))
            return String(localized: "\(year) 跨年", bundle: .appLanguage)
        }
        return CityStampStyle.displayName(stamp)
    }
}
