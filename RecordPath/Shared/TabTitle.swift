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
