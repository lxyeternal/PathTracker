import SwiftUI
import Photos

/// A place's photos as laid on a page: one shown large; two or three side by side in
/// different sizes, their tops staggered; more, a little pile with how many are underneath.
struct PhotoSpread<Tile: View>: View {
    let count: Int
    @ViewBuilder let tile: (Int, CGSize) -> Tile
    let open: (Int) -> Void

    static var gap: CGFloat { 8 }
    static var corner: CGFloat { 12 }

    var body: some View {
        Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxWidth: count > 3 ? 280 : .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    switch count {
                    case 1: photo(0, CGRect(x: 0, y: 0, width: width, height: width * 3 / 4))
                    case 2, 3: ForEach(Self.row(count: count, width: width).indices, id: \.self) { index in
                        photo(index, Self.row(count: count, width: width)[index])
                    }
                    default: pile(width: width)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Width over height of the whole spread.
    private var ratio: CGFloat {
        switch count {
        case 1: return 4 / 3
        case 2, 3: return 1000 / (Self.row(count: count, width: 1000).map(\.maxY).max() ?? 750)
        default: return 280 / (280 * Self.pileFront * 3 / 4 + Self.pileLift * 2)
        }
    }

    /// Two: a square one and a smaller square, their bottoms level. Three: a tall one, a
    /// square and a narrow one, stepping down the row. Neither taller than one photo at 4:3.
    static func row(count: Int, width: CGFloat) -> [CGRect] {
        if count == 2 {
            let available = width - gap
            let a = CGSize(width: available * 0.56, height: available * 0.56)
            let b = CGSize(width: available * 0.44, height: available * 0.44)
            return [CGRect(origin: .zero, size: a),
                    CGRect(x: a.width + gap, y: a.height - b.height, width: b.width, height: b.height)]
        }
        let available = width - gap * 2
        let a = CGSize(width: available * 0.42, height: available * 0.42 * 5 / 4)
        let b = CGSize(width: available * 0.32, height: available * 0.32)
        let c = CGSize(width: available * 0.26, height: available * 0.26 * 4 / 3)
        return [CGRect(origin: .zero, size: a),
                CGRect(x: a.width + gap, y: a.height * 0.12, width: b.width, height: b.height),
                CGRect(x: a.width + b.width + gap * 2, y: a.height - c.height, width: c.width, height: c.height)]
    }

    private func photo(_ index: Int, _ frame: CGRect) -> some View {
        Button { open(index) } label: {
            tile(index, frame.size)
                .frame(width: frame.width, height: frame.height)
                .clipShape(.rect(cornerRadius: Self.corner, style: .continuous))
                .contentShape(.rect(cornerRadius: Self.corner, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .offset(x: frame.minX, y: frame.minY)
    }

    /// The front photo's share of the width; the ones under it peek out at an angle.
    static var pileFront: CGFloat { 0.78 }
    static var pileLift: CGFloat { 10 }

    private func pile(width: CGFloat) -> some View {
        let size = CGSize(width: width * Self.pileFront, height: width * Self.pileFront * 3 / 4)
        let under: [(angle: Double, x: CGFloat, y: CGFloat)] = [(5, width * 0.15, Self.pileLift * 0.4), (-4, width * 0.08, Self.pileLift * 1.6)]
        return Button { open(0) } label: {
            ZStack(alignment: .topLeading) {
                ForEach(Array(under.prefix(min(count, 3) - 1).enumerated().reversed()), id: \.offset) { order, placement in
                    tile(order + 1, size)
                        .frame(width: size.width, height: size.height)
                        .clipShape(.rect(cornerRadius: Self.corner, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Self.corner, style: .continuous).strokeBorder(Color(.systemBackground), lineWidth: 2.5))
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                        .rotationEffect(.degrees(placement.angle))
                        .offset(x: placement.x, y: placement.y)
                }
                tile(0, size)
                    .frame(width: size.width, height: size.height)
                    .clipShape(.rect(cornerRadius: Self.corner, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Self.corner, style: .continuous).strokeBorder(Color(.systemBackground), lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
                    .overlay(alignment: .bottomTrailing) {
                        Text(verbatim: "+\(count - 1)")
                            .font(.footnote.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(.black.opacity(0.45)))
                            .padding(8)
                    }
                    .offset(y: Self.pileLift)
            }
            .frame(width: width, alignment: .topLeading)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(Text("\(count) 张照片"))
    }
}

/// A library photo filling the frame it's given, loaded at that size.
struct AssetFill: View {
    let asset: PHAsset
    let size: CGSize
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        Color.secondary.opacity(0.15)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .task(id: "\(asset.localIdentifier)|\(Int(size.width))x\(Int(size.height))") {
                guard size.width > 0, size.height > 0 else { return }
                for await next in AssetLoader.images(for: asset, size: CGSize(width: size.width * scale, height: size.height * scale)) {
                    image = next
                }
            }
            .accessibilityLabel("照片")
    }
}
