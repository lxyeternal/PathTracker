import SceneKit
import simd

/// The solids the replay's travellers are built from: points, the way each faces, and the
/// triangles between them. One unit is one point on the screen, up is +y and forward, the way
/// a figure faces before it is turned, is −z.
struct Solid {
    var places: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var corners: [UInt32] = []

    /// A smooth skin over a grid of points: `v` runs down or back, `u` around. Seen from outside
    /// the two turn the same way everywhere, so the light falls on the outer face.
    static func skin(_ rows: Int, _ columns: Int, _ point: (_ v: Float, _ u: Float) -> SIMD3<Float>) -> Solid {
        var solid = Solid()
        solid.places.reserveCapacity((rows + 1) * (columns + 1))
        solid.normals.reserveCapacity((rows + 1) * (columns + 1))
        solid.corners.reserveCapacity(rows * columns * 6)
        let h: Float = 0.002
        for row in 0...rows {
            for column in 0...columns {
                let v = Float(row) / Float(rows), u = Float(column) / Float(columns)
                solid.places.append(point(v, u))
                // Off the very tips, where the grid runs together and has no slope to measure.
                let a = min(max(v, 2 * h), 1 - 2 * h)
                let normal = simd_cross(point(a + h, u) - point(a - h, u), point(a, u + h) - point(a, u - h)), length = simd_length(normal)
                solid.normals.append(length > 1e-9 ? normal / length : SIMD3(0, 1, 0))
            }
        }
        let width = UInt32(columns + 1)
        for row in 0..<UInt32(rows) {
            for column in 0..<UInt32(columns) {
                let a = row * width + column, b = a + width
                solid.corners += [a, b, b + 1, a, b + 1, a + 1]
            }
        }
        return solid
    }

    /// A power that keeps its sign: what rounds a square and squares a circle.
    static func power(_ x: Float, _ e: Float) -> Float { x < 0 ? -pow(-x, e) : pow(x, e) }

    /// A block with rounded edges, from an egg (2) to nearly a box (8). `taper` widens its top.
    static func block(_ width: Float, _ height: Float, _ depth: Float, square: Float = 4, taper: Float = 0) -> Solid {
        let e = 2 / square, fine = max(width, height, depth) > 5
        return skin(fine ? 18 : 10, fine ? 28 : 16) { v, u in
            let down = (0.5 - v) * .pi, round = -u * 2 * .pi
            let y = power(sin(down), e), ring = power(cos(down), e), wide = 1 + taper * y
            return SIMD3(width / 2 * ring * power(cos(round), e) * wide, height / 2 * y, depth / 2 * ring * power(sin(round), e) * wide)
        }
    }

    static func ball(_ radius: Float) -> Solid { block(radius * 2, radius * 2, radius * 2, square: 2) }

    /// A dome: the top of an egg, down to `reach` of the way to its foot.
    static func dome(_ width: Float, _ height: Float, _ depth: Float, reach: Float) -> Solid {
        skin(14, 28) { v, u in
            let down = v * reach * .pi, round = -u * 2 * .pi
            return SIMD3(width / 2 * sin(down) * cos(round), height / 2 * cos(down), depth / 2 * sin(down) * sin(round))
        }
    }

    /// A limb hanging from its joint: round at both ends, thicker at one than the other.
    static func limb(_ length: Float, _ top: Float, _ bottom: Float) -> Solid {
        skin(16, top > 1 ? 18 : 10) { v, u in
            let round = -u * 2 * .pi
            let radius: Float, y: Float
            if v < 0.3 {
                let a = v / 0.3 * .pi / 2
                (radius, y) = (top * sin(a), top * cos(a))
            } else if v < 0.7 {
                let t = (v - 0.3) / 0.4
                (radius, y) = (top + (bottom - top) * t, -length * t)
            } else {
                let a = (v - 0.7) / 0.3 * .pi / 2
                (radius, y) = (bottom * cos(a), -length - bottom * sin(a))
            }
            return SIMD3(radius * cos(round), y, radius * sin(round))
        }
    }

    /// A rod from one point to another.
    static func rod(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ radius: Float, _ end: Float? = nil) -> Solid {
        limb(simd_length(b - a), radius, end ?? radius).put(at: a, turned: hanging(a, b))
    }

    /// The turn that lays something hanging down along the way from one point to another.
    static func hanging(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> simd_quatf {
        let way = simd_normalize(b - a)
        return way.y > 0.9999 ? simd_quatf(angle: .pi, axis: SIMD3(1, 0, 0)) : simd_quatf(from: SIMD3(0, -1, 0), to: way)
    }

    /// A disc standing on its edge, its axle along x.
    static func wheel(_ radius: Float, _ width: Float) -> Solid {
        skin(14, 32) { v, u in
            let across = (0.5 - v) * .pi, round = u * 2 * .pi, r = radius * power(cos(across), 0.35)
            return SIMD3(width / 2 * power(sin(across), 0.35), r * cos(round), r * sin(round))
        }
    }

    /// A ring standing on its edge, its axle along x.
    static func ring(_ radius: Float, _ thick: Float) -> Solid {
        skin(12, 40) { v, u in
            let about = -v * 2 * .pi, round = u * 2 * .pi, r = radius + thick * cos(about)
            return SIMD3(thick * sin(about), r * cos(round), r * sin(round))
        }
    }

    /// A wing: flat and thin, swept back and tapered, from its root out along x.
    static func wing(span: Float, root: Float, tip: Float, sweep: Float, rise: Float, thick: Float, right: Bool) -> Solid {
        let side: Float = right ? 1 : -1
        return skin(24, 24) { out, u in
            // The tip rounds off over the last of the span.
            let close = out > 0.92 ? sqrt(max(0, 1 - pow((out - 0.92) / 0.08, 2))) : 1
            let full = root + (tip - root) * out, chord = full * (0.35 + 0.65 * close), round = side * u * 2 * .pi
            return SIMD3(side * span * out, rise * out + thick * (1 - 0.55 * out) * close * sin(round), sweep * out + full / 2 + chord / 2 * cos(round))
        }
    }

    func put(at place: SIMD3<Float> = .zero, turned: simd_quatf = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))) -> Solid {
        Solid(places: places.map { turned.act($0) + place }, normals: normals.map { turned.act($0) }, corners: corners)
    }

    static func + (a: Solid, b: Solid) -> Solid {
        let first = UInt32(a.places.count)
        return Solid(places: a.places + b.places, normals: a.normals + b.normals, corners: a.corners + b.corners.map { $0 + first })
    }

    var geometry: SCNGeometry {
        func source(_ vectors: [SIMD3<Float>], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: vectors.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: vectors.count, usesFloatComponents: true,
                              componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride)
        }
        return SCNGeometry(sources: [source(places, .vertex), source(normals, .normal)], elements: [SCNGeometryElement(indices: corners, primitiveType: .triangles)])
    }
}

/// A body lofted along its length: a car, a carriage, a hull, a fuselage. Its cross-section is a
/// rounded square, as wide and as high at each point along it as the keys say.
struct Loft {
    /// Where along z, half its width there, its underside and its top. Front to back.
    var keys: [SIMD4<Float>]
    var square: Float = 4
    /// Over what length each end rounds off, and how bluntly.
    var nose: Float = 4, tail: Float = 4, blunt: Float = 2.4

    init(_ keys: [(z: Float, half: Float, floor: Float, top: Float)], square: Float = 4, nose: Float = 4, tail: Float = 4, blunt: Float = 2.4) {
        self.keys = keys.map { SIMD4($0.z, $0.half, $0.floor, $0.top) }
        (self.square, self.nose, self.tail, self.blunt) = (square, nose, tail, blunt)
    }

    private var front: Float { keys.first?.x ?? 0 }
    private var back: Float { keys.last?.x ?? 1 }

    /// Half the width, the middle's height and half the height at z.
    private func ring(_ z: Float) -> SIMD3<Float> {
        let i = min(max(keys.lastIndex { $0.x <= z } ?? 0, 0), keys.count - 2)
        let a = keys[i], b = keys[i + 1], t = min(max((z - a.x) / (b.x - a.x), 0), 1)
        func slope(_ k: Int) -> SIMD4<Float> {
            let l = keys[max(k - 1, 0)], r = keys[min(k + 1, keys.count - 1)]
            return (r - l) / max(r.x - l.x, 0.001)
        }
        let m0 = slope(i) * (b.x - a.x), m1 = slope(i + 1) * (b.x - a.x), t2 = t * t, t3 = t2 * t
        let first = a * (2 * t3 - 3 * t2 + 1) + m0 * (t3 - 2 * t2 + t)
        let k = first + b * (3 * t2 - 2 * t3) + m1 * (t3 - t2)
        func close(_ from: Float, _ over: Float) -> Float {
            guard from < over else { return 1 }
            return pow(max(0, 1 - pow(1 - max(from, 0) / over, blunt)), 1 / blunt)
        }
        let end = close(z - front, nose) * close(back - z, tail)
        return SIMD3(k.y * end, (k.z + k.w) / 2, (k.w - k.z) / 2 * end)
    }

    private func place(_ z: Float, _ angle: Float, lift: Float = 0) -> SIMD3<Float> {
        let r = ring(z), e = 2 / square
        return SIMD3((r.x + lift) * Solid.power(sin(angle), e), r.y + (r.z + lift) * Solid.power(cos(angle), e), z)
    }

    func body(_ rows: Int = 48, _ columns: Int = 44) -> Solid {
        Solid.skin(rows, columns) { v, u in place(front + (back - front) * (1 - cos(v * .pi)) / 2, u * 2 * .pi) }
    }

    /// A panel lying on one side: from z to z, between two heights, −1 the bottom edge and 1 the top.
    func side(_ along: ClosedRange<Float>, _ up: ClosedRange<Float>, right: Bool, lift: Float = 0.16, corner: Float = 6) -> Solid {
        panel(along, up, lift: lift, corner: corner) { t in
            let angle = acos(min(max(Solid.power(t, square / 2), -1), 1))
            return right ? angle : -angle
        }
    }

    /// A panel lying on the top, across part of its width: −1 the left edge and 1 the right.
    func roof(_ along: ClosedRange<Float>, _ across: ClosedRange<Float>, lift: Float = 0.16, corner: Float = 6) -> Solid {
        panel(along, -across.upperBound...(-across.lowerBound), lift: lift, corner: corner) { t in asin(min(max(Solid.power(-t, square / 2), -1), 1)) }
    }

    private func panel(_ along: ClosedRange<Float>, _ over: ClosedRange<Float>, lift: Float, corner: Float, angle: (Float) -> Float) -> Solid {
        let e = 2 / corner
        let mid = (along.lowerBound + along.upperBound) / 2, half = (along.upperBound - along.lowerBound) / 2
        let level = (over.lowerBound + over.upperBound) / 2, reach = (over.upperBound - over.lowerBound) / 2
        let turned = angle(level + reach) < angle(level - reach), long = half > 6
        return Solid.skin(long ? 9 : 6, long ? 40 : 28) { v, u in
            let round = (turned ? -u : u) * 2 * .pi
            let z = mid + half * v * Solid.power(cos(round), e), t = level + reach * v * Solid.power(sin(round), e)
            // Its edge sinks into the body, so no gap shows beneath it.
            return place(z, angle(t), lift: lift * (v > 0.98 ? -0.5 : 1))
        }
    }
}

/// Something built of solids, each of its own stuff. Drawn, it is one piece for each stuff.
struct Model {
    private var parts: [Stuff: Solid] = [:]

    mutating func add(_ solid: Solid, _ stuff: Stuff, at place: SIMD3<Float> = .zero, turned: simd_quatf = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))) {
        parts[stuff] = (parts[stuff] ?? Solid()) + solid.put(at: place, turned: turned)
    }

    mutating func add(_ model: Model, at place: SIMD3<Float> = .zero, turned: simd_quatf = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))) {
        for (stuff, solid) in model.parts { add(solid, stuff, at: place, turned: turned) }
    }

    var node: SCNNode {
        let node = SCNNode()
        for (stuff, solid) in parts {
            let geometry = solid.geometry
            geometry.materials = [stuff.material]
            let part = SCNNode(geometry: geometry)
            part.castsShadow = !stuff.shines
            node.addChildNode(part)
        }
        return node
    }
}

/// A turn about one axis, in degrees.
func turn(x: Float = 0, y: Float = 0, z: Float = 0) -> simd_quatf {
    simd_quatf(angle: y * .pi / 180, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: x * .pi / 180, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: z * .pi / 180, axis: SIMD3(0, 0, 1))
}

/// What they are made of: the amber of the app's lights, ivory, and ink for glass and tyres.
enum Stuff: Hashable {
    case amber, deep, ivory, stone, skin, ink, glass
    /// Lit from within: a carriage's windows, lamps in front and behind, a wing's green one.
    case window, lamp, rear, green

    var shines: Bool {
        switch self {
        case .window, .lamp, .rear, .green: true
        default: false
        }
    }

    private var look: (red: CGFloat, green: CGFloat, blue: CGFloat, rough: Double) {
        switch self {
        case .amber: (1.0, 0.66, 0.20, 0.30)
        case .deep: (0.62, 0.34, 0.12, 0.55)
        case .ivory: (0.95, 0.92, 0.86, 0.34)
        case .stone: (0.66, 0.63, 0.58, 0.60)
        case .skin: (0.93, 0.73, 0.55, 0.65)
        case .ink: (0.05, 0.047, 0.055, 0.55)
        case .glass: (0.016, 0.02, 0.028, 0.10)
        case .window: (1.0, 0.80, 0.46, 1)
        case .lamp: (1.0, 0.97, 0.88, 1)
        case .rear: (1.0, 0.16, 0.08, 1)
        case .green: (0.3, 1.0, 0.5, 1)
        }
    }

    private static var made: [Stuff: SCNMaterial] = [:]
    private static let lock = NSLock()

    var material: SCNMaterial {
        Self.lock.withLock {
            if let known = Self.made[self] { return known }
            let look = look, material = SCNMaterial()
            material.lightingModel = shines ? .constant : .physicallyBased
            material.diffuse.contents = CGColor(srgbRed: look.red, green: look.green, blue: look.blue, alpha: 1)
            if !shines {
                material.roughness.contents = NSNumber(value: look.rough)
                material.metalness.contents = NSNumber(value: 0)
            }
            Self.made[self] = material
            return material
        }
    }
}

extension SCNNode {
    /// Lays a limb from one joint to the next.
    func span(_ a: SIMD3<Float>, _ b: SIMD3<Float>) {
        simdPosition = a
        simdOrientation = Solid.hanging(a, b)
    }

    /// A child of one solid and one stuff, to be moved on its own.
    func limb(_ solid: Solid, _ stuff: Stuff) -> SCNNode {
        var model = Model()
        model.add(solid, stuff)
        let node = model.node
        addChildNode(node)
        return node
    }
}
