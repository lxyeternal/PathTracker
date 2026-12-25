import SwiftUI

/// One picture that can be shared, with the short name it goes by when there's a choice.
struct ShareImage: Identifiable {
    let id: String
    var title: String = ""
    let image: UIImage
}

/// The app's one way of sharing a picture: the cards side by side on the night, the ones
/// picked marked, and one button that shares them together.
struct ShareCardsPicker: View {
    let cards: [ShareImage]
    /// How tall the cards are shown.
    var height: CGFloat = 470
    var note: LocalizedStringKey?

    @State private var current: String?
    @State private var picked: [String] = []

    private var choosing: Bool { cards.count > 1 }
    private var chosen: [ShareImage] {
        guard choosing else { return cards }
        return cards.filter { picked.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 18) {
            if choosing { scroller } else if let card = cards.first {
                // One card: no scrolling, just the card, centred.
                cardView(card)
                    .frame(maxWidth: .infinity, maxHeight: height)
                    .padding(.horizontal, 36)
                    .frame(height: height)
            }

            if choosing { names }

            ShareLink(items: chosen.map { Image(uiImage: $0.image) }) { image in
                SharePreview(chosen.first?.title ?? AppInfo.name, image: image)
            } label: {
                Label(chosen.count > 1 ? "分享 \(chosen.count) 张" : "分享", systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(.white.opacity(chosen.isEmpty ? 0.35 : 1), in: .capsule)
            }
            .disabled(chosen.isEmpty)
            .padding(.horizontal, 40)
            .animation(Theme.quick, value: chosen.count)

            if let note {
                Label(note, systemImage: "eye.slash")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .onAppear {
            if current == nil { current = cards.first?.id }
            if picked.isEmpty, let first = cards.first { picked = [first.id] }
        }
        .sensoryFeedback(.selection, trigger: picked)
    }

    private var scroller: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 14) {
                ForEach(cards) { card in
                    cardView(card)
                        .containerRelativeFrame(.horizontal) { width, _ in min(width - 72, height * aspect(card)) }
                        .id(card.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $current)
        .contentMargins(.horizontal, choosing ? 36 : 0, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollDisabled(!choosing)
        .scrollClipDisabled()
        .frame(height: height)
    }

    private func aspect(_ card: ShareImage) -> CGFloat {
        card.image.size.width / max(card.image.size.height, 1)
    }

    private func cardView(_ card: ShareImage) -> some View {
        let on = picked.contains(card.id)
        return Image(uiImage: card.image)
            .resizable()
            .scaledToFit()
            .clipShape(.card)
            .overlay {
                if choosing {
                    RoundedRectangle.card
                        .strokeBorder(.white.opacity(on ? 0.85 : 0), lineWidth: 1.5)
                }
            }
            // The mark hangs off the corner, so it never sits on the card's own words.
            .overlay(alignment: .topTrailing) {
                if choosing {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(on ? .black : .white.opacity(0.8), on ? .white : .black.opacity(0.35))
                        .background(Circle().fill(on ? .white : .black.opacity(0.35)).padding(2))
                        .offset(x: 9, y: -9)
                }
            }
            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
            .scaleEffect(current == card.id || !choosing ? 1 : 0.94)
            .animation(Theme.quick, value: current)
            .contentShape(.rect)
            .onTapGesture { toggle(card) }
            .accessibilityAddTraits(choosing ? (on ? [.isButton, .isSelected] : .isButton) : [])
            .accessibilityLabel(card.title)
    }

    /// The cards' names, the one in view lit; tapping one brings it over.
    private var names: some View {
        // More names than fit slide along, the one in view kept on screen.
        ViewThatFits(in: .horizontal) {
            nameRow
            ScrollViewReader { reader in
                ScrollView(.horizontal) { nameRow.padding(.horizontal, 24) }
                    .scrollIndicators(.hidden)
                    .onChange(of: current) { _, id in withAnimation(Theme.quick) { reader.scrollTo(id, anchor: .center) } }
            }
        }
    }

    private var nameRow: some View {
        HStack(spacing: 6) {
            ForEach(cards) { card in
                Button {
                    withAnimation(Theme.quick) { current = card.id }
                } label: {
                    HStack(spacing: 4) {
                        if picked.contains(card.id) { Image(systemName: "checkmark").font(.caption2.weight(.heavy)) }
                        Text(card.title)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(current == card.id ? .black : .white.opacity(0.75))
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(current == card.id ? .white : .white.opacity(0.12), in: .capsule)
                }
                .buttonStyle(.plain)
                .id(card.id as String?)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .animation(Theme.quick, value: current)
    }

    private func toggle(_ card: ShareImage) {
        guard choosing else { return }
        withAnimation(Theme.quick) {
            if let index = picked.firstIndex(of: card.id) {
                picked.remove(at: index)
            } else {
                picked.append(card.id)
                current = card.id
            }
        }
    }
}

/// The picker on its own page, opened from a share button anywhere in the app.
struct ShareCardsSheet: View {
    let cards: [ShareImage]
    var note: LocalizedStringKey?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            LinearGradient(colors: [FootprintNight.deep, FootprintNight.sky, .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text("分享").font(.headline)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 34, height: 34)
                            .background(.white.opacity(0.15), in: .circle)
                    }
                    .accessibilityLabel("关闭")
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                Spacer(minLength: 12)
                ShareCardsPicker(cards: cards, height: cards.count > 1 ? 480 : 540, note: note)
                Spacer(minLength: 24)
            }
            .foregroundStyle(.white)
            .tint(.white)
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationBackground(.black)
    }
}

extension View {
    /// Opens the share page for these pictures while `cards` isn't empty.
    func shareCards(_ cards: Binding<[ShareImage]>, note: LocalizedStringKey? = nil) -> some View {
        sheet(isPresented: Binding(get: { !cards.wrappedValue.isEmpty }, set: { if !$0 { cards.wrappedValue = [] } })) {
            ShareCardsSheet(cards: cards.wrappedValue, note: note)
        }
    }
}

/// The share button for a picture that's ready: it opens the share page instead of the
/// system's list straight away, so you see what goes out.
struct ShareImageButton<Label: View>: View {
    let card: () -> ShareImage?
    var note: LocalizedStringKey?
    @ViewBuilder let label: Label
    @State private var showing: [ShareImage] = []

    var body: some View {
        Button {
            if let card = card() { showing = [card] }
        } label: { label }
        .shareCards($showing, note: note)
    }
}
