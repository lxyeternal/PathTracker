import Metal
import QuartzCore
import SceneKit
import simd

/// The stage a traveller stands on: the light it is seen by, the ground its shadow falls on and
/// the eye above it. The map lies flat under the eye while the figure is seen from a little to the
/// front, so everything given in points on the screen is laid out on the ground first: a figure
/// going up the screen and one going across it both keep to their line.
final class TravellerStage {
    /// How wide the picture is, in points; what the figure stands on is at its middle.
    static let side: CGFloat = 230
    /// How far the eye leans from straight above, in degrees.
    static let tilt = 50.0

    let scene = SCNScene()
    let eye = SCNNode()
    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let renderer: SCNRenderer
    private let turntable = SCNNode()
    private var figures: [MovementMode: any TravellerFigure] = [:]
    private var shown: MovementMode?
    private var tilt = 0.0
    /// What a picture is drawn on before it is put on the layer: four samples to a pixel, and their depths.
    private var sheets: (color: any MTLTexture, depth: any MTLTexture)?

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        (self.device, self.queue) = (device, queue)
        renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = eye
        renderer.autoenablesDefaultLighting = false
        renderer.usesReverseZ = false
        scene.background.contents = nil
        scene.lightingEnvironment.contents = Self.sky
        scene.lightingEnvironment.intensity = 0.95
        let camera = SCNCamera()
        camera.usesOrthographicProjection = true
        camera.orthographicScale = Double(Self.side / 2)
        camera.zNear = 1
        camera.zFar = 900
        eye.camera = camera
        scene.rootNode.addChildNode(eye)

        let sun = SCNLight()
        sun.type = .directional
        sun.intensity = 640
        sun.color = CGColor(srgbRed: 1, green: 0.96, blue: 0.9, alpha: 1)
        sun.castsShadow = true
        sun.shadowMode = .forward
        sun.shadowMapSize = CGSize(width: 1024, height: 1024)
        sun.shadowSampleCount = 16
        sun.shadowRadius = 4
        sun.shadowColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.42)
        // Fitted by hand: left to itself the scene fits the shadow to the whole ground, and none shows.
        sun.automaticallyAdjustsShadowProjection = false
        sun.orthographicScale = 130
        sun.zNear = 1
        sun.zFar = 500
        let lamp = SCNNode()
        lamp.light = sun
        lamp.simdPosition = simd_normalize(SIMD3(-0.55, 1, 0.42)) * 200
        lamp.simdLook(at: .zero, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(lamp)

        // The ground shows nothing of itself but the shadow on it.
        let ground = SCNPlane(width: 400, height: 400)
        let shade = SCNMaterial()
        shade.lightingModel = .shadowOnly
        ground.materials = [shade]
        let plane = SCNNode(geometry: ground)
        plane.simdEulerAngles.x = -.pi / 2
        plane.castsShadow = false
        plane.renderingOrder = -5
        scene.rootNode.addChildNode(plane)

        scene.rootNode.addChildNode(turntable)
        lean(Self.tilt)
    }

    private func lean(_ degrees: Double) {
        guard degrees != tilt else { return }
        tilt = degrees
        let a = Float(degrees * .pi / 180)
        eye.simdPosition = SIMD3(0, cos(a), sin(a)) * 400
        eye.simdEulerAngles = SIMD3(a - .pi / 2, 0, 0)
    }

    /// Puts the figure for this way of travelling on the stage, in this pose.
    func show(_ pose: TravellerPose, tilt: Double = TravellerStage.tilt) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        defer { SCNTransaction.commit() }
        lean(tilt)
        let flat = cos(tilt * .pi / 180), heading = pose.heading * .pi / 180
        if shown != pose.mode {
            turntable.childNodes.forEach { $0.removeFromParentNode() }
            turntable.addChildNode(figure(for: pose.mode).node)
            shown = pose.mode
        }
        // Turned so that, seen from the eye, it points exactly the way it goes on the map.
        let turn = pose.mode.runsOnRails ? 0 : atan2(sin(heading) * flat, cos(heading))
        turntable.simdOrientation = simd_quatf(angle: Float(-turn), axis: SIMD3(0, 1, 0))
        var laid = pose
        laid.trail = pose.trail.map { SIMD2($0.x, $0.y / flat) }
        if pose.mode.runsOnRails, laid.trail.count < 2 { laid.trail = [.zero, SIMD2(-sin(heading), cos(heading) / flat) * 200] }
        figure(for: pose.mode).take(laid)

        turntable.simdScale = SIMD3(repeating: 0.55 + 0.45 * Float(min(max(pose.presence, 0), 1)))
    }

    // MARK: Drawing

    static let format = MTLPixelFormat.bgra8Unorm_srgb

    /// Puts the stage as it stands on the layer, to be seen together with whatever else changes in
    /// the same transaction. A SceneKit view draws to a beat of its own: every second or so it and
    /// the map would wait for one another, and the whole screen stand still.
    func draw(on canvas: CAMetalLayer) {
        guard let drawable = canvas.nextDrawable(), let drawn = draw(in: drawable.texture) else { return }
        drawn.waitUntilScheduled()
        drawable.present()
    }

    /// Makes the figures a replay will need before it needs them, and draws each once: the first time one is seen takes longest.
    func ready(_ modes: some Sequence<MovementMode>, scale: CGFloat) {
        let sheet = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: Int(Self.side * scale), height: Int(Self.side * scale), mipmapped: false)
        sheet.usage = .renderTarget
        sheet.storageMode = .private
        guard let picture = device.makeTexture(descriptor: sheet) else { return }
        for mode in modes {
            show(TravellerPose(mode: mode))
            draw(in: picture)?.waitUntilCompleted()
        }
    }

    @discardableResult func draw(in picture: any MTLTexture) -> (any MTLCommandBuffer)? {
        if sheets?.color.width != picture.width || sheets?.color.height != picture.height {
            func sheet(_ format: MTLPixelFormat) -> (any MTLTexture)? {
                let sheet = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: picture.width, height: picture.height, mipmapped: false)
                sheet.textureType = .type2DMultisample
                sheet.sampleCount = 4
                sheet.usage = .renderTarget
                sheet.storageMode = .private
                return device.makeTexture(descriptor: sheet)
            }
            sheets = sheet(Self.format).flatMap { color in sheet(.depth32Float).map { (color, $0) } }
        }
        guard let sheets, let buffer = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = sheets.color
        pass.colorAttachments[0].resolveTexture = picture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = sheets.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        SCNTransaction.flush()
        renderer.render(atTime: 0, viewport: CGRect(x: 0, y: 0, width: picture.width, height: picture.height), commandBuffer: buffer, passDescriptor: pass)
        buffer.commit()
        return buffer
    }

    /// Built once each, and kept.
    private func figure(for mode: MovementMode) -> any TravellerFigure {
        if let made = figures[mode] { return made }
        let made: any TravellerFigure = switch mode {
        case .walking: PersonFigure(running: false)
        case .running: PersonFigure(running: true)
        case .cycling: CyclistFigure()
        case .automotive: CarFigure()
        case .subway: TrainFigure(metro: true)
        case .train: TrainFigure(metro: false)
        case .boat: BoatFigure()
        case .flying: PlaneFigure()
        case .unknown: LightFigure()
        }
        figures[mode] = made
        return made
    }

    // MARK: Light

    private static func draw(_ width: Int, _ height: Int, _ paint: (CGContext) -> Void) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        paint(context)
        return context.makeImage()
    }

    private static func fade(_ context: CGContext, _ colors: [(CGFloat, CGFloat, CGFloat, CGFloat)], at places: [CGFloat]) -> CGGradient? {
        CGGradient(colorsSpace: context.colorSpace, colors: colors.map { CGColor(srgbRed: $0.0, green: $0.1, blue: $0.2, alpha: $0.3) } as CFArray, locations: places)
    }

    /// A studio all round: bright above, dim below, with two broad lamps to shine in paint and glass.
    private static let sky = draw(512, 256) { context in
        guard let base = fade(context, [(0.13, 0.11, 0.1, 1), (0.24, 0.21, 0.19, 1), (0.5, 0.48, 0.46, 1), (0.78, 0.77, 0.77, 1)], at: [0, 0.42, 0.56, 1]) else { return }
        context.drawLinearGradient(base, start: .zero, end: CGPoint(x: 0, y: 256), options: [])
        for (x, y, r, strength) in [(130.0, 196.0, 62.0, 1.0), (388, 176, 46, 0.75), (256, 214, 40, 0.6)] {
            guard let lamp = fade(context, [(1, 0.99, 0.96, strength), (1, 0.98, 0.94, strength * 0.85), (1, 0.97, 0.92, 0)], at: [0, 0.6, 1]) else { continue }
            context.drawRadialGradient(lamp, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
        }
    }
}

extension MovementMode {
    /// Its carriages keep to the line behind it, one after another.
    var runsOnRails: Bool { self == .subway || self == .train }
    var hasLamps: Bool { self == .automotive || runsOnRails }
}
