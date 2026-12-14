import SwiftUI

extension View {
    /// A tab's title written in the bar itself, on the same line as the buttons at the right,
    /// so it doesn't take a line of its own above the page.
    func tabTitle(_ title: LocalizedStringKey) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            // A solid bar, so the page scrolling up never shows through the title.
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                // The bar's own centred title stays empty.
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                ToolbarItem(placement: .topBarLeading) {
                    Text(title)
                        .font(.system(size: 28, weight: .bold))
                        .fixedSize()
                        .accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundVisibility(.hidden)
            }
    }
}

extension View {
    /// For an inner page that writes its own name large on the page: the bar stays empty at
    /// the top, and once that name has scrolled up under the bar, it fades into the bar on a
    /// solid black ground.
    /// `ground` is the bar's colour once it shows: black on a page, the sheet's grey in a sheet.
    func scrolledTitle(_ title: String, after: CGFloat, ground: Color = .black) -> some View {
        modifier(ScrolledTitle(title: title, after: after, ground: ground))
    }
}

private struct ScrolledTitle: ViewModifier {
    let title: String
    let after: CGFloat
    let ground: Color
    @State private var named = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > after } action: { _, past in
                named = past
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(ground, for: .navigationBar)
            .toolbarBackground(named ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(verbatim: title)
                        .font(.headline)
                        .lineLimit(1)
                        .opacity(named ? 1 : 0)
                        .animation(Theme.quick, value: named)
                        .accessibilityHidden(!named)
                }
            }
    }
}

extension View {
    /// For an inner page whose maps or pictures scroll up under the bar: the bar stays clear at
    /// the top and turns solid black once something runs behind its title.
    func solidBarWhenScrolled() -> some View {
        toolbarBackground(Color.black, for: .navigationBar)
    }
}

extension View {
    /// The same for a page in a sheet: the bar takes the sheet's own grey once the page scrolls
    /// up under it, so no row shows through the title.
    func solidSheetBarWhenScrolled() -> some View {
        toolbarBackground(Color(.systemBackground), for: .navigationBar)
    }
}
