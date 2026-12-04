import SwiftUI

/// The one surface every card under "你的故事" is set on, so the portrait, the road, the firsts
/// and the footprints shared with friends read as pages of the same book: night ink with a
/// light of the card's own colour in one corner, a small spaced label saying which page this
/// is, and white type whatever the phone's appearance.
struct StoryCard<Content: View>: View {
    let label: String
    let tint: Color
    /// Shows that the card opens a page of its own.
    var opens = true
    @ViewBuilder var content: Content

    static var corner: CGFloat { 16 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                StoryLabel(text: label)
                Spacer(minLength: 8)
                if opens {
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.4))
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                Color(red: 0.035, green: 0.045, blue: 0.085)
                tint.opacity(0.07)
                RadialGradient(colors: [tint.opacity(0.34), tint.opacity(0)], center: .topTrailing, startRadius: 0, endRadius: 300)
            }
        }
        .clipShape(.rect(cornerRadius: Self.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Self.corner, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }
}

/// The small spaced line at the top of a story card.
struct StoryLabel: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.caption.weight(.semibold))
            .tracking(2)
            .foregroundStyle(.white.opacity(0.7))
            .lineLimit(1)
    }
}

/// One page of "你的故事" as a tile. Every tile is the same size, on the same night and lit
/// by the same light, so six different stories sit together as one set: a picture or a figure
/// above, what it is called and one line about it below.
struct StoryTile<Art: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var art: Art

    static var night: Color { Color(red: 0.045, green: 0.055, blue: 0.1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            art.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            Text(verbatim: title)
                .font(.system(.headline, design: .serif, weight: .bold))
                .foregroundStyle(.white)
                // English names run long: two lines before anything is cut.
                .lineLimit(2).minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: detail)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.top, 3)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 172)
        .background {
            ZStack {
                Self.night
                RadialGradient(colors: [TrackMap.light.opacity(0.16), TrackMap.light.opacity(0)], center: .topLeading, startRadius: 0, endRadius: 220)
            }
        }
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .contentShape(.rect(cornerRadius: 16, style: .continuous))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}
