import SwiftUI

/// The app's visual rules, in one place, so every screen reads as one product.
///
/// - Colour has roles: amber gold is Waytrace's own colour; blue is left to system controls
///   (toggles, links, the system's own buttons); green means recording; orange means paused or
///   needs attention; red means delete or due. Movement modes and place kinds keep their own
///   colours: they are data, not roles.
/// - Corners come in two sizes: main cards, and the tiles and photos inside or beside them.
///   Anything else is a capsule or a circle.
/// - A big figure's unit is always the same fraction of it ("11.9 公里").
/// - Motion has two speeds: quick for everyday actions, slow for celebrations.
/// - Glass is for what floats over content (top bars, the tab bar, map buttons, 回到今天),
///   never for content cards.
enum Theme {
    // MARK: Colour roles

    /// Waytrace's own colour: the amber of the globe's lights and the routes.
    static let brand = TrackMap.light
    /// System controls only.
    static let control = Color.blue
    /// Text and symbols on a solid amber fill.
    static let onBrand = Color.black.opacity(0.85)
    /// Recording now.
    static let recording = Color.green
    /// Paused, or something that needs the user's attention.
    static let attention = Color.orange
    /// Delete, or something that is due.
    static let destructive = Color.red

    // MARK: Corners

    /// Main cards: the timeline's cards, a trip card, a stats card.
    static let cardRadius: CGFloat = 16
    /// Secondary cards, tiles and photos.
    static let tileRadius: CGFloat = 12

    // MARK: Figures

    /// A unit's size as a fraction of its figure's.
    static let unitRatio: CGFloat = 0.5

    // MARK: Motion

    /// Everyday actions: opening, selecting, switching, expanding.
    static let quick = Animation.snappy(duration: 0.3)
    /// Celebrations: a stamp landing, a halo, a reveal.
    static let celebration = Animation.smooth(duration: 0.9)
}

extension Shape where Self == RoundedRectangle {
    /// A main card's shape.
    static var card: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous) }
    /// A tile's or photo's shape.
    static var tile: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous) }
}

extension View {
    /// The main action on a page or in a card: amber, solid, dark words, not glass (glass is
    /// for what floats over a map, a photo or the camera).
    func cardAction() -> some View {
        buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Theme.brand)
            .foregroundStyle(Theme.onBrand)
    }

    /// The quieter action beside a main one: a pale capsule with white words.
    func secondaryAction() -> some View {
        buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(.white)
            .foregroundStyle(.white)
    }

    /// Words that sit over a map or a photo without being a control: a dark veil with a
    /// hairline edge, not glass, which is kept for what can be pressed.
    func veil<S: Shape>(in shape: S) -> some View {
        background {
            shape.fill(.black.opacity(0.55))
                .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 0.5))
        }
    }
}

/// A big figure with its unit after it at `Theme.unitRatio` of its size, sharing a baseline:
/// "11.9 公里". The text is cut at the first character that isn't part of the number; with
/// `splits` off (a time like "1小时7分钟") it stays whole.
struct Figure: View {
    let text: String
    var size: CGFloat = 34
    var weight: Font.Weight = .semibold
    var splits = true
    var tint: Color = .primary
    var unitColor: Color = .secondary

    var body: some View {
        let cut = splits ? Self.cut(text) : text.endIndex
        let unit = text[cut...].trimmingCharacters(in: .whitespaces)
        HStack(alignment: .firstTextBaseline, spacing: size * 0.1) {
            Text(verbatim: String(text[..<cut]).trimmingCharacters(in: .whitespaces))
                .font(.system(size: size, weight: weight, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .contentTransition(.numericText())
            if !unit.isEmpty {
                Text(verbatim: unit)
                    .font(.system(size: size * Theme.unitRatio, weight: .medium, design: .rounded))
                    .foregroundStyle(unitColor)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    static func cut(_ text: String) -> String.Index {
        // Skip a leading sign or space, then keep digits and separators.
        var index = text.startIndex
        while index < text.endIndex, text[index] == " " || text[index] == "+" || text[index] == "-" { index = text.index(after: index) }
        return text[index...].firstIndex { !($0.isNumber || $0 == "." || $0 == "," || $0 == "\u{202F}") } ?? text.endIndex
    }
}

extension MovementMode {
    var color: Color {
        switch self {
        case .walking: .green
        case .running: .orange
        case .cycling: .teal
        case .automotive: .blue
        case .subway: .indigo
        case .train: .mint
        case .boat: .cyan
        case .flying: .purple
        case .unknown: .gray
        }
    }
}

/// A rounded, grouped card in the style of Health and Fitness summaries.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: .card)
    }
}

struct SectionHeader: View {
    let title: LocalizedStringKey
    var trailing: LocalizedStringKey?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.bold())
            Spacer()
            if let trailing {
                Text(trailing).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
    }
}

/// Metrics in one card, two to a row, divided by hairlines rather than boxed one by one.
/// One column at accessibility text sizes.
struct MetricGrid<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group(subviews: content) { subviews in
            let columns = typeSize.isAccessibilitySize ? 1 : 2
            let items = Array(subviews)
            let rows = stride(from: 0, to: items.count, by: columns).map { Array(items[$0..<min($0 + columns, items.count)]) }
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { row in
                    if row > 0 { Divider().padding(.horizontal, 16) }
                    HStack(spacing: 0) {
                        ForEach(rows[row].indices, id: \.self) { column in
                            if column > 0 { Divider().padding(.vertical, 14) }
                            rows[row][column].frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if rows[row].count < columns {
                            Divider().padding(.vertical, 14)
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .background(.background.secondary, in: .card)
        }
    }
}

struct MetricTile: View {
    let title: LocalizedStringKey
    let value: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// Round category badge used for places on lists and maps.
struct PlaceIcon: View {
    let category: PlaceCategory
    var isLandmark = false
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: isLandmark ? "star.fill" : category.symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill((isLandmark ? Color.yellow : category.tint).gradient))
    }
}

/// Small pulsing dot for "recording now".
struct PulsingDot: View {
    var color: Color = Theme.recording
    @State private var animate = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .background(
                Circle()
                    .fill(color.opacity(0.4))
                    .scaleEffect(animate ? 2.6 : 1)
                    .opacity(animate ? 0 : 1)
            )
            .onAppear {
                // With Reduce Motion the dot stays still; its colour alone says it's recording.
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { animate = true }
            }
    }
}

/// A figure over its name on a detail page, straight on the page or in a card. "13.6公里/时"
/// is its number large and its unit small beside it, so several sit side by side; a time
/// ("1小时7分钟") stays whole.
struct DetailFigure: View {
    let text: String
    var splits = true
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Figure(text: text, size: 22, splits: splits)
            Text(verbatim: label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A place marked on a dark map, in the timeline's own terms: its kind's symbol in its colour
/// on a dark disc, or a bead of the route's light where the kind isn't known.
struct PlaceMark: View {
    let category: PlaceCategory
    var isLandmark = false
    var size: CGFloat = 30

    var body: some View {
        if isLandmark || category != .other {
            let tint = isLandmark ? Color.yellow : category.tint
            Image(systemName: isLandmark ? "star.fill" : category.symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.black.opacity(0.62)))
                .overlay(Circle().strokeBorder(tint.opacity(0.55), lineWidth: 1))
                .background(Circle().fill(tint.opacity(0.18)).frame(width: size * 1.7, height: size * 1.7))
        } else {
            Circle().fill(TrackMap.light)
                .frame(width: size * 0.37, height: size * 0.37)
                .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1.5))
                .background(Circle().fill(TrackMap.light.opacity(0.26)).frame(width: size, height: size))
                .background(Circle().fill(TrackMap.light.opacity(0.1)).frame(width: size * 1.8, height: size * 1.8))
        }
    }
}
