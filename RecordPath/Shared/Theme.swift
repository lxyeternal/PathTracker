import SwiftUI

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
            .background(.background.secondary, in: .rect(cornerRadius: 14, style: .continuous))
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
            .background(.background.secondary, in: .rect(cornerRadius: 14, style: .continuous))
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
    var color: Color = .green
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
        let cut = splits ? (text.firstIndex { !($0.isNumber || $0 == "." || $0 == ",") } ?? text.endIndex) : text.endIndex
        let unit = text[cut...].trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: String(text[..<cut]))
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                if !unit.isEmpty {
                    Text(verbatim: unit).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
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
