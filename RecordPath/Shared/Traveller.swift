import MapKit
import SwiftUI
import simd

/// Who or what goes along the route while it is played back, standing on the map with the light it
/// leaves behind it: a person walking or running, one on a bicycle, a car, a metro train, a train, a
/// boat or an aeroplane.
struct Traveller: UIViewRepresentable {
    let replay: RouteReplay
    let map: MapProxy

    func makeUIView(context: Context) -> TravellerView {
        updateUIView(replay.traveller, context: context)
        return replay.traveller
    }

    func updateUIView(_ view: TravellerView, context: Context) { view.map = map }

    /// No larger than its figure's feet: the map hides the names under whatever stands on it.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TravellerView, context: Context) -> CGSize? { TravellerView.foot }
}

/// Put in a new pose at every step of the replay without going round by way of SwiftUI. The present
/// leg's line is drawn here and not by the map, which shows a line some time after it is given one:
/// a traveller always stands at the very end of its light.
final class TravellerView: UIView {
    static let foot = CGSize(width: 40, height: 40)

    /// What stands here; made in the background, and nothing shows until it is.
    var stage: TravellerStage? {
        didSet {
            picture.device = stage?.device
            paint()
        }
    }
    var map: MapProxy?

    private let picture = CAMetalLayer()
    private let light = LightStroke.full.map { _ in CAShapeLayer() }
    private let pool = CAGradientLayer(), beam = CALayer()
    /// How the figure stands, and from how far to the side it is seen.
    private var pose = TravellerPose(presence: 0), tilt = TravellerStage.tilt

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.foot))
        isUserInteractionEnabled = false
        for line in light {
            line.fillColor = nil
            line.lineCap = .round
            line.lineJoin = .round
            layer.addSublayer(line)
        }
        // The lamplight it carries along, thinning out so that no rim shows where it ends.
        let places = (0...12).map { Double($0) / 12 }
        pool.type = .radial
        pool.colors = places.map { UIColor(red: 1, green: 0.74, blue: 0.34, alpha: 0.24 * pow(1 - $0 * $0, 2.5)).cgColor }
        pool.locations = places.map { $0 as NSNumber }
        pool.startPoint = CGPoint(x: 0.5, y: 0.5)
        pool.endPoint = CGPoint(x: 1, y: 1)
        pool.bounds = CGRect(x: 0, y: 0, width: 92, height: 92)
        layer.addSublayer(pool)
        beam.contents = Self.cone
        beam.bounds = CGRect(x: 0, y: 0, width: 60, height: 70)
        layer.addSublayer(beam)

        let scale = traitCollection.displayScale
        picture.pixelFormat = TravellerStage.format
        picture.isOpaque = false
        picture.presentsWithTransaction = true
        picture.bounds = CGRect(x: 0, y: 0, width: TravellerStage.side, height: TravellerStage.side)
        picture.contentsScale = scale
        picture.drawableSize = CGSize(width: TravellerStage.side * scale, height: TravellerStage.side * scale)
        picture.isHidden = true
        layer.addSublayer(picture)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize { Self.foot }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for part in light + [pool, beam, picture] { part.position = CGPoint(x: bounds.midX, y: bounds.midY) }
        CATransaction.commit()
    }

    /// How the map lies on the screen about a place: what a step on it is, in points.
    private struct Lay {
        var east: SIMD2<Double>, south: SIMD2<Double>
        func callAsFunction(_ step: SIMD2<Double>) -> SIMD2<Double> { east * step.x + south * step.y }
    }

    /// Measured on the map itself, which may be turned, leant or pulled about by the user, and put
    /// right for where it is about to be seen from.
    private func lay(at place: SIMD2<Double>, seen: MapCamera?, from view: MapCamera?) -> Lay {
        let distance = view?.distance ?? seen?.distance ?? 1_500
        let unit = ReplayPlan.lens * ReplayPlan.metres(at: place.y) / distance, reach = 60 / unit
        func point(_ east: Double, _ south: Double) -> SIMD2<Double>? {
            map?.convert(CLLocationCoordinate2D(sheet: place + SIMD2(east, south)), to: .global).map { SIMD2($0.x, $0.y) }
        }
        guard let seen, let here = point(0, 0), let east = point(reach, 0), let south = point(0, reach) else {
            return Lay(east: SIMD2(unit, 0), south: SIMD2(0, unit))
        }
        let nearer = seen.distance / distance / reach
        return Lay(east: (east - here) * nearer, south: (south - here) * nearer)
    }

    /// - Parameters:
    ///   - stir: 1 on the move, 0 standing still.
    ///   - seen: where the map was last seen from.
    ///   - view: where it will be, going along; nil when the user has it.
    ///   - traced: how much of the leg the map draws itself.
    ///   - handed: steps since the map was given the whole of it to draw.
    func show(_ moment: ReplayPlan.Moment, of plan: ReplayPlan, stir: Double, seen: MapCamera?, from view: MapCamera?, tracedTo traced: Int, handed: Int) {
        let leg = plan.legs[moment.leg], lay = lay(at: moment.place, seen: seen, from: view)
        let north = moment.facing * .pi / 180, ahead = lay(SIMD2(sin(north), -cos(north)))
        let (path, behind) = Self.path(leg.way, from: traced, to: moment.reach, at: moment.place, isThere: !moment.rests, lay)
        pose = TravellerPose(mode: leg.mode, heading: atan2(ahead.x, -ahead.y) * 180 / .pi, phase: moment.phase, gait: moment.gait * stir,
                             bank: moment.bank * stir, presence: moment.presence, trail: leg.mode.runsOnRails ? behind : [])
        tilt = max(TravellerStage.tilt, view?.pitch ?? seen?.pitch ?? 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (line, stroke) in zip(light, leg.inferred ? LightStroke.fine : LightStroke.full) {
            line.path = path
            line.lineWidth = stroke.width
            line.strokeColor = UIColor(TrackMap.light).withAlphaComponent(stroke.strength).cgColor
            // The map shows a line two steps after being given it. Soft light would be twice as bright drawn by
            // both and goes that instant; its core looks no different, and stays a little in case the map is late.
            line.isHidden = handed >= (line === light.last ? 5 : 2)
        }
        pool.opacity = Float(moment.presence)
        beam.opacity = leg.mode.hasLamps ? Float(moment.presence) : 0
        beam.anchorPoint = CGPoint(x: 0.5, y: 1 + (leg.mode == .automotive ? 15.0 : 6) / 70)
        beam.setAffineTransform(CGAffineTransform(rotationAngle: pose.heading * .pi / 180))
        paint()
        CATransaction.commit()
    }

    /// Back on the map after being out of sight, it is painted anew.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        paint()
    }

    private func paint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.isHidden = stage == nil || pose.presence < 0.02
        // Faded as one picture: part by part, the seats would show through the doors.
        picture.opacity = Float(min(max(pose.presence, 0), 1))
        if let stage, !picture.isHidden, window != nil {
            stage.show(pose, tilt: tilt)
            stage.draw(on: picture)
        }
        CATransaction.commit()
    }

    /// The leg's line as far as the traveller has come, from where the traveller stands: as much of
    /// it as can be on the screen, and the last of it point by point, nearest first.
    private static func path(_ way: [SIMD2<Double>], from first: Int, to reach: Double, at place: SIMD2<Double>, isThere: Bool,
                             _ lay: Lay) -> (CGPath, [SIMD2<Double>]) {
        let path = CGMutablePath(), whole = min(Int(reach), way.count - 1)
        guard first <= whole else { return (path, []) }
        func isNear(_ p: SIMD2<Double>) -> Bool { abs(p.x) < 520 && abs(p.y) < 1_020 }
        var last = lay(way[first] - place), isOpen = false
        func go(to p: SIMD2<Double>) {
            if isNear(p) || isNear(last) {
                if !isOpen { path.move(to: CGPoint(x: last.x, y: last.y)) }
                path.addLine(to: CGPoint(x: p.x, y: p.y))
                isOpen = true
            } else {
                isOpen = false
            }
            last = p
        }
        if first < whole {
            for i in (first + 1)...whole {
                let p = lay(way[i] - place)
                if simd_distance_squared(p, last) > 9 { go(to: p) }
            }
        }
        // Between two legs the place it stands at may have left the line.
        go(to: isThere ? .zero : lay(way[whole] - place))
        var behind = [SIMD2<Double>.zero], i = whole
        while i >= 0, simd_length_squared(behind[behind.count - 1]) < 170 * 170 {
            let p = lay(way[i] - place)
            if simd_distance_squared(p, behind[behind.count - 1]) > 4 { behind.append(p) }
            i -= 1
        }
        return (path, behind)
    }

    /// Two lamps' light on the road ahead, spreading and thinning out.
    private static let cone: CGImage? = {
        let side = 128
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for x in 0..<side {
            for y in 0..<side {
                let ahead = Double(y) / Double(side - 1), out = Double(x) / Double(side - 1) * 2 - 1
                let across = max(0, 1 - pow(abs(out) / (0.2 + 0.72 * ahead), 2)), along = pow(1 - ahead, 2.2) * min(1, ahead * 14)
                context.setFillColor(CGColor(srgbRed: 1, green: 0.92, blue: 0.72, alpha: 0.4 * across * across * along))
                context.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return context.makeImage()
    }()
}
