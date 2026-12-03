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
