import SwiftUI

struct VisaFreeRoute: Hashable {
    let passport: String
}

/// In the wallet under the cards: the passport's leather, and on it the world with every place
/// it opens without a visa picked out in foil.
struct VisaFreeCard: View {
    let passport: String
    private var style = PassportStyle.shared

    init(passport: String) { self.passport = passport }

    var body: some View {
        let destinations = VisaFree.destinations(for: passport)
        NavigationLink(value: VisaFreeRoute(passport: passport)) {
            VisaFreeCover(passport: passport, count: destinations.count, lit: Set(destinations.map(\.to)),
                          theme: style.theme, chevron: true)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(Text(String(localized: "免签可去 \(destinations.count) 个国家和地区", bundle: .appLanguage)))
    }
}

/// The leather panel shared by the wallet card and the top of the list.
private struct VisaFreeCover: View {
    let passport: String
    let count: Int
    let lit: Set<String>
    let theme: PassportTheme
    var chevron = false

    var body: some View {
        let tone = theme.foilTone
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(VisaFree.passportName(passport))
                        .font(.caption.weight(.semibold))
                        .tracking(0.8)
                        .foregroundStyle(tone.opacity(0.7))
                    Text(count.formatted())
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(theme.foil)
                        .contentTransition(.numericText())
                    Text("免签可去的国家和地区")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(tone.opacity(0.9))
                }
                Spacer(minLength: 0)
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(tone.opacity(0.6))
                        .padding(.top, 2)
                }
            }
            VisaFreeAtlas(lit: lit, home: passport, tone: tone)
                .aspectRatio(1 / AtlasShapes.aspect, contentMode: .fit)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            LinearGradient(colors: [theme.leather.mix(with: .white, by: 0.08), theme.leather.mix(with: .black, by: 0.3)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
    }
}

/// The world in the atlas projection: land faint, the open countries in foil, home ringed.
private struct VisaFreeAtlas: View {
    let lit: Set<String>
    let home: String
    let tone: Color

    var body: some View {
        // Paths are made here, on the main actor; the canvas only draws them.
        let land = AtlasShapes.land()
        let open = lit.sorted().map(AtlasShapes.country)
        let anchor = AtlasShapes.anchor(home)
        Canvas { context, size in
            let scale = CGAffineTransform(scaleX: size.width, y: size.height)
            context.fill(land.applying(scale), with: .color(tone.opacity(0.13)))
            var glow = context
            glow.addFilter(.shadow(color: tone.opacity(0.55), radius: 2.5))
            for path in open {
                glow.fill(path.applying(scale), with: .color(tone.opacity(0.92)))
            }
            if let anchor {
                let p = CGPoint(x: anchor.x * size.width, y: anchor.y * size.height)
                let k = size.width / 300
                let ring = 4.2 * k, dot = 1.8 * k
                context.stroke(Path(ellipseIn: CGRect(x: p.x - ring, y: p.y - ring, width: 2 * ring, height: 2 * ring)),
                               with: .color(.white.opacity(0.9)), lineWidth: 1 * k)
                context.fill(Path(ellipseIn: CGRect(x: p.x - dot, y: p.y - dot, width: 2 * dot, height: 2 * dot)), with: .color(.white))
            }
        }
        .animation(.easeInOut(duration: 0.35), value: lit)
        .accessibilityHidden(true)
    }
}

extension PassportTheme {
    /// The foil as one flat colour, for drawing land and type on the leather.
    var foilTone: Color {
        switch self {
        case .navy: Color(red: 0.86, green: 0.88, blue: 0.93)
        case .midnight: Color(red: 0.92, green: 0.84, blue: 0.64)
        default: Color(red: 0.92, green: 0.77, blue: 0.47)
        }
    }
}

/// Every place the passport gets into without a visa, by continent: how long a visit may last
/// and anything to do before going.
struct VisaFreeView: View {
    let passport: String
    @State private var continent: String?
    @State private var query = ""
    private var style = PassportStyle.shared

    init(passport: String) { self.passport = passport }

    private var all: [VisaFree.Destination] { VisaFree.destinations(for: passport) }

    private var shown: [VisaFree.Destination] {
        all.filter { destination in
            (continent == nil || destination.continent == continent)
                && (query.isEmpty || destination.name.localizedStandardContains(query) || destination.to.localizedCaseInsensitiveContains(query))
        }
    }

    private var groups: [(id: String, destinations: [VisaFree.Destination])] {
        let byContinent = Dictionary(grouping: shown) { $0.continent ?? "" }
        return VisaFree.continentOrder.compactMap { id in
            guard let found = byContinent[id], !found.isEmpty else { return nil }
            return (id, found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
    }

    var body: some View {
        CardForm {
            VisaFreeCover(passport: passport, count: all.count, lit: Set(shown.map(\.to)), theme: style.theme)
            chips
            ForEach(groups, id: \.id) { group in
                CardSection(inset: 58) {
                    ForEach(group.destinations) { destination in
                        DestinationRow(destination: destination)
                    }
                } header: {
                    Text(continentName(group.id))
                }
            }
            if groups.isEmpty {
                ContentUnavailableView.search(text: query)
            }
            footer
        }
        .navigationTitle(String(localized: "免签目的地", bundle: .appLanguage))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text("搜索国家或地区"))
    }

    private var chips: some View {
        let counts = Dictionary(grouping: all) { $0.continent ?? "" }.mapValues(\.count)
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip(String(localized: "全部", bundle: .appLanguage), count: all.count, id: nil)
                ForEach(VisaFree.continentOrder.filter { counts[$0, default: 0] > 0 }, id: \.self) { id in
                    chip(continentName(id), count: counts[id, default: 0], id: id)
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func chip(_ title: String, count: Int, id: String?) -> some View {
        let on = continent == id
        let theme = style.theme
        return Button {
            withAnimation(.snappy) { continent = id }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                Text(verbatim: "\(count)")
                    .monospacedDigit()
                    .foregroundStyle(on ? AnyShapeStyle(theme.foilTone.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(on ? AnyShapeStyle(theme.foilTone) : AnyShapeStyle(.primary))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(on ? AnyShapeStyle(theme.leather) : AnyShapeStyle(.background.secondary), in: .capsule)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var footer: some View {
        let date = VisaFree.updated?.formatted(.dateTime.year().month().locale(appLocale)) ?? ""
        return Text(String(localized: "免签政策随时会变，出发前请以目的地官方信息为准。整理于 \(date)。", bundle: .appLanguage))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }

    private func continentName(_ id: String) -> String {
        appLocale.localizedString(forRegionCode: id) ?? id
    }
}

private struct DestinationRow: View {
    let destination: VisaFree.Destination

    private var requirement: String? {
        if let eta = destination.eta { return String(localized: "出发前申请 \(eta)", bundle: .appLanguage) }
        if let form = destination.form { return String(localized: "入境前在线填写 \(form)", bundle: .appLanguage) }
        return nil
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(String.flag(for: destination.to))
                .font(.system(size: 26))
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(destination.name)
                if let requirement {
                    Text(requirement)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            if let days = destination.days {
                Text(String(localized: "\(days) 天", bundle: .appLanguage))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
