import SwiftUI

/// "过去一年，你是……" drawn from the person's own year rather than from stock art: a dial of
/// the twenty-four hours with a ray for each, as long as the share of the year's roads set out
/// on in that hour, lit in the archetype's colour. Under it the name set large in serif, the
/// reason in their own numbers, and how far, how many cities and countries.
struct PortraitFace: View {
    let portrait: TravellerPortrait
    var large = false
    /// How much of the dial has lit, 0…1: the rays come on around the clock as the card is first seen.
    var drawn = 1.0
    /// As the picture that's shared: square-cornered and edge to edge, the app's name on it.
    var sharing = false

    var body: some View {
        let archetype = portrait.archetype
        let deep = archetype.colors[0], bright = archetype.colors[1]
        let glow = Color(red: bright.0, green: bright.1, blue: bright.2)
        // The archetype's light, most of the way to white: what the rays and small print are in.
        let light = Color(red: bright.0 * 0.45 + 0.55, green: bright.1 * 0.45 + 0.55, blue: bright.2 * 0.45 + 0.55)
        let side: CGFloat = large ? 250 : 184
        VStack(alignment: .leading, spacing: 0) {
            HourDial(hours: portrait.hours, symbol: archetype.symbol, tint: light, progress: drawn)
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity)
                // Below the label: in English it runs across the middle, where the dial's moon is.
                .padding(.top, large ? 50 : 46)
            Text("过去一年，你是").font(.subheadline.weight(.medium)).opacity(0.7)
                .padding(.top, large ? 14 : 8)
            Text(archetype.title)
                .font(.system(size: large ? 40 : 34, weight: .bold, design: .serif))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .padding(.top, 2)
            Text(portrait.reason)
                .font(large ? .callout : .footnote)
                .opacity(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            if large, !portrait.traits.isEmpty {
                HStack(spacing: 6) {
                    ForEach(portrait.traits, id: \.self) { trait in
                        Label(trait.title, systemImage: trait.symbol)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            // A plain tint: ImageRenderer drops materials from the share image.
                            .background(Color.white.opacity(0.12), in: .capsule)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 12)
            }
            Rectangle().fill(.white.opacity(0.14)).frame(height: 0.5).padding(.top, large ? 20 : 16)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                figure(Format.distance(portrait.distance), "走过", tint: light)
                figure("\(portrait.cities)", "座城市", tint: light)
                figure("\(portrait.countries)", "个国家和地区", tint: light)
            }
            .padding(.top, 12)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, large ? 24 : 20)
        .padding(.bottom, large ? 22 : 18)
        .background {
            ZStack {
                Color(red: deep.0 * 0.14 + 0.01, green: deep.1 * 0.14 + 0.015, blue: deep.2 * 0.14 + 0.04)
                // The dial's own light, and a second, fainter one rising from the corner under the words.
                RadialGradient(colors: [glow.opacity(0.42), glow.opacity(0)], center: UnitPoint(x: 0.5, y: 0.26),
                               startRadius: 0, endRadius: side * 1.15)
                RadialGradient(colors: [Color(red: deep.0, green: deep.1, blue: deep.2).opacity(0.5), .clear],
                               center: .bottomLeading, startRadius: 0, endRadius: side * 1.6)
            }
        }
        .overlay(alignment: .topLeading) {
            // The portrait covers the past 365 days, not the calendar year.
            HStack {
                StoryLabel(text: "\(String(localized: "旅人画像", bundle: .appLanguage)) · \(String(localized: "过去一年", bundle: .appLanguage))")
                Spacer()
                if sharing { Text(AppInfo.name).font(.subheadline.weight(.bold)).foregroundStyle(.white.opacity(0.8)) }
            }
            .padding(.horizontal, large ? 24 : 20).padding(.top, large ? 22 : 18)
        }
        .clipShape(.rect(cornerRadius: sharing ? 0 : large ? 18 : 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: large ? 18 : 16, style: .continuous).strokeBorder(.white.opacity(sharing ? 0 : 0.1), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func figure(_ value: String, _ caption: LocalizedStringKey, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(large ? .title2 : .title3, design: .rounded, weight: .bold))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(caption).font(.caption2).foregroundStyle(tint.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A day as a clock face, midnight at the top: one ray an hour, as long as that hour's share
/// of the roads. A night walker's light gathers at the top, an early riser's on the right.
struct HourDial: View, Animatable {
    let hours: [Double]
    let symbol: String
    let tint: Color
    var progress = 1.0

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2
            let inner = radius * 0.38, outer = radius * 0.84
            let peak = max(hours.max() ?? 0, 0.000_1)
            func point(_ hour: Double, _ distance: CGFloat) -> CGPoint {
                let angle = hour / 24 * 2 * .pi - .pi / 2
                return CGPoint(x: centre.x + cos(angle) * distance, y: centre.y + sin(angle) * distance)
            }
            context.stroke(Path(ellipseIn: CGRect(x: centre.x - inner + 7, y: centre.y - inner + 7, width: (inner - 7) * 2, height: (inner - 7) * 2)),
                           with: .color(tint.opacity(0.16)), lineWidth: 1)
            let width = max(2.5, radius * 0.036)
            for hour in 0..<24 {
                // Eased, so the quiet hours still show beside the one everything happens in.
                // Each ray starts a moment after the one before it, from midnight round.
                let lit = min(1, max(0, progress * 1.7 - Double(hour) / 24 * 0.7))
                let grown = 1 - pow(1 - lit, 3)
                let value = (hours.count == 24 ? pow(hours[hour] / peak, 0.6) : 0) * grown
                var ray = Path()
                ray.move(to: point(Double(hour) + 0.5, inner))
                ray.addLine(to: point(Double(hour) + 0.5, inner + (outer - inner) * (0.05 + 0.95 * value)))
                // A soft halo under a bright core, like the roads on the night map.
                context.stroke(ray, with: .color(tint.opacity(0.03 + 0.15 * value)), style: StrokeStyle(lineWidth: width * 3.2, lineCap: .round))
                context.stroke(ray, with: .color(tint.opacity(0.3 + 0.7 * value)), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            // Six in the morning and six in the evening, as on a watch.
            for (hour, text) in [(6.0, "6"), (18.0, "18")] {
                context.draw(Text(verbatim: text).font(.system(size: radius * 0.1, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint.opacity(0.55)), at: point(hour, radius * 0.95))
            }
        }
        // The symbols as views over the canvas: drawn inside it, a share picture made with
        // ImageRenderer gets blank placeholders in their place.
        .overlay {
            GeometryReader { proxy in
                let radius = min(proxy.size.width, proxy.size.height) / 2
                let centre = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
                Image(systemName: "moon.fill")
                    .font(.system(size: radius * 0.1, weight: .semibold))
                    .foregroundStyle(tint.opacity(0.6))
                    .position(x: centre.x, y: centre.y - radius * 0.95)
                Image(systemName: "sun.max.fill")
                    .font(.system(size: radius * 0.1, weight: .semibold))
                    .foregroundStyle(tint.opacity(0.6))
                    .position(x: centre.x, y: centre.y + radius * 0.95)
                Image(systemName: symbol)
                    .font(.system(size: radius * 0.3, weight: .semibold))
                    .foregroundStyle(tint.opacity(min(1, progress * 2)))
                    .position(centre)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Stands in for the portrait until there's enough of the year to draw one from.
struct PortraitPlaceholderCard: View {
    var body: some View {
        StoryCard(label: String(localized: "旅人画像", bundle: .appLanguage), tint: .mint, opens: false) {
            HStack(alignment: .center, spacing: 16) {
                Text("再走一阵子，画像就会出现。")
                    .font(.system(.title3, design: .serif, weight: .bold)).foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                // The dial the portrait will have, still dark.
                HourDial(hours: [], symbol: TravellerPortrait.Archetype.explorer.symbol, tint: .white.opacity(0.5))
                    .frame(width: 84, height: 84)
            }
        }
    }
}

struct PortraitCard: View {
    let portrait: TravellerPortrait
    @State private var showing = false
    @State private var drawn = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { showing = true } label: { PortraitFace(portrait: portrait, drawn: reduceMotion ? 1 : drawn) }
            .buttonStyle(PressableStyle())
            // Lights up once, as it scrolls into view, not while it is still below the screen.
            .onScrollVisibilityChange(threshold: 0.45) { visible in
                guard visible, drawn == 0 else { return }
                withAnimation(.easeOut(duration: 1.5)) { drawn = 1 }
            }
            .sheet(isPresented: $showing) { PortraitSheet(portrait: portrait) }
    }
}

/// The portrait large, the numbers behind it, and a way to share it.
struct PortraitSheet: View {
    let portrait: TravellerPortrait
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var appeared = false
    @State private var drawn = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    PortraitFace(portrait: portrait, large: true, drawn: drawn)
                        .scaleEffect(appeared ? 1 : 0.92)
                        .opacity(appeared ? 1 : 0)
                    YearInTiles(portrait: portrait, appeared: appeared)
                    Text("画像根据过去一年的轨迹和地点算出，只在你的手机上计算。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("旅人画像")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
                if let image {
                    ToolbarItem(placement: .primaryAction) {
                        ShareImageButton(card: { ShareImage(id: "portrait", title: portrait.archetype.title, image: image) }) {
                            Label("分享", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.75)) { appeared = true }
            if reduceMotion { drawn = 1 } else { withAnimation(.easeOut(duration: 1.5).delay(0.25)) { drawn = 1 } }
            let renderer = ImageRenderer(content: PortraitFace(portrait: portrait, large: true, sharing: true)
                .frame(width: 390)
                .environment(\.locale, appLocale))
            renderer.scale = 3
            image = renderer.uiImage
        }
    }
}

/// "你的过去一年" as a set of tiles: night and dawn as two skies, how you got around as one
/// bar, new places and home as two rings.
struct YearInTiles: View {
    let portrait: TravellerPortrait
    let appeared: Bool

    private func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0)).locale(appLocale)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("你的过去一年").font(.system(.title3, design: .serif, weight: .bold))
            HStack(spacing: 12) {
                skyTile(title: "夜里九点以后", value: portrait.night, symbol: "moon.stars.fill",
                        colors: [Color(red: 0.1, green: 0.1, blue: 0.3), Color(red: 0.35, green: 0.25, blue: 0.6)])
                skyTile(title: "早上八点以前", value: portrait.early, symbol: "sunrise.fill",
                        colors: [Color(red: 0.98, green: 0.55, blue: 0.4), Color(red: 1, green: 0.82, blue: 0.55)],
                        ink: Color(red: 0.4, green: 0.16, blue: 0.1))
            }
            modesTile
            HStack(spacing: 12) {
                ringTile(title: "新去的地方", detail: "最近三个月", value: portrait.newPlaces, tint: .mint, symbol: "binoculars.fill")
                ringTile(title: "在家的时间", detail: "最近三个月", value: portrait.atHome, tint: .pink, symbol: "house.fill")
            }
        }
    }

    /// A share of the year's walking as a little sky, the number set large on it.
    private func skyTile(title: LocalizedStringKey, value: Double, symbol: String, colors: [Color], ink: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.title2).symbolRenderingMode(.hierarchical)
            Spacer(minLength: 8)
            Text(percent(appeared ? value : 0))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .contentTransition(.numericText())
            Text(title).font(.caption.weight(.semibold)).opacity(0.85)
            Text("的路").font(.caption2).opacity(0.7)
        }
        .foregroundStyle(ink)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 156)
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: .rect(cornerRadius: 12, style: .continuous))
        .animation(.smooth(duration: 0.9).delay(0.2), value: appeared)
    }

    /// Walking, cycling and riding as the parts of one bar.
    private var modesTile: some View {
        let parts: [(LocalizedStringKey, Double, Color, String)] = [
            ("步行", portrait.onFoot, .green, "figure.walk"),
            ("骑行", portrait.cycling, .teal, "bicycle"),
            ("乘车和地铁", portrait.riding, .blue, "tram.fill"),
        ]
        return VStack(alignment: .leading, spacing: 12) {
            Text("怎么走的").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            GeometryReader { geo in
                HStack(spacing: 3) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        if part.1 > 0.005 {
                            Capsule().fill(part.2.gradient)
                                .frame(width: max(6, (geo.size.width - 6) * (appeared ? part.1 : 1 / 3)))
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 14)
            .animation(.spring(response: 0.9, dampingFraction: 0.85).delay(0.2), value: appeared)
            HStack(spacing: 16) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(part.0, systemImage: part.3).font(.caption).foregroundStyle(part.2)
                        Text(percent(part.1)).font(.system(.headline, design: .rounded)).monospacedDigit()
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 12, style: .continuous))
    }

    /// A share as a ring filling up, the number in the middle.
    private func ringTile(title: LocalizedStringKey, detail: LocalizedStringKey, value: Double, tint: Color, symbol: String) -> some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().stroke(tint.opacity(0.15), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: appeared ? value : 0)
                    .stroke(tint.gradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Image(systemName: symbol).font(.caption).foregroundStyle(tint)
                    Text(percent(value)).font(.system(.title3, design: .rounded, weight: .bold)).monospacedDigit()
                }
            }
            .frame(width: 92, height: 92)
            .animation(.spring(response: 1.1, dampingFraction: 0.85).delay(0.3), value: appeared)
            VStack(spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .background(.background.secondary, in: .rect(cornerRadius: 12, style: .continuous))
    }
}
