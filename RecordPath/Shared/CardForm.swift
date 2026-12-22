import SwiftUI

/// A page of settings or details drawn with the app's own cards rather than the system's
/// grouped list, whose groups are rounded far more than everything else here and can't be
/// told otherwise. Sections stack down a scrolling page; each is a card of rows parted by
/// hairlines. The pieces take what `Form`, `Section` and `LabeledContent` take, so a page
/// reads the same as it would with those.
struct CardForm<Content: View>: View {
    /// Whether the rows carry icons, so the hairlines between them start past the icon column.
    var iconRows = false
    /// For a long page of rows that keep nothing of their own: its sections are built as they
    /// come into view, so it opens at once.
    var isLazy = false
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            Group {
                if isLazy {
                    LazyVStack(alignment: .leading, spacing: 24) { content }
                } else {
                    VStack(alignment: .leading, spacing: 24) { content }
                }
            }
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
        .labelStyle(CardLabelStyle())
        .buttonStyle(CardRowButtonStyle())
        .environment(\.cardDividerInset, iconRows ? CardLabelStyle.textInset : 16)
    }
}

extension EnvironmentValues {
    @Entry var cardDividerInset: CGFloat = 16
    @Entry var cardRowIsDestructive = false
    /// For cards of hundreds of rows: each is built as it comes into view.
    @Entry var cardRowsAreLazy = false
}

extension ContainerValues {
    /// A row's own padding inside its card, in place of the usual: none at all for a map.
    @Entry var cardRowInsets: EdgeInsets?
    /// The row sits straight on the page, with no card behind its section.
    @Entry var cardSectionIsClear = false
}

extension View {
    func cardRowInsets(_ insets: EdgeInsets) -> some View { containerValue(\.cardRowInsets, insets) }
    func cardSectionClear() -> some View { containerValue(\.cardSectionIsClear, true) }
}

/// One card of rows, with a quiet title above and an explanation below.
struct CardSection<Content: View, Header: View, Footer: View>: View {
    /// How far in the hairlines between rows start; the page's own choice when nil.
    let inset: CGFloat?
    let content: Content
    let header: Header
    let footer: Footer
    @Environment(\.cardDividerInset) private var pageInset
    @Environment(\.cardRowsAreLazy) private var isLazy

    init(inset: CGFloat?, rows: Content, above: Header, below: Footer) {
        (self.inset, content, header, footer) = (inset, rows, above, below)
    }

    static var corner: CGFloat { 14 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group(subviews: content) { subviews in
                if !subviews.isEmpty {
                    let clear = subviews.contains { $0.containerValues.cardSectionIsClear }
                    Group {
                        if isLazy { LazyVStack(spacing: 0) { rows(subviews, clear: clear) } } else { VStack(spacing: 0) { rows(subviews, clear: clear) } }
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(clear ? 0 : 1))
                    .clipShape(.rect(cornerRadius: Self.corner, style: .continuous))
                }
            }
            footer
                .font(.footnote).foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func rows(_ subviews: SubviewsCollection, clear: Bool) -> some View {
        ForEach(Array(subviews.enumerated()), id: \.element.id) { index, row in
            if index > 0, !clear { Divider().padding(.leading, inset ?? pageInset) }
            let insets = row.containerValues.cardRowInsets
            row
                .padding(insets ?? EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 16))
                .frame(maxWidth: .infinity, minHeight: insets == nil ? 46 : nil, alignment: .leading)
        }
    }
}

extension CardSection {
    init(inset: CGFloat? = nil, @ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.init(inset: inset, rows: content(), above: header(), below: footer())
    }
}

extension CardSection where Header == EmptyView {
    init(inset: CGFloat? = nil, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(inset: inset, rows: content(), above: EmptyView(), below: footer())
    }
}

extension CardSection where Footer == EmptyView {
    init(inset: CGFloat? = nil, @ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(inset: inset, rows: content(), above: header(), below: EmptyView())
    }
}

extension CardSection where Header == EmptyView, Footer == EmptyView {
    init(inset: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.init(inset: inset, rows: content(), above: EmptyView(), below: EmptyView())
    }
}

extension CardSection where Header == Text, Footer == EmptyView {
    init(_ title: LocalizedStringKey, inset: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.init(inset: inset, rows: content(), above: Text(title), below: EmptyView())
    }

    init(header: LocalizedStringKey, inset: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.init(inset: inset, rows: content(), above: Text(header), below: EmptyView())
    }
}

extension CardSection where Header == Text {
    init(header: LocalizedStringKey, inset: CGFloat? = nil, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(inset: inset, rows: content(), above: Text(header), below: footer())
    }
}

/// Icons in a column of their own, so the words of every row start on one line.
struct CardLabelStyle: LabelStyle {
    static let iconWidth: CGFloat = 28
    static let gap: CGFloat = 12
    /// Where a row's words start, from the card's edge.
    static var textInset: CGFloat { 16 + iconWidth + gap }

    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.cardRowIsDestructive) private var destructive

        var body: some View {
            HStack(spacing: CardLabelStyle.gap) {
                configuration.icon
                    .font(.body.weight(.medium))
                    // The app's colour, except on a row that deletes: its icon is red with its words.
                    .foregroundStyle(destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                    .frame(width: CardLabelStyle.iconWidth)
                configuration.title
                    .multilineTextAlignment(.leading)
            }
        }
    }
}

/// A row that does something: the whole width takes the tap, and it dims under the finger.
struct CardRowButtonStyle: ButtonStyle {
    /// In the app's colour, as a row that acts is; a row that only opens a page keeps its own.
    var tinted = true

    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, tinted: tinted) }

    private struct Row: View {
        let configuration: Configuration
        let tinted: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(.red) : tinted ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary))
                .environment(\.cardRowIsDestructive, configuration.role == .destructive)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.5 : 1)
        }
    }
}

/// A name on the left and what it is set to on the right.
struct CardValueRow<Label: View, Value: View>: View {
    @ViewBuilder var label: Label
    @ViewBuilder var value: Value

    var body: some View {
        HStack(spacing: 12) {
            label
            Spacer(minLength: 8)
            value.foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}

extension CardValueRow {
    /// As `LabeledContent` is written: what it is set to first, its name after.
    init(@ViewBuilder _ value: () -> Value, @ViewBuilder label: () -> Label) {
        self.init(label: label, value: value)
    }
}

extension CardValueRow where Label == Text {
    init(_ title: LocalizedStringKey, @ViewBuilder value: () -> Value) {
        self.init(label: { Text(title) }, value: value)
    }
}

extension CardValueRow where Label == Text, Value == Text {
    init(_ title: LocalizedStringKey, value: String) {
        self.init(label: { Text(title) }, value: { Text(verbatim: value) })
    }
}

/// A choice among a few, opened as a menu from the value on the right.
struct CardPickerRow<Selection: Hashable, Label: View, Options: View>: View {
    @Binding var selection: Selection
    @ViewBuilder var options: Options
    @ViewBuilder var label: Label

    var body: some View {
        HStack(spacing: 12) {
            label
            Spacer(minLength: 8)
            Picker(selection: $selection) { options } label: { EmptyView() }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(.secondary)
                // The menu's own padding would push the value in from the card's edge.
                .padding(.trailing, -10)
        }
    }
}

extension CardPickerRow where Label == Text {
    init(_ title: LocalizedStringKey, selection: Binding<Selection>, @ViewBuilder options: () -> Options) {
        self.init(selection: selection, options: options, label: { Text(title) })
    }
}

/// A row that opens another page, with the arrow a list would give it.
extension CardLinkRow where Label == Text {
    init(_ title: LocalizedStringKey, @ViewBuilder destination: () -> Destination) {
        self.init(destination: destination, label: { Text(title) })
    }
}

struct CardLinkRow<Destination: View, Label: View>: View {
    @ViewBuilder var destination: Destination
    @ViewBuilder var label: Label

    var body: some View {
        NavigationLink {
            destination
        } label: {
            HStack(spacing: 12) {
                label
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(CardRowButtonStyle(tinted: false))
    }
}

/// A row that opens the page for a value, where the page is declared by its stack.
struct CardValueLink<Value: Hashable, Label: View>: View {
    let value: Value
    @ViewBuilder var label: Label

    var body: some View {
        NavigationLink(value: value) {
            HStack(spacing: 12) {
                label
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(CardRowButtonStyle(tinted: false))
    }
}
