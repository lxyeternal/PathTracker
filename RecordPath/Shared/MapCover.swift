import MapKit
import SwiftUI

/// Some of the ground, pictured beforehand: for where the map has nothing to show yet when it gets there.
struct Backdrop {
    let image: CGImage
    /// What is on it, in points of the map, and how many of its own points one of those takes up.
    let rect: MKMapRect
    let scale: Double

    /// - Parameter scale: how many points of the picture a point of the map takes up.
    static func of(_ rect: MKMapRect, scale: Double, style: MapStyleChoice, detail: CGFloat = 1) async -> Backdrop? {
        let options = MKMapSnapshotter.Options(), rect = rect.intersection(.world)
        // The maker's mark stands along its lower edge, and goes: the map under it bears the same.
        let mark = 26.0, whole = MKMapRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + mark / scale)
        options.mapRect = whole
        options.size = CGSize(width: whole.width * scale, height: whole.height * scale)
        options.preferredConfiguration = style.configuration
        options.traitCollection = UITraitCollection { $0.userInterfaceStyle = .dark; $0.displayScale = detail }
        guard rect.width > 0, let picture = try? await MKMapSnapshotter(options: options).start(), let drawn = picture.image.cgImage else { return nil }
        // At times it is finer than asked for.
        let fine = Double(drawn.width) / options.size.width
        guard let image = drawn.cropping(to: CGRect(x: 0, y: 0, width: Double(drawn.width), height: Double(drawn.height) - mark * fine)) else { return nil }
        // Where two places came out on it says what it really shows.
        let a = MKMapPoint(x: rect.midX, y: rect.minY + rect.height / 4), b = MKMapPoint(x: rect.midX, y: rect.minY + rect.height * 3 / 4)
        let (here, there) = (picture.point(for: a.coordinate), picture.point(for: b.coordinate)), found = (there.y - here.y) / (b.y - a.y)
        guard found > 0, !isBare({ picture.image.draw(in: $0) }) else { return nil }
        return Backdrop(image: image, rect: MKMapRect(x: a.x - here.x / found, y: a.y - here.y / found, width: options.size.width / found, height: (options.size.height - mark) / found), scale: found)
    }

    /// Whether pieces of the ground are missing from what that draws: there it is an even grey, lighter among
    /// pictures from space than on the plain map.
    static func isBare(_ draw: (CGRect) -> Void) -> Bool {
        let (width, height) = (24, 48)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            UIGraphicsPushContext(context)
            draw(CGRect(x: 0, y: 0, width: width, height: height))
            UIGraphicsPopContext()
        }
        let grey = stride(from: 0, to: pixels.count, by: 4).map { i in
            [(43, 45, 47), (81, 81, 81)].contains { abs(Int(pixels[i]) - $0) < 4 && abs(Int(pixels[i + 1]) - $1) < 4 && abs(Int(pixels[i + 2]) - $2) < 4 }
        }
        // A grey roof is no gap: next to it there is something else.
        let bare = grey.indices.count { i in grey[i] && i % width < width - 1 && i + width < grey.count && grey[i + 1] && grey[i + width] }
        return bare > width * height / 60
    }
}

extension MapCamera {
    /// How many points of the screen a point of the map takes up, seen from there on a map of that size: from
    /// top to bottom that takes in 30 degrees.
    func scale(on map: CGSize) -> Double { Self.lens(map) * ReplayPlan.metres(at: MKMapPoint(centerCoordinate).y) / distance }

    /// How many points of the screen a metre takes up, times how many metres off it is seen from.
    static func lens(_ map: CGSize) -> Double { map.height > 0 ? map.height / (2 * tan(.pi / 12)) : ReplayPlan.lens }

    /// What of the map is in view from there, with what it looks at in that place of it.
    func view(on map: CGSize, middle: CGPoint) -> MKMapRect {
        let scale = scale(on: map), here = MKMapPoint(centerCoordinate)
        return MKMapRect(x: here.x - middle.x / scale, y: here.y - middle.y / scale, width: map.width / scale, height: map.height / scale)
    }
}

/// The light on the way that is behind, in points of the map: the lines recorded and those only made out.
struct ReplayLight {
    let full: CGPath, fine: CGPath

    /// No finer than shows where so many points of the map are one of the screen.
    init(_ lines: some Sequence<(line: [MKMapPoint], inferred: Bool)>, within: Double) {
        let full = CGMutablePath(), fine = CGMutablePath()
        for (line, inferred) in lines {
            let points = ReplayPlan.thinned(line.map { SIMD2($0.x, $0.y) }, within: within)
            (inferred ? fine : full).addLines(between: points.map { CGPoint(x: $0.x, y: $0.y) })
        }
        (self.full, self.fine) = (full, fine)
    }
}

/// Lays pictures over the map it sits behind, or on its ground under whoever goes along there, while
/// that map changes.
final class MapCover: UIView {
    static let melting = 0.24
    /// Of all of it.
    private var picture: UIView?
    /// Of the ground alone, laid over it, and the last of it that was whole, not laid yet.
    private var (ground, spare): (Ground?, Ground?)
    private struct Ground {
        let picture: UIView
        /// Where it was seen from, and when.
        let camera: MapCamera
        let taken = CACurrentMediaTime()
        /// Laid, until when it stays whole.
        var until = 0.0
    }
    /// What stands in for the ground, how much of it shows, and when that was last put in place.
    private var stand: StandIn?
    private var (strength, placed) = (0.0, 0.0)
    /// Whether the map is behind with its pieces, and when to look again.
    private var (isLate, due) = (false, 0.0)
    private weak var found: MKMapView?

    var isLaid: Bool { picture != nil }
    /// Whether pictures stand in for pieces the map has yet to get.
    var isFilling: Bool { isLate && stand != nil }

    private var map: MKMapView? {
        if found?.window == nil { found = window == nil ? nil : nearbyMap }
        return found
    }
    /// How large the map is, bars and all.
    var size: CGSize { map?.bounds.size ?? .zero }

    /// Whether there is a map to be covered, and it is.
    func lay() -> Bool {
        picture?.removeFromSuperview()
        picture = map?.snapshotView(afterScreenUpdates: false)
        guard let picture else { return false }
        picture.isUserInteractionEnabled = false
        map?.addSubview(picture)
        return true
    }

    /// Whether the map has a piece for everywhere it shows.
    var isMapWhole: Bool {
        guard let below = map?.subviews.first?.subviews.first else { return true }
        return !Backdrop.isBare { below.drawHierarchy(in: $0, afterScreenUpdates: false) }
    }

    /// Keeps the ground as it is now, seen from there, till the map has got the next.
    func hold(seenFrom camera: MapCamera) {
        spare = taken(seenFrom: camera)
        laySpare()
    }

    private func taken(seenFrom camera: MapCamera) -> Ground? {
        map?.subviews.first?.subviews.first?.snapshotView(afterScreenUpdates: false).map { Ground(picture: $0, camera: camera) }
    }

    private func laySpare() {
        ground?.picture.removeFromSuperview()
        (ground, spare) = (spare, nil)
        guard stand == nil, let picture = ground?.picture, let content = map?.subviews.first, let below = content.subviews.first else { ground = nil; return }
        ground?.until = CACurrentMediaTime() + 0.35
        picture.isUserInteractionEnabled = false
        content.insertSubview(picture, aboveSubview: below)
    }

    /// Moves the ground it keeps as the map moves, which puts what it looks at in that place of the window.
    func move(to camera: MapCamera, middle: CGPoint) {
        guard let ground, let content = ground.picture.superview else { return }
        let picture = ground.picture, from = ground.camera, gone = max(0, (CACurrentMediaTime() - ground.until) / 0.25)
        guard gone < 1 else { picture.removeFromSuperview(); self.ground = nil; return }
        let a = MKMapPoint(from.centerCoordinate), b = MKMapPoint(camera.centerCoordinate), scale = camera.scale(on: size)
        let turn = (from.heading - camera.heading) * .pi / 180, north = camera.heading * .pi / 180
        let grown = from.distance / camera.distance
        let way = CGPoint(x: (a.x - b.x) * scale, y: (a.y - b.y) * scale).applying(CGAffineTransform(rotationAngle: -north))
        let centre = content.convert(middle, from: nil), off = CGPoint(x: picture.bounds.midX - centre.x, y: picture.bounds.midY - centre.y)
        let shape = CGAffineTransform(scaleX: grown, y: grown).rotated(by: turn), moved = off.applying(shape)
        UIView.performWithoutAnimation {
            picture.transform = shape.concatenating(CGAffineTransform(translationX: moved.x - off.x + way.x, y: moved.y - off.y + way.y))
            picture.alpha = 1 - gone
        }
    }

    /// To call at each step: the map may be late with its pieces, or lose those it has the first time anywhere, and
    /// show bare ground. Then a picture made beforehand takes its place that has all that is in view, with the light
    /// on it, or else the ground as it last was.
    /// - Parameters:
    ///   - shown: from where the screen shows the map now.
    ///   - camera: from where it will next, which puts what it looks at in that place of the window.
    ///   - far: whether that is from so far up that the map is coarse while it rushes. The picture shows then too.
    ///   - often: whether the map is getting other pieces about now, and is to be watched closely.
    func mend(with backdrops: [Backdrop], light: @autoclosure () -> ReplayLight, shown: MapCamera, camera: MapCamera, middle: CGPoint, far: Bool, often: Bool) {
        guard let content = map?.subviews.first, let below = content.subviews.first else { return }
        let now = CACurrentMediaTime(), dt = min(now - placed, 0.1), looks = now >= due
        placed = now
        if looks {
            isLate = !isMapWhole
            // To look takes a moment too: no more than a sixth of the time goes on that, or a twentieth.
            due = now + (often ? 6 : 20) * (CACurrentMediaTime() - now)
        }
        // Nearly half a scale a second, in the two steps between them.
        let rushes = far && abs(log(camera.distance / shown.distance)) > 0.01
        strength = isLate ? 1 : rushes ? min(1, strength + dt / 0.12) : max(0, strength - dt / 0.25)

        let scale = camera.scale(on: size), here = MKMapPoint(camera.centerCoordinate), centre = content.convert(middle, from: nil)
        // All that is in view, but for the last bit along its edges. Beyond the top of the world the map doesn't go.
        let view = camera.view(on: size, middle: centre).insetBy(dx: 8 / scale, dy: 8 / scale)
        if strength > 0, let backdrop = backdrops.filter({ $0.rect.contains(view) && scale < 6 * $0.scale }).max(by: { $0.scale < $1.scale }) {
            let stand = stand ?? StandIn()
            if self.stand == nil {
                content.insertSubview(stand, aboveSubview: ground?.picture ?? below)
                self.stand = stand
            }
            stand.frame = content.bounds
            stand.alpha = strength
            stand.show(backdrop, light(), at: CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: centre.x - here.x * scale, ty: centre.y - here.y * scale))
            spare = nil
            return
        }
        stand?.removeFromSuperview()
        stand = nil
        if isLate {
            if let ground { self.ground?.until = min(max(ground.until, now + 0.1), ground.taken + 2) } else if now - (spare?.taken ?? 0) < 0.6 { laySpare() }
        } else if looks, ground == nil, now - (spare?.taken ?? 0) > 0.2 {
            spare = taken(seenFrom: shown)
        }
    }

    func melt() {
        let pictures = [picture, ground?.picture, stand].compactMap(\.self)
        (picture, ground, spare, stand) = (nil, nil, nil, nil)
        (strength, isLate, due) = (0, false, 0)
        // Not before the map is where it should be, a few frames after it is told.
        UIView.animate(withDuration: Self.melting - 0.06, delay: 0.06) { pictures.forEach { $0.alpha = 0 } } completion: { _ in pictures.forEach { $0.removeFromSuperview() } }
    }

    /// Pictures of the ground, each melting into the next, and the light on it.
    private final class StandIn: UIView {
        private let image = CALayer(), former = CALayer()
        private let full = LightStroke.full.map { ($0, CAShapeLayer()) }, fine = LightStroke.fine.map { ($0, CAShapeLayer()) }
        private var (latest, before): (Backdrop?, Backdrop?)
        private var since = 0.0

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            clipsToBounds = true
            layer.addSublayer(image)
            layer.addSublayer(former)
            for (stroke, line) in full + fine {
                line.fillColor = nil
                line.lineCap = .round
                line.lineJoin = .round
                line.strokeColor = UIColor(TrackMap.light).withAlphaComponent(stroke.strength).cgColor
                layer.addSublayer(line)
            }
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        /// - Parameter transform: from the points of the map to those of this view.
        func show(_ picture: Backdrop, _ light: ReplayLight, at transform: CGAffineTransform) {
            var transform = transform
            func place(_ rect: MKMapRect) -> CGRect { CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height).applying(transform) }
            let (lines, thin) = (light.full.copy(using: &transform), light.fine.copy(using: &transform)), now = CACurrentMediaTime()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if latest?.image !== picture.image {
                (before, latest, since) = (latest, picture, now)
                (former.contents, image.contents) = (before?.image, picture.image)
            }
            image.frame = place(picture.rect)
            if let before { former.frame = place(before.rect) }
            former.opacity = Float(max(0, 1 - (now - since) / 0.12))
            for (strokes, path) in [(full, lines), (fine, thin)] {
                for (stroke, line) in strokes { (line.path, line.lineWidth) = (path, stroke.width) }
            }
            CATransaction.commit()
        }
    }
}
