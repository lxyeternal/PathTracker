import SwiftUI
import UIKit

// MARK: - Leather

/// The pebbled grain of a leather cover: small rounded cells pressed into the hide, each
/// catching a little light on its upper side, with fine creases between them. Drawn once as a
/// seamless tile and repeated.
struct LeatherGrain: View {
    /// Cells shrink with the cover, so a small cover doesn't look coarse.
    var compact = false

    var body: some View {
        Image(uiImage: compact ? Self.smallTile : Self.tile)
            .resizable(resizingMode: .tile)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    nonisolated private static let tile = makeTile(side: 120, cell: 2.6)
    nonisolated private static let smallTile = makeTile(side: 60, cell: 1.3)

    /// Draws both in the background, ahead of the first cover on screen.
    nonisolated static func prepare() { _ = (tile, smallTile) }

    nonisolated private static func makeTile(side: CGFloat, cell: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { renderer in
            let context = renderer.cgContext
            var random = SeededRandom(1987)
            let count = Int((side / cell) * (side / cell))
            let space = CGColorSpaceCreateDeviceRGB()
            let light = CGGradient(colorsSpace: space, colors: [UIColor(white: 1, alpha: 0.055).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray,
                                   locations: [0, 1])!
            for _ in 0..<count {
                let center = CGPoint(x: random.unit() * side, y: random.unit() * side)
                let w = cell * (0.75 + random.unit() * 0.6), h = cell * (0.65 + random.unit() * 0.55)
                let angle = random.unit() * .pi
                // Drawn again across each edge it crosses, so the tile repeats without a seam.
                for dx in [-side, 0, side] {
                    for dy in [-side, 0, side] {
                        let c = CGPoint(x: center.x + dx, y: center.y + dy)
                        guard c.x > -cell * 2, c.x < side + cell * 2, c.y > -cell * 2, c.y < side + cell * 2 else { continue }
                        context.saveGState()
                        context.translateBy(x: c.x, y: c.y)
                        context.rotate(by: angle)
                        let rect = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
                        let cellPath = CGPath(roundedRect: rect, cornerWidth: w * 0.45, cornerHeight: h * 0.45, transform: nil)
                        // The crease round the cell.
                        context.addPath(cellPath)
                        context.setStrokeColor(UIColor(white: 0, alpha: 0.16).cgColor)
                        context.setLineWidth(0.3)
                        context.strokePath()
                        // Light caught on the cell's crown, up and to the left.
                        context.addPath(cellPath)
                        context.clip()
                        context.rotate(by: -angle)
                        let crown = CGPoint(x: -w * 0.18, y: -h * 0.22)
                        context.drawRadialGradient(light, startCenter: crown, startRadius: 0, endCenter: crown, endRadius: max(w, h) * 0.6, options: [])
                        context.restoreGState()
                    }
                }
            }
            // A dust of finer pores over the cells.
            for _ in 0..<Int(side * side / 14) {
                let point = CGPoint(x: random.unit() * side, y: random.unit() * side)
                let r = 0.18 + random.unit() * 0.22
                context.setFillColor(UIColor(white: random.unit() > 0.55 ? 1 : 0, alpha: 0.05).cgColor)
                context.fillEllipse(in: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2))
            }
        }
    }
}

// MARK: - Foil

/// The soft light a foil throws back: a broad, quiet band that slides as the phone tilts and
/// rests across the middle when it doesn't.
struct FoilSheen: View {
    /// -1…1 each way; zero when the phone is still or motion is reduced.
    let tilt: CGPoint

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .white.opacity(0.22), location: 0.38),
                                   .init(color: .white.opacity(0.42), location: 0.5), .init(color: .white.opacity(0.22), location: 0.62),
                                   .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: size.width * 0.7, height: size.height * 2.4)
                .rotationEffect(.degrees(24 + tilt.y * 8))
                .position(x: size.width * (0.42 + tilt.x * 0.55), y: size.height * 0.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Guilloché

/// The engraved security print of a passport page: the theme's field of fine lines, a lace
/// rosette in the middle and an arc of rings rising from one corner. Low contrast, drawn
/// once per size and kept, so turning a page never redraws it.
struct GuillochePrint: View {
    let theme: PassportTheme

    var body: some View {
        GeometryReader { proxy in
            if let image = Self.image(theme: theme, size: proxy.size) {
                Image(uiImage: image).resizable()
            } else {
                theme.paper
            }
        }
        .accessibilityHidden(true)
    }

    @MainActor private static var cache: [String: UIImage] = [:]

    @MainActor
    static func image(theme: PassportTheme, size: CGSize) -> UIImage? {
        let width = size.width.rounded(), height = size.height.rounded()
        guard width >= 8, height >= 8 else { return nil }
        let key = "\(theme.rawValue)-\(Int(width))x\(Int(height))"
        if let known = cache[key] { return known }
        let renderer = ImageRenderer(content: Canvas { context, size in
            draw(theme: theme, in: &context, size: size)
        }.frame(width: width, height: height))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage else { return nil }
        if cache.count > 12 { cache.removeAll() }
        cache[key] = image
        return image
    }

    static func draw(theme: PassportTheme, in context: inout GraphicsContext, size: CGSize) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(theme.paper))
        // The paper's tooth: the faintest mottling, so the page isn't a flat colour.
        var random = SeededRandom(77)
        for _ in 0..<Int(size.width * size.height / 260) {
            let r = 6 + random.unit() * 18
            let point = CGPoint(x: random.unit() * size.width, y: random.unit() * size.height)
            context.fill(Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
                         with: .color((random.unit() > 0.5 ? Color.white : theme.guilloche).opacity(0.05)))
        }
        StampPaper.drawPattern(theme.pattern, in: &context, size: size, ink: theme.guilloche, strength: 0.28)

        let ink = GraphicsContext.Shading.color(theme.guilloche.opacity(0.42))
        let fine = GraphicsContext.Shading.color(theme.guilloche.opacity(0.3))
        let unit = size.width / 300

        // The lace rosette: many rings, each rippled a little out of step with the last, so
        // they weave into one another.
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.54)
        if theme.pattern != .rosette {
            lace(in: &context, center: center, radius: 44 * unit, depth: 12 * unit, petals: 12, strands: 9, shading: ink, width: 0.35)
        }
        lace(in: &context, center: center, radius: 76 * unit, depth: 6 * unit, petals: 28, strands: 6, shading: fine, width: 0.3)

        // A sweep of rings out of the lower left corner, half off the page.
        let corner = CGPoint(x: -18 * unit, y: size.height + 16 * unit)
        for index in 0..<16 {
            let r = (58 + CGFloat(index) * 4.2) * unit
            var path = Path()
            for step in 0...160 {
                let a = -CGFloat.pi / 2 + CGFloat(step) / 160 * (CGFloat.pi / 2)
                let rr = r + 1.6 * unit * sin(a * 26 + CGFloat(index) * 0.9)
                let point = CGPoint(x: corner.x + rr * cos(a), y: corner.y + rr * sin(a))
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: fine, lineWidth: 0.3)
        }
    }

    /// Rings of radius `radius` rippled by `depth`, `strands` of them out of phase.
    private static func lace(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat, depth: CGFloat,
                             petals: CGFloat, strands: Int, shading: GraphicsContext.Shading, width: CGFloat) {
        let steps = 420
        for strand in 0..<strands {
            let phase = CGFloat(strand) / CGFloat(strands) * 2 * .pi
            var path = Path()
            for step in 0...steps {
                let a = CGFloat(step) / CGFloat(steps) * 2 * .pi
                let r = radius + depth * sin(petals * a + phase) * (0.85 + 0.15 * cos(a * 3))
                let point = CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
            context.stroke(path, with: shading, lineWidth: width)
        }
    }
}

// MARK: - Page turn

/// The shade a leaf throws on the page beneath as it lifts over the spine: darkest at the
/// fold, reaching a little past the leaf's free edge, gone when the leaf lies flat.
struct FoldShadow: View {
    /// The leaf's angle, 0 lying flat to 90 on edge.
    let angle: Double

    var body: some View {
        GeometryReader { proxy in
            let lift = sin(angle * .pi / 180)
            let reach = max(0.001, min(1, cos(angle * .pi / 180) + 0.22 * lift))
            let edge = max(0.0, min(0.999, cos(angle * .pi / 180) / reach))
            // Fades with the leaf as it stands on edge.
            let strength = 0.3 * lift * (angle > 80 ? (90 - angle) / 10 : 1)
            LinearGradient(stops: [.init(color: .black.opacity(strength), location: 0),
                                   .init(color: .black.opacity(strength * 0.7), location: edge),
                                   .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: proxy.size.height * reach)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The shade on a lifting leaf itself, gathered along the fold where it bends.
struct FoldCurl: View {
    let angle: Double

    var body: some View {
        let lift = sin(angle * .pi / 180)
        LinearGradient(stops: [.init(color: .black.opacity(0.30 * lift), location: 0),
                               .init(color: .black.opacity(0.08 * lift), location: 0.3),
                               .init(color: .clear, location: 0.55)],
                       startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
