import SceneKit
import simd

/// How a figure stands at one moment.
struct TravellerPose: Equatable {
    var mode: MovementMode = .unknown
    /// The way it goes, in degrees clockwise from straight up on the screen.
    var heading = 0.0
    /// Strides taken, turns of the pedals or of the wheels, counted by the ground covered.
    var phase = 0.0
    /// How briskly it goes, from standing still (0) to full stride (1).
    var gait = 1.0
    /// Into a bend: −1 hard to the left, 1 hard to the right.
    var bank = 0.0
    /// Coming on and going off, 0…1.
    var presence = 1.0
    /// The way behind it, for a train to bend along: points on the screen from where it is, nearest first.
    var trail: [SIMD2<Double>] = []
}

/// One of the travellers, able to be put into any pose.
protocol TravellerFigure: AnyObject {
    var node: SCNNode { get }
    func take(_ pose: TravellerPose)
}

private func radians(_ degrees: Float) -> Float { degrees * .pi / 180 }

/// How far through its present turn a count of turns is, 0…1.
private func part(_ turns: Double) -> Float { Float(turns - turns.rounded(.down)) }

/// A bump once in every turn, at `at` and about `wide` across.
private func bump(_ turn: Float, _ at: Float, _ wide: Float) -> Float {
    let away = (turn - at).remainder(dividingBy: 1) / wide
    return exp(-away * away)
}

// MARK: On foot

/// Somebody out walking with a pack on their back, or running. The legs move as legs do, joint by
/// joint, and the body rides as high as the foot on the ground holds it, so no step floats or sinks.
final class PersonFigure: TravellerFigure {
    let node = SCNNode()
    private let running: Bool
    private let body: SCNNode
    private var thighs: [SCNNode] = [], shins: [SCNNode] = [], feet: [SCNNode] = []
    private var upperArms: [SCNNode] = [], forearms: [SCNNode] = [], hands: [SCNNode] = []
    private static let thigh: Float = 12, shin: Float = 11.4, sole: Float = 2.5

    init(running: Bool) {
        self.running = running
        body = Self.trunk(running: running).node
        node.addChildNode(body)
        let sleeve: Stuff = running ? .ivory : .amber, leg: Stuff = running ? .amber : .ivory, bare: Stuff = running ? .skin : leg
        for _ in 0..<2 {
            thighs.append(node.limb(.limb(Self.thigh, 3.5, 2.8), leg))
            shins.append(node.limb(.limb(Self.shin, 2.7, 1.9), bare))
            feet.append(node.limb(Self.shoe, .deep))
            upperArms.append(node.limb(.limb(8, 2.5, 2.1), sleeve))
            forearms.append(node.limb(.limb(7, 2.0, 1.6), running ? .skin : sleeve))
            hands.append(node.limb(.ball(2), .skin))
        }
    }

    /// Everything above the hips, measured from them.
    private static func trunk(running: Bool) -> Model {
        var model = Model()
        model.add(.block(10.4, 7.5, 7.8, square: 3), running ? .amber : .ivory, at: SIMD3(0, 0.6, 0))
        model.add(.block(12, 18, 8, square: 3.2, taper: 0.13), running ? .ivory : .amber, at: SIMD3(0, 9, 0))
        model.add(.limb(4, 2.1, 2.2), .skin, at: SIMD3(0, 20.5, 0))
        var head = Model()
        head.add(.block(10.8, 11.6, 11.2, square: 2.15), .skin)
        // A cap, its peak to the front.
        head.add(.dome(11.8, 12, 12.2, reach: 0.53), running ? .ivory : .amber, at: SIMD3(0, 0.6, 0.1))
        head.add(.block(8.8, 1.2, 7.6, square: 2.6), running ? .amber : .deep, at: SIMD3(0, 1.3, -5.9), turned: turn(x: -7))
        if !running { model.add(pack) }
        model.add(head, at: SIMD3(0, 24.4, -0.4))
        return model
    }

    private static var pack: Model {
        var model = Model()
        model.add(.block(10, 13, 6, square: 4), .deep, at: SIMD3(0, 10.4, 6.2))
        model.add(.block(7.2, 5.4, 2.6, square: 4), .amber, at: SIMD3(0, 7.6, 9.1))
        model.add(.block(10.4, 3.2, 6.6, square: 3.4), .amber, at: SIMD3(0, 16, 6.1))
        model.add(.rod(SIMD3(-4.7, 18.8, 6.4), SIMD3(4.7, 18.8, 6.4), 2), .ivory)
        for side in [Float(-1), 1] {
            model.add(.rod(SIMD3(side * 3.9, 17.6, 1.5), SIMD3(side * 3.7, 15.6, -4.1), 0.8), .deep)
            model.add(.rod(SIMD3(side * 3.7, 15.6, -4.1), SIMD3(side * 4.4, 6, -4), 0.8), .deep)
        }
        return model
    }

    /// A shoe, its ankle at the joint and its toe forward; higher at the heel than at the toe.
    private static let shoe = Solid.skin(14, 22) { v, u in
        let down = (0.5 - v) * .pi, round = -u * 2 * .pi
        let y = Solid.power(sin(down), 0.7), ring = Solid.power(cos(down), 0.5)
        let z = 4.5 * ring * Solid.power(sin(round), 0.8)
        return SIMD3(2.5 * ring * cos(round), -sole + 1.5 + (y > 0 ? (1.9 + 0.12 * z) * y : 1.5 * y), z - 1.7)
    }

    func take(_ pose: TravellerPose) {
        let g = Float(pose.gait), p = part(pose.phase)
        var lowest: Float = 0
        var joints: [(hip: SIMD3<Float>, knee: SIMD3<Float>, ankle: SIMD3<Float>, pitch: Float)] = []
        for leg in 0..<2 {
            let t = leg == 0 ? p : p + 0.5
            let (hip, knee, ankle) = bend(t, g)
            // The hips turn a little with the leg that leads.
            let joint = SIMD3<Float>(leg == 0 ? 3 : -3, 0, -g * 1.3 * cos(2 * .pi * t))
            let k = joint + Self.thigh * SIMD3(0, -cos(hip), -sin(hip))
            let a = k + Self.shin * SIMD3(0, -cos(hip - knee), -sin(hip - knee))
            let pitch = hip - knee + ankle
            // Heel and toe: whichever is lower stands on the ground.
            for tip in [Float(2.4), -5.8] { lowest = min(lowest, a.y - Self.sole * cos(pitch) - tip * sin(pitch)) }
            joints.append((joint, k, a, pitch))
        }
        var height = -lowest
        // A runner leaves the ground between one foot and the other.
        if running { height = max(height, 25 + g * 1.9 * cos(4 * .pi * (p - 0.42))) }
        let up = SIMD3<Float>(0, height, 0)
        for (leg, joint) in joints.enumerated() {
            thighs[leg].span(joint.hip + up, joint.knee + up)
            shins[leg].span(joint.knee + up, joint.ankle + up)
            feet[leg].simdPosition = joint.ankle + up
            feet[leg].simdOrientation = simd_quatf(angle: joint.pitch, axis: SIMD3(1, 0, 0))
        }
        body.simdPosition = up
        body.simdOrientation = turn(x: -(running ? 11 : 4) * g) * turn(z: 2.4 * g * sin(2 * .pi * p) - 8 * Float(pose.bank)) * turn(y: (running ? 9 : 6) * g * cos(2 * .pi * p))
        for arm in 0..<2 {
            // An arm goes forward with the other side's leg.
            let t = arm == 0 ? p + 0.5 : p, side: Float = arm == 0 ? 1 : -1, wave = cos(2 * .pi * t)
            let swing = radians(running ? (4 + 40 * wave) * g : 3 + 27 * wave * g)
            let fold = radians(running ? 20 + (68 + 14 * wave) * g : 12 + (12 + 12 * wave) * g)
            let shoulder = body.simdConvertPosition(SIMD3(side * 7.6, 15.6, 0), to: node)
            let elbow = shoulder + 8 * simd_normalize(SIMD3(side * (running ? 0.22 : 0.13), -cos(swing), -sin(swing)))
            let wrist = elbow + 7 * simd_normalize(SIMD3(running ? -side * 0.25 : 0, -cos(swing + fold), -sin(swing + fold)))
            upperArms[arm].span(shoulder, elbow)
            forearms[arm].span(elbow, wrist)
            hands[arm].simdPosition = wrist + 1.4 * simd_normalize(wrist - elbow)
        }
    }

    /// Hip, knee and ankle through one stride, beginning as the heel comes down.
    private func bend(_ turns: Float, _ g: Float) -> (Float, Float, Float) {
        let t = turns - turns.rounded(.down)
        guard running else {
            return (radians((9 + 24 * cos(2 * .pi * (t + 0.02))) * g),
                    radians(3 + (4 + 14 * bump(t, 0.14, 0.08) + 58 * bump(t, 0.72, 0.115)) * g),
                    radians(3 + (8 * bump(t, 0.42, 0.1) - 21 * bump(t, 0.6, 0.07) + 12 * bump(t, 0.78, 0.1)) * g))
        }
        return (radians((20 + 34 * cos(2 * .pi * (t - 0.88))) * g),
                radians(3 + (11 + 26 * bump(t, 0.15, 0.09) + 92 * bump(t, 0.66, 0.14)) * g),
                radians(3 + (14 * bump(t, 0.18, 0.1) - 28 * bump(t, 0.4, 0.09)) * g))
    }
}

// MARK: By bicycle

final class CyclistFigure: TravellerFigure {
    let node = SCNNode()
    private let machine = SCNNode()
    private var wheels: [SCNNode] = [], thighs: [SCNNode] = [], shins: [SCNNode] = [], feet: [SCNNode] = []
    private let cranks: SCNNode
    private static let hip = SIMD3<Float>(0, 26.2, 5.6), crank = SIMD3<Float>(0, 8.4, 1.4)
    private static let back = SIMD3<Float>(0, 8.4, 13), front = SIMD3<Float>(0, 8.4, -14)
    private static let throwLength: Float = 4.2, thigh: Float = 12, shin: Float = 12

    init() {
        node.addChildNode(machine)
        var wheel = Model()
        wheel.add(.ring(7.5, 0.95), .ink)
        wheel.add(.ring(6.5, 0.45), .ivory)
        wheel.add(.ball(1.1), .ivory)
        for spoke in 0..<6 {
            let a = Float(spoke) * .pi / 3
            wheel.add(.rod(.zero, SIMD3(0, 6.4 * cos(a), 6.4 * sin(a)), 0.2), .ivory)
        }
        for hub in [Self.back, Self.front] {
            let round = wheel.node
            round.simdPosition = hub
            wheels.append(round)
            machine.addChildNode(round)
        }
        machine.addChildNode(Self.frameAndRider.node)
        var pedals = Model()
        pedals.add(.ring(2.5, 0.4), .deep, at: SIMD3(1.5, 0, 0))
        for side in [Float(1), -1] { pedals.add(.rod(SIMD3(side * 1.6, 0, 0), SIMD3(side * 1.9, -side * Self.throwLength, 0), 0.55), .stone) }
        cranks = pedals.node
        cranks.simdPosition = Self.crank
        machine.addChildNode(cranks)
        for _ in 0..<2 {
            thighs.append(machine.limb(.limb(Self.thigh, 3.4, 2.7), .ink))
            shins.append(machine.limb(.limb(Self.shin, 2.5, 1.7), .skin))
            feet.append(machine.limb(.block(4, 3.2, 8.4, square: 2.8), .deep))
        }
    }

    private static var frameAndRider: Model {
        var model = Model()
        let seat = SIMD3<Float>(0, 22, 6.2), post = SIMD3<Float>(0, 20, 5.6), head = SIMD3<Float>(0, 20.4, -10.4), bars = SIMD3<Float>(0, 23.4, -9.6)
        for (a, b, r) in [(crank, seat, Float(0.9)), (crank, head, 1), (post, head, 0.9), (crank, back, 0.65), (post, back, 0.6), (head, front, 0.8), (head, bars, 0.8)] {
            model.add(.rod(a, b, r), .ivory)
        }
        model.add(.rod(SIMD3(-5.6, 24, -9.8), SIMD3(5.6, 24, -9.8), 0.75), .ink)
        model.add(.block(4.4, 2, 8.4, square: 2.6), .ink, at: SIMD3(0, 22.9, 6.6))
        model.add(.ball(1.1), .lamp, at: SIMD3(0, 21.8, -12))
        // The rider, bent to the bars.
        let neck = SIMD3<Float>(0, 38.6, -3.6), spine = simd_quatf(from: SIMD3(0, 1, 0), to: simd_normalize(neck - hip))
        model.add(.block(9.6, 7, 8, square: 2.8), .ink, at: hip + SIMD3(0, -0.4, 0.4))
        model.add(.block(11.2, 18.5, 7.8, square: 3, taper: 0.12), .amber, at: (hip + neck) / 2 + SIMD3(0, 0, 0.4), turned: spine)
        model.add(.rod(neck, neck + SIMD3(0, 3, -1.6), 2), .skin)
        let face = neck + SIMD3<Float>(0, 6.6, -3)
        model.add(.block(10, 10.6, 10.4, square: 2.15), .skin, at: face)
        model.add(.dome(11.6, 12.6, 14.2, reach: 0.52), .ivory, at: face + SIMD3(0, 0.9, 0.3), turned: turn(x: -10))
        for x in [Float(-2.2), 0, 2.2] {
            model.add(.block(1.2, 1.4, 10.6 - abs(x) * 1.4, square: 2.4), .ink, at: face + SIMD3(x, 6.75 - abs(x) * 0.27, 0.6), turned: turn(x: -10))
        }
        for side in [Float(-1), 1] {
            let shoulder = SIMD3<Float>(side * 6.4, 37, -2.8), grip = SIMD3<Float>(side * 5.6, 24.8, -9.4)
            let elbow = (shoulder + grip) / 2 + SIMD3(side * 2.2, -0.6, 1.8)
            model.add(.rod(shoulder, elbow, 2.4, 2), .amber)
            model.add(.rod(elbow, grip, 1.8, 1.5), .skin)
            model.add(.ball(1.9), .skin, at: grip)
        }
        return model
    }

    func take(_ pose: TravellerPose) {
        let round = part(pose.phase) * 2 * .pi
        // Forward is −z: the top of a wheel, and of the pedals' round, goes that way.
        cranks.simdOrientation = simd_quatf(angle: -round, axis: SIMD3(1, 0, 0))
        for wheel in wheels { wheel.simdOrientation = simd_quatf(angle: -part(pose.phase * 2.6) * 2 * .pi, axis: SIMD3(1, 0, 0)) }
        for leg in 0..<2 {
            let side: Float = leg == 0 ? 1 : -1, a = round + (leg == 0 ? 0 : .pi)
            let pedal = Self.crank + SIMD3(side * 3.4, -Self.throwLength * cos(a), Self.throwLength * sin(a))
            let hip = Self.hip + SIMD3(side * 3, 0, 0), reach = pedal + SIMD3(0, 3.2, 1.9) - hip
            let length = min(simd_length(reach), Self.thigh + Self.shin - 0.05), way = simd_normalize(reach)
            // The knee points forward of the line from hip to ankle.
            let along = (length * length + Self.thigh * Self.thigh - Self.shin * Self.shin) / (2 * length)
            let off = sqrt(max(0, Self.thigh * Self.thigh - along * along)), ahead = simd_normalize(SIMD3(0, way.z, -way.y))
            let knee = hip + way * along + (ahead.z < 0 ? ahead : -ahead) * off
            thighs[leg].span(hip, knee)
            shins[leg].span(knee, hip + way * length)
            feet[leg].simdPosition = pedal + SIMD3(0, 1.4, -0.6)
            feet[leg].simdOrientation = turn(x: -12 + 14 * sin(a))
        }
        machine.simdOrientation = turn(z: -20 * Float(pose.bank) + 1.6 * sin(round))
    }
}

// MARK: By car

final class CarFigure: TravellerFigure {
    let node = SCNNode()
    private let shell: SCNNode
    private var wheels: [SCNNode] = []

    init() {
        shell = Self.bodywork.node
        node.addChildNode(shell)
        var wheel = Model()
        wheel.add(.wheel(4.3, 3.6), .ink)
        wheel.add(.wheel(2.5, 3.9), .ivory)
        for z in [Float(-14), 14] {
            for side in [Float(-1), 1] {
                let round = wheel.node
                round.simdPosition = SIMD3(side * 9.3, 4.3, z)
                wheels.append(round)
                node.addChildNode(round)
            }
        }
    }

    private static var bodywork: Model {
        var model = Model()
        let lower = Loft([(-23, 8.2, 3, 8.2), (-19, 9.7, 2.6, 9.2), (-11, 10.4, 2.4, 10.4), (-5, 10.6, 2.4, 11), (6, 10.6, 2.4, 11.2), (15, 10.4, 2.4, 11.2), (20, 9.9, 2.8, 10.8), (23, 8.8, 3.6, 10)],
                         square: 3.6, nose: 5, tail: 4, blunt: 2.6)
        let cabin = Loft([(-11, 8, 6, 9.8), (-6, 8.6, 6, 13), (-1.5, 9, 6, 16), (5, 9.1, 6, 16.9), (11.5, 9, 6, 16.1), (17, 8.5, 6, 12.8), (20.5, 8, 6, 10)], square: 3, nose: 1, tail: 1)
        model.add(lower.body(), .amber)
        model.add(cabin.body(), .amber)
        // Windscreen, rear window, and two windows a side with a pillar between.
        model.add(cabin.roof(-9.2 ... -2.4, -0.84...0.84, lift: 0.2, corner: 4), .glass)
        model.add(cabin.roof(13.2...19, -0.8...0.8, lift: 0.2, corner: 4), .glass)
        model.add(.block(9.4, 1.7, 2, square: 4), .ink, at: SIMD3(0, 5, -22.7))
        for right in [true, false] {
            let side: Float = right ? 1 : -1
            model.add(cabin.side(-5 ... 3.6, 0.08...0.74, right: right, lift: 0.2, corner: 4), .glass)
            model.add(cabin.side(4.8...13, 0.08...0.74, right: right, lift: 0.2, corner: 4), .glass)
            model.add(.block(4.4, 1.9, 3.4, square: 3), .lamp, at: SIMD3(side * 6.2, 7, -21.3), turned: turn(y: side * -24))
            model.add(.block(5, 1.7, 2.6, square: 3), .rear, at: SIMD3(side * 6, 8.4, 21.9), turned: turn(y: side * 16))
            model.add(.block(3.6, 2.4, 2.4, square: 2.6), .amber, at: SIMD3(side * 11.2, 12, -4.4))
            model.add(lower.side(-9...9, -0.95 ... -0.6, right: right, lift: 0.14), .ink)
        }
        return model
    }

    func take(_ pose: TravellerPose) {
        for wheel in wheels { wheel.simdOrientation = simd_quatf(angle: -part(pose.phase) * 2 * .pi, axis: SIMD3(1, 0, 0)) }
        // The body leans out of the bend, as a car's does.
        shell.simdOrientation = turn(z: 5 * Float(pose.bank))
    }
}

// MARK: By rail

/// A metro train or a long-distance one: carriages that each ride the line on their own two
/// bogies, so the train bends where the line does.
final class TrainFigure: TravellerFigure {
    let node = SCNNode()
    private var cars: [(node: SCNNode, length: Float)] = []
    private var bellows: [SCNNode] = []
    private static let gap: Float = 2.6

    init(metro: Bool) {
        let lengths: [Float] = metro ? [32, 30, 32] : [41, 31, 32]
        var fold = Model()
        for z in [Float(-1.5), 0, 1.5] { fold.add(.block(metro ? 13 : 12, metro ? 13 : 12, 1.6, square: 6), .ink, at: SIMD3(0, 9.4, z)) }
        for (index, length) in lengths.enumerated() {
            let first = index == 0, last = index == lengths.count - 1
            let car = (metro ? Self.metroCar(length, first: first, last: last) : Self.expressCar(length, first: first, last: last, wired: index == 1)).node
            node.addChildNode(car)
            cars.append((car, length))
            if index > 0 {
                bellows.append(fold.node)
                node.addChildNode(bellows[index - 1])
            }
        }
    }

    /// Standing on the track, its floor at 2 and its roof at 18.
    private static func metroCar(_ length: Float, first: Bool, last: Bool) -> Model {
        var car = Model()
        let half = length / 2, ends = first || last
        let hull = Loft([(-half, first ? 8.3 : 8.8, 2.2, first ? 17.4 : 18), (-half + 4, 8.8, 2, 18), (half - 4, 8.8, 2, 18), (half, last ? 8.3 : 8.8, 2.2, last ? 17.4 : 18)],
                        square: 5, nose: first ? 3.6 : 1.4, tail: last ? 3.6 : 1.4, blunt: ends ? 3 : 2.4)
        car.add(hull.body(), .ivory)
        // Along each side: windows, and doors in the line's own colour, lit from within.
        let front = first ? -half + 5.6 : -half + 1.6, back = last ? half - 5.6 : half - 1.6
        let door: Float = 4.6, pane = (back - front - 2 * door) / 3
        for right in [true, false] {
            car.add(hull.side((-half + 1)...(half - 1), -0.86 ... -0.62, right: right, lift: 0.14, corner: 12), .amber)
            for group in 0..<3 {
                let from = front + Float(group) * (pane + door)
                car.add(hull.side((from + 0.4)...(from + pane - 0.4), -0.06...0.68, right: right, lift: 0.14, corner: 6), .glass)
                car.add(hull.side((from + 0.95)...(from + pane - 0.95), 0.06...0.58, right: right, lift: 0.26, corner: 5), .window)
                guard group < 2 else { continue }
                car.add(hull.side((from + pane)...(from + pane + door), -0.7...0.74, right: right, lift: 0.2, corner: 9), .amber)
                for leaf in 0..<2 {
                    let z = from + pane + 0.55 + Float(leaf) * 1.95
                    car.add(hull.side(z...(z + 1.55), -0.02...0.58, right: right, lift: 0.32, corner: 4), .window)
                }
            }
        }
        // The roof: a paler deck down its middle and the two units that cool the carriage.
        car.add(hull.roof((-half + (first ? 5 : 1.6))...(half - (last ? 5 : 1.6)), -0.62...0.62, lift: 0.14, corner: 12), .stone)
        for z in [-length * 0.2, length * 0.2] {
            car.add(.block(8.4, 2.6, 8.4, square: 5), .ivory, at: SIMD3(0, 18.3, z))
            for slit in -1...1 { car.add(.block(5.8, 0.5, 0.8, square: 5), .stone, at: SIMD3(0, 19.5, z + Float(slit) * 2)) }
        }
        if first {
            car.add(.block(14.4, 9.4, 3.4, square: 4.4), .glass, at: SIMD3(0, 11.8, -half + 1.05))
            car.add(.block(6.4, 1.6, 1, square: 4), .window, at: SIMD3(0, 14.6, -half - 0.5))
            for side in [Float(-1), 1] { car.add(.block(3.4, 1.9, 1.8, square: 3), .lamp, at: SIMD3(side * 5.2, 5, -half + 0.35)) }
        }
        if last {
            car.add(.block(14, 8.4, 3.4, square: 4.4), .glass, at: SIMD3(0, 12, half - 1.05))
            for side in [Float(-1), 1] { car.add(.block(3.4, 1.7, 1.8, square: 3), .rear, at: SIMD3(side * 5.2, 5, half - 0.35)) }
        }
        return car
    }

    private static func expressCar(_ length: Float, first: Bool, last: Bool, wired: Bool) -> Model {
        var car = Model()
        let half = length / 2
        // The first carriage draws out into a long nose.
        let hull = first
            ? Loft([(-half, 2.6, 2.6, 6), (-half + 5, 5.6, 2.2, 8.8), (-half + 11, 7.6, 2, 13.2), (-half + 17, 8.4, 2, 16.4), (-half + 23, 8.5, 2, 17), (half, 8.5, 2, 17)], square: 3.4, nose: 5, tail: 1.4, blunt: 2)
            : Loft([(-half, 8.5, 2, 17), (0, 8.5, 2, 17), (half, 8.5, 2, 17)], square: 3.4, nose: 1.4, tail: last ? 5 : 1.4, blunt: 2.4)
        car.add(hull.body(first ? 72 : 44), .ivory)
        let front = first ? -half + 18 : -half + 1.6, back = half - (last ? 5 : 1.6)
        for right in [true, false] {
            car.add(hull.side(front...back, 0.06...0.62, right: right, lift: 0.14, corner: 10), .glass)
            let count = first ? 4 : 6, step = (back - front - 1) / Float(count)
            for window in 0..<count {
                let from = front + 0.5 + step * Float(window)
                car.add(hull.side((from + 0.5)...(from + step - 0.5), 0.15...0.53, right: right, lift: 0.26, corner: 5), .window)
            }
            car.add(hull.side((first ? -half + 5 : -half + 1)...(half - 1), -0.56 ... -0.16, right: right, lift: 0.14, corner: 12), .amber)
        }
        if first {
            car.add(hull.roof((-half + 8.4)...(-half + 16.6), -0.74...0.74, lift: 0.18, corner: 3.4), .glass)
            for side in [Float(-1), 1] { car.add(.block(2.8, 1.4, 3.8, square: 2.6), .lamp, at: SIMD3(side * 4, 6.9, -half + 4.2), turned: turn(y: side * -28)) }
        }
        if last { for side in [Float(-1), 1] { car.add(.block(3, 1.6, 1.8, square: 3), .rear, at: SIMD3(side * 5, 6, half - 0.35)) } }
        car.add(hull.roof((first ? -half + 20 : -half + 2)...(half - (last ? 6 : 2)), -0.42...0.42, lift: 0.14, corner: 12), .stone)
        if wired {
            // The arm that reaches up to the wire.
            car.add(.block(7, 1.4, 6, square: 4), .stone, at: SIMD3(0, 17.4, -4))
            for side in [Float(-1), 1] {
                car.add(.rod(SIMD3(side * 2, 17.6, -2.4), SIMD3(side * 1.4, 20.4, -7), 0.45), .ink)
                car.add(.rod(SIMD3(side * 1.4, 20.4, -7), SIMD3(side * 1, 23.4, -3.6), 0.45), .ink)
            }
            car.add(.rod(SIMD3(-4.6, 23.6, -3.6), SIMD3(4.6, 23.6, -3.6), 0.55), .ink)
        }
        return car
    }

    func take(_ pose: TravellerPose) {
        let line = Self.track(pose.trail.map { SIMD2<Float>($0) })
        // The nose runs a little ahead of the point it is drawn at.
        var from: Float = -7
        for (index, car) in cars.enumerated() {
            let a = line(from + car.length * 0.2), b = line(from + car.length * 0.8)
            car.node.simdPosition = SIMD3((a.x + b.x) / 2, 0, (a.y + b.y) / 2)
            car.node.simdOrientation = Self.facing(a - b)
            from += car.length
            if index < bellows.count {
                let c = line(from - 1), d = line(from + Self.gap + 1)
                bellows[index].simdPosition = SIMD3((c.x + d.x) / 2, 0, (c.y + d.y) / 2)
                bellows[index].simdOrientation = Self.facing(c - d)
            }
            from += Self.gap
        }
    }

    private static func facing(_ way: SIMD2<Float>) -> simd_quatf {
        simd_quatf(angle: atan2(-way.x, -way.y), axis: SIMD3(0, 1, 0))
    }

    /// The line as a function of how far back along it, straight on beyond either end.
    private static func track(_ points: [SIMD2<Float>]) -> (Float) -> SIMD2<Float> {
        guard points.count > 1 else { return { SIMD2(0, $0) } }
        var lengths: [Float] = [0]
        for (a, b) in zip(points, points.dropFirst()) { lengths.append(lengths[lengths.count - 1] + simd_distance(a, b)) }
        return { back in
            var i = 0
            while i < points.count - 2, lengths[i + 1] < back { i += 1 }
            let long = max(lengths[i + 1] - lengths[i], 0.001)
            return points[i] + (points[i + 1] - points[i]) * ((back - lengths[i]) / long)
        }
    }
}

// MARK: By water and by air

final class BoatFigure: TravellerFigure {
    let node = SCNNode()
    private let hull: SCNNode

    init() {
        hull = Self.ship.node
        node.addChildNode(hull)
    }

    private static var ship: Model {
        var model = Model()
        let shell = Loft([(-28, 0.5, 6, 11), (-22, 4.4, 2.6, 10.4), (-14, 7.8, 0.6, 9.6), (-3, 9.6, 0, 9), (12, 9.6, 0, 8.8), (24, 8.6, 0.4, 9)], square: 3.4, nose: 1, tail: 2.4)
        model.add(shell.body(60), .ivory)
        model.add(shell.roof(-23...22.4, -0.86...0.86, lift: 0.12, corner: 2.6), .deep)
        let cabin = Loft([(-11, 5, 7, 14.6), (-7, 6.4, 7, 15.4), (8, 6.6, 7, 15.4), (14, 6.2, 7, 14.8)], square: 4.4, nose: 3, tail: 2)
        model.add(cabin.body(36, 36), .ivory)
        let bridge = Loft([(-6, 4.2, 14, 19.6), (-3, 5, 14, 20.4), (5, 5, 14, 20.2)], square: 4.2, nose: 2.4, tail: 1.6)
        model.add(bridge.body(30, 36), .ivory)
        model.add(.block(8.8, 3.4, 3, square: 4), .glass, at: SIMD3(0, 17.7, -5))
        model.add(bridge.roof(-4.6...4, -0.8...0.8, lift: 0.2, corner: 4), .amber)
        for right in [true, false] {
            model.add(shell.side(-24...23, 0.2...0.52, right: right, lift: 0.14, corner: 12), .amber)
            model.add(cabin.side(-7.6...12.6, 0.12...0.66, right: right, lift: 0.14, corner: 8), .glass)
            for window in 0..<4 {
                let from = -6.4 + Float(window) * 4.7
                model.add(cabin.side(from...(from + 3.4), 0.22...0.56, right: right, lift: 0.26, corner: 5), .window)
            }
            model.add(bridge.side(-3.6...3.6, 0.0...0.62, right: right, lift: 0.14, corner: 6), .glass)
        }
        // The funnel, the mast with its light, and the bow's rail.
        model.add(.limb(6, 2.6, 2.8), .amber, at: SIMD3(0, 20.6, 9.4))
        model.add(.limb(1.2, 2.7, 2.7), .ink, at: SIMD3(0, 22.2, 9.4))
        model.add(.rod(SIMD3(0, 20, 0.6), SIMD3(0, 26.4, 0.9), 0.5), .ivory)
        model.add(.rod(SIMD3(-3, 24.6, 0.8), SIMD3(3, 24.6, 0.8), 0.45), .ivory)
        model.add(.ball(0.95), .lamp, at: SIMD3(0, 27, 0.9))
        return model
    }

    func take(_ pose: TravellerPose) {
        let swell = part(pose.phase) * 2 * .pi
        hull.simdPosition.y = -1.4 + 0.5 * sin(swell)
        hull.simdOrientation = turn(x: 1.8 * sin(swell + 0.8)) * turn(z: 2 * sin(swell) - 7 * Float(pose.bank))
    }
}

final class PlaneFigure: TravellerFigure {
    let node = SCNNode()
    private let craft: SCNNode
    private static let height: Float = 11

    init() {
        craft = Self.airliner.node
        craft.simdScale = SIMD3(repeating: 0.92)
        node.addChildNode(craft)
    }

    private static var airliner: Model {
        var model = Model()
        let hull = Loft([(-31, 1.8, -2, 1.6), (-26, 4, -3.9, 3.9), (-18, 4.7, -4.7, 4.7), (10, 4.7, -4.7, 4.7), (20, 3.6, -2.6, 4.6), (29, 1.2, 1.2, 4)], square: 2, nose: 4.5, tail: 3, blunt: 2)
        model.add(hull.body(60), .ivory)
        model.add(hull.roof(-27.6 ... -23.4, -0.78...0.78, corner: 3.4), .glass)
        for right in [true, false] {
            let side: Float = right ? 1 : -1
            for window in 0..<11 {
                let z = -19 + Float(window) * 3
                model.add(hull.side(z...(z + 1.5), 0.2...0.46, right: right, lift: 0.14, corner: 3), .ink)
            }
            model.add(.wing(span: 32, root: 14, tip: 4.6, sweep: 15, rise: 2.6, thick: 1.15, right: right), .ivory, at: SIMD3(side * 2.6, -2, -8))
            model.add(.wing(span: 11.5, root: 7.4, tip: 3.4, sweep: 6, rise: 0.8, thick: 0.6, right: right), .ivory, at: SIMD3(side, 2.4, 20.4))
            // The upturned tip, and the engine under the wing.
            model.add(.wing(span: 5, root: 4.4, tip: 2.2, sweep: 3, rise: 0, thick: 0.5, right: true), .amber, at: SIMD3(side * 34.2, 0.5, 7), turned: turn(z: 90 - side * 14))
            model.add(.wheel(2.8, 9.4), .amber, at: SIMD3(side * 12.4, -4.4, -6.2), turned: turn(y: 90))
            model.add(.wheel(2.1, 9.9), .ink, at: SIMD3(side * 12.4, -4.4, -6.3), turned: turn(y: 90))
            model.add(.ball(0.8), right ? .green : .rear, at: SIMD3(side * 34, 0.6, 7.4))
        }
        model.add(.wing(span: 12.5, root: 9.4, tip: 4.4, sweep: 8.4, rise: 0, thick: 0.7, right: true), .amber, at: SIMD3(0, 3.2, 17.6), turned: turn(z: 90))
        return model
    }

    func take(_ pose: TravellerPose) {
        craft.simdPosition.y = Self.height + 0.8 * sin(part(pose.phase) * 2 * .pi)
        craft.simdOrientation = turn(x: 2) * turn(z: -32 * Float(pose.bank))
    }
}

/// How they travelled isn't known: a small light that floats along.
final class LightFigure: TravellerFigure {
    let node = SCNNode()
    private let orb: SCNNode

    init() {
        var model = Model()
        model.add(.ball(6.5), .amber)
        model.add(.ring(10.5, 0.9), .ivory, turned: turn(z: 90))
        orb = model.node
        node.addChildNode(orb)
    }

    func take(_ pose: TravellerPose) { orb.simdPosition.y = 10 + 1.4 * sin(part(pose.phase) * 2 * .pi) }
}
