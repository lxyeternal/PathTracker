import SwiftUI

/// The province seals on the night: each one pressed glows like a lantern on the dark map,
/// and the order they were earned runs below as a line of light.
enum SealGlow {
    /// The warm red a seal throws on the dark.
    static let light = Color(red: 1.0, green: 0.42, blue: 0.30)
}

/// "13 / 34" with what it counts, set like the figures on Places.
struct StampTally: View {
    let count: Int
    var total: Int?
    let title: LocalizedStringKey
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(count)")
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .contentTransition(.numericText())
            if let total { Text("/ \(total)").font(.title3).foregroundStyle(.secondary) }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
    }
}

struct ProvinceSealHeader: View {
    let count: Int
    let total: Int
    let cities: Int

    var body: some View {
        StampTally(count: count, total: total, title: "盖上的省份印",
                   detail: String(localized: "\(cities) 座城市", bundle: .appLanguage))
    }
}

/// The seals in the order they were pressed, newest first, as beads on a line of light.
struct ProvinceTimeline: View {
    let items: [(province: Province, visit: LightUpInsights.Visit)]

    private static let rail: CGFloat = 26

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.province.id) { index, item in
                NavigationLink(value: item.province) {
                    row(item.province, item.visit, isFirst: index == 0, isLast: index == items.count - 1)
                }
                .buttonStyle(PressableStyle())
            }
        }
    }

    private func row(_ province: Province, _ visit: LightUpInsights.Visit, isFirst: Bool, isLast: Bool) -> some View {
        let cities = visit.topCities.filter { $0 != province.name && $0 != province.chineseName }.prefix(3)
        return HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .top) {
                if !(isFirst && isLast) {
                    Rectangle()
                        .fill(SealGlow.light.opacity(0.28))
                        .frame(width: 2)
                        .mask {
                            LinearGradient(stops: [.init(color: isFirst ? .clear : .black, location: 0), .init(color: .black, location: isFirst ? 0.4 : 0),
                                                   .init(color: .black, location: isLast ? 0.3 : 1), .init(color: isLast ? .clear : .black, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                }
                // A bead of light, not another seal: the seals live on the map above.
                Circle()
                    .fill(isFirst ? Color.white : SealGlow.light)
                    .frame(width: isFirst ? 10 : 8, height: isFirst ? 10 : 8)
                    .background(Circle().fill(SealGlow.light.opacity(0.35)).frame(width: 20, height: 20).blur(radius: 4))
                    .shadow(color: SealGlow.light.opacity(0.9), radius: isFirst ? 7 : 4)
                    .padding(.top, 17)
            }
            .frame(width: Self.rail)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(province.name).font(.body.weight(.semibold))
                    Spacer()
                    Text(visit.firstVisit.formatted(.dateTime.year().month().locale(appLocale)))
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                Text(verbatim: ([String(localized: "\(visit.days.count) 天", bundle: .appLanguage)] + cities).joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.top, 10)
            .padding(.bottom, 18)
        }
        .padding(.horizontal, 4)
        .contentShape(.rect)
    }
}

/// What opens from a seal on the map: the seal large, pressed again, with when and where.
struct SealCard: View {
    let province: Province
    let visit: LightUpInsights.Visit?
    let onOpen: () -> Void
    let onClose: () -> Void
    @State private var pressed = false

    var body: some View {
        let stamp = Stamp(id: "province.\(province.id)", kind: .province, date: visit?.firstVisit ?? .now, provinceID: province.id)
        VStack(spacing: 0) {
            Group {
                if visit != nil {
                    // Pressed again each time it's opened, and left glowing.
                    StampArt(stamp: stamp)
                        .frame(width: 112, height: 112)
                        .rotationEffect(.degrees(stamp.tilt * 0.3))
                        .shadow(color: SealGlow.light.opacity(pressed ? 0.55 : 0), radius: 22)
                        .scaleEffect(pressed ? 1 : 1.25)
                        .opacity(pressed ? 1 : 0)
                        .blur(radius: pressed ? 0 : 2)
                } else {
                    Text(ProvinceSeal.character(for: province.id))
                        .font(.system(size: 64, weight: .heavy))
                        .foregroundStyle(.white.opacity(0.18))
                        .frame(width: 112, height: 112)
                        .overlay(ProvinceSealArt.face(ProvinceSeal.outline(for: province.id), inset: 6)
                                    .stroke(.white.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])))
                }
            }
            .padding(.top, 36)

            Text(province.name)
                .font(.title2.weight(.bold))
                .padding(.top, 22)

            if let visit {
                let cities = visit.topCities.filter { $0 != province.name && $0 != province.chineseName }
                HStack(spacing: 6) {
                    Text("首次到访")
                    Text(visit.firstVisit.formatted(.dateTime.year().month().day().locale(appLocale)))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
                Text(verbatim: ([String(localized: "去过 \(visit.days.count) 天", bundle: .appLanguage)] + cities.prefix(4)).joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
                    .padding(.horizontal, 24)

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
                .tint(Ink.cinnabar.color)
                .padding(.bottom, 26)
            } else {
                Text("去过\(province.name)之后，这枚印会盖上。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
                    .padding(.horizontal, 24)
                Spacer(minLength: 16)
            }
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
            guard visit != nil else { return }
            try? await Task.sleep(for: .milliseconds(220))
            withAnimation(.spring(response: 0.28, dampingFraction: 0.62)) { pressed = true }
        }
    }
}
