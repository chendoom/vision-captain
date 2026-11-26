// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CoreImage
import CoreImage.CIFilterBuiltins
import Metal
import os
import RealityKit
import SwiftUI

/// The capture viewer's picture drawn by RealityKit instead of the display
/// layer, on a surface that can curve, with its edges toward you (Curved), or
/// stand out in relief (3D). Off, the flat display layer shows the picture, the
/// least lag (decided 19 Nov 2026).
///
/// Each frame is turned into a linear half-float texture by Core Image, which
/// follows the frame's own BT.709 tags and video range, so the colours match the
/// flat picture.
@MainActor
final class PictureScreen {
    let entity = ModelEntity()
    /// Grid squares across and down: fine enough for a smooth curve and relief.
    static let columns = 128
    static let rows = 72
    /// How much of a circle the curved screen spans, in radians, from the
    /// Curve slider: gentlest, at the start, and most. At the most, the arc's
    /// centre is about the screen's width away.
    static let gentlestCurve: Float = 0.2
    static let startingCurve: Float = 0.7
    static let mostCurve: Float = 1.4

    private let device: MTLDevice
    private let commands: MTLCommandQueue
    private let images: CIContext
    private var texture: LowLevelTexture?
    private var textureSize: (width: Int, height: Int)?
    private var mesh: LowLevelMesh?
    /// The surface's size in metres, set from the window.
    private var width: Float = 1.6
    private var height: Float = 0.9
    private var curved = false
    private var curveAngle = PictureScreen.startingCurve
    /// Per grid point, 0 far to 1 near, from 3D. Nil when 3D is off.
    private var relief: [Float]?
    /// How far, in metres, the nearest part stands out.
    private var reliefDepth: Float = 0
    /// The black frame a curved screen has round its picture, and the frame's
    /// rounded outer corners, in metres. A flat screen's frame is the
    /// window's own black background, which a curved screen can't use: its
    /// window's rounded corners then met the picture's square ones (found
    /// in play, 26 Nov 2026). So a curved screen draws the same frame on
    /// itself, inside its own size, so it stays clear of the window's corner.
    private var frame: Float = 0
    private var corner: Float = 0

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let commands = device.makeCommandQueue() else { return nil }
        self.device = device
        self.commands = commands
        images = CIContext(mtlDevice: device)
        rebuild()
    }

    /// Shows a frame from the card.
    func show(_ frame: CVPixelBuffer) {
        let picture = (CVPixelBufferGetWidth(frame), CVPixelBufferGetHeight(frame))
        let border = curved ? framePixels(pictureWidth: picture.0) : (frame: 0, corner: 0)
        let size = (picture.0 + 2 * border.frame, picture.1 + 2 * border.frame)
        if textureSize.map({ $0 != size }) ?? true { makeTexture(width: size.0, height: size.1) }
        guard let texture, let buffer = commands.makeCommandBuffer() else { return }
        let target = texture.replace(using: buffer)
        let destination = CIRenderDestination(mtlTexture: target, commandBuffer: buffer)
        destination.colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        destination.isFlipped = true
        do {
            _ = try images.startTask(toRender: framed(CIImage(cvPixelBuffer: frame), border: border, size: size), to: destination)
        } catch {
            #if DEBUG
            print("picture-screen: frame not drawn,", error)
            #endif
        }
        // How long the graphics chip took to have the frame in the texture, for finding lag.
        let committed = DispatchTime.now().uptimeNanoseconds
        let drawTimes = drawTimes
        buffer.addCompletedHandler { _ in
            let took = Double(DispatchTime.now().uptimeNanoseconds - committed) / 1_000_000
            drawTimes.withLock { times in
                times.count += 1
                times.total += took
                times.longest = max(times.longest, took)
            }
        }
        buffer.commit()
    }

    /// The frame's width and its corners' radius in the texture's pixels, for
    /// a picture this many pixels wide. The frame sits inside the screen's size,
    /// so the picture takes what is left.
    private func framePixels(pictureWidth: Int) -> (frame: Int, corner: Int) {
        guard frame > 0, width > 2 * frame else { return (0, 0) }
        let perMetre = Float(pictureWidth) / (width - 2 * frame)
        return (Int((frame * perMetre).rounded()), Int((corner * perMetre).rounded()))
    }

    /// The picture inside its black frame, rounded at its outer corners and
    /// clear beyond them. With no frame, the picture as it is.
    private func framed(_ picture: CIImage, border: (frame: Int, corner: Int), size: (Int, Int)) -> CIImage {
        guard border.frame > 0 else { return picture }
        let outer = CGRect(x: 0, y: 0, width: size.0, height: size.1)
        let backing = CIFilter.roundedRectangleGenerator()
        backing.extent = outer
        backing.radius = Float(border.corner)
        backing.color = CIColor(red: 0, green: 0, blue: 0)
        let clear = CIImage(color: .clear).cropped(to: outer)
        let inset = picture.transformed(by: CGAffineTransform(translationX: CGFloat(border.frame), y: CGFloat(border.frame)))
        return inset.composited(over: (backing.outputImage ?? clear).composited(over: clear)).cropped(to: outer)
    }

    private let drawTimes = OSAllocatedUnfairLock(initialState: (count: 0, total: 0.0, longest: 0.0))

    /// Since the last call: frames drawn into the texture, and the average
    /// and longest time one took on the graphics chip, in milliseconds.
    func takeDrawTimes() -> (count: Int, average: Double, longest: Double) {
        drawTimes.withLock { times in
            defer { times = (0, 0, 0) }
            return (times.count, times.count > 0 ? times.total / Double(times.count) : 0, times.longest)
        }
    }

    /// Sizes the surface to the picture's place in the window, and sets the
    /// black frame a curved screen draws round its picture, all in metres.
    func fit(width: Float, height: Float, frame: Float, corner: Float) {
        self.frame = frame
        self.corner = corner
        guard width > 0, height > 0, abs(width - self.width) > 0.001 || abs(height - self.height) > 0.001 else { return }
        self.width = width
        self.height = height
        rebuild()
    }

    func setCurved(_ on: Bool) {
        guard on != curved else { return }
        curved = on
        rebuild()
    }

    /// How much of a circle the curved screen spans, in radians.
    func setCurve(_ angle: Float) {
        let angle = min(max(angle, Self.gentlestCurve), Self.mostCurve)
        guard abs(angle - curveAngle) > 0.0001 else { return }
        curveAngle = angle
        if curved { rebuild() }
    }

    /// 3D's depth per grid point, `(columns + 1) × (rows + 1)` of them, row by
    /// row from the top, 0 far to 1 near, and how far the nearest stands out, as
    /// a share of the screen's width. Nil to go flat.
    func setRelief(_ depths: [Float]?, standsOut share: Float) {
        relief = depths
        reliefDepth = share * width
        rebuild()
    }

    /// How large a screen curved through `angle` radians is drawn, as a share
    /// of its window: smaller by a little more than its edges come forward.
    static func curvedSize(angle: Float) -> Float {
        guard angle > 0 else { return 1 }
        return 1 - 1.2 * (1 - cos(angle / 2)) / angle
    }

    // MARK: Building

    private func makeTexture(width: Int, height: Int) {
        // Half floats in linear light: Core Image draws into them, RealityKit
        // reads them as linear, and the dark end keeps its steps.
        let descriptor = LowLevelTexture.Descriptor(textureType: .type2D, pixelFormat: .rgba16Float, width: width, height: height, textureUsage: [.shaderRead, .shaderWrite, .renderTarget])
        let texture: LowLevelTexture
        let resource: TextureResource
        do {
            texture = try LowLevelTexture(descriptor: descriptor)
            resource = try TextureResource(from: texture)
        } catch {
            #if DEBUG
            print("picture-screen: no texture,", error)
            #endif
            return
        }
        self.texture = texture
        textureSize = (width, height)
        var material = UnlitMaterial()
        material.color = .init(texture: .init(resource))
        // The texture's own alpha: clear beyond a curved screen's rounded frame.
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        entity.model?.materials = [material]
    }

    private struct Vertex {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
        var uv: SIMD2<Float>
    }

    /// Lays the grid out: flat or curved, then pushed toward you by the relief.
    private func rebuild() {
        let columns = Self.columns
        let rows = Self.rows
        let vertexCount = (columns + 1) * (rows + 1)
        let indexCount = columns * rows * 6
        if mesh == nil {
            var descriptor = LowLevelMesh.Descriptor()
            descriptor.vertexAttributes = [
                .init(semantic: .position, format: .float3, offset: MemoryLayout<Vertex>.offset(of: \.position)!),
                .init(semantic: .normal, format: .float3, offset: MemoryLayout<Vertex>.offset(of: \.normal)!),
                .init(semantic: .uv0, format: .float2, offset: MemoryLayout<Vertex>.offset(of: \.uv)!),
            ]
            descriptor.vertexLayouts = [.init(bufferIndex: 0, bufferStride: MemoryLayout<Vertex>.stride)]
            descriptor.vertexCapacity = vertexCount
            descriptor.indexCapacity = indexCount
            descriptor.indexType = .uint32
            guard let made = try? LowLevelMesh(descriptor: descriptor) else { return }
            made.withUnsafeMutableIndices { raw in
                let indices = raw.bindMemory(to: UInt32.self)
                var at = 0
                for row in 0..<rows {
                    for column in 0..<columns {
                        let topLeft = UInt32(row * (columns + 1) + column)
                        let bottomLeft = topLeft + UInt32(columns + 1)
                        for index in [topLeft, bottomLeft, topLeft + 1, topLeft + 1, bottomLeft, bottomLeft + 1] {
                            indices[at] = index
                            at += 1
                        }
                    }
                }
            }
            mesh = made
            if let resource = try? MeshResource(from: made) {
                entity.model = ModelComponent(mesh: resource, materials: entity.model?.materials ?? [UnlitMaterial(color: .black)])
            }
        }
        guard let mesh else { return }
        let angle = curved ? curveAngle : 0
        // A curved screen is drawn a little smaller than its window. Its
        // edges come toward you, and at full size they covered the window's
        // corner control, so a curved screen couldn't be resized. Setting it
        // back instead doesn't work: visionOS cuts off what's behind a window
        // (found 21 Nov 2026).
        let size = Self.curvedSize(angle: angle)
        let width = width * size
        let height = height * size
        let radius = angle > 0 ? width / angle : 0
        var nearest: Float = 0
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { raw in
            let vertices = raw.bindMemory(to: Vertex.self)
            for row in 0...rows {
                let down = Float(row) / Float(rows)
                for column in 0...columns {
                    let across = Float(column) / Float(columns)
                    var position: SIMD3<Float>
                    var normal = SIMD3<Float>(0, 0, 1)
                    if angle > 0 {
                        // Along an arc as long as the window is wide, the edges toward you.
                        let turn = (across - 0.5) * angle
                        position = [radius * sin(turn), (0.5 - down) * height, radius * (1 - cos(turn))]
                        normal = [-sin(turn), 0, cos(turn)]
                    } else {
                        position = [(across - 0.5) * width, (0.5 - down) * height, 0]
                    }
                    let index = row * (columns + 1) + column
                    if let relief, relief.count == vertexCount {
                        position += normal * relief[index] * reliefDepth
                    }
                    nearest = max(nearest, position.z)
                    vertices[index] = Vertex(position: position, normal: normal, uv: [across, 1 - down])
                }
            }
        }
        let bounds = BoundingBox(min: [-width / 2, -height / 2, -0.01], max: [width / 2, height / 2, nearest + 0.01])
        mesh.parts.replaceAll([LowLevelMesh.Part(indexCount: indexCount, topology: .triangle, bounds: bounds)])
        makeLookable(width: width, height: height, angle: angle, radius: radius)
    }

    /// The shape last given to `makeLookable`, so 3D's relief, which rebuilds
    /// the grid many times a second, doesn't remake it each time.
    private var lookable: (width: Float, height: Float, angle: Float)?

    /// Lets visionOS see the screen as something looked at. The system sends
    /// the game controller to the window the person is looking at, and a
    /// curved screen has nothing of the window's own behind it: looking at it
    /// was looking at nothing, and the controller's presses didn't arrive
    /// (found in play, 26 Nov 2026). The shape is a box round the curve.
    private func makeLookable(width: Float, height: Float, angle: Float, radius: Float) {
        if let lookable, abs(lookable.width - width) < 0.001, abs(lookable.height - height) < 0.001, abs(lookable.angle - angle) < 0.001 { return }
        lookable = (width, height, angle)
        let forward = angle > 0 ? radius * (1 - cos(angle / 2)) : 0
        let depth = forward + 0.02
        let box = ShapeResource.generateBox(width: width, height: height, depth: depth)
            .offsetBy(translation: [0, 0, depth / 2 - 0.01])
        entity.components.set(CollisionComponent(shapes: [box]))
        entity.components.set(InputTargetComponent())
    }
}

/// Hosts the RealityKit picture in the viewer's window, sized to it.
struct PictureScreenView: View {
    let screen: PictureScreen
    /// The black frame a curved screen draws round its picture, and its outer
    /// corners, in points: the flat screen's.
    var frame: CGFloat = 0
    var corner: CGFloat = 0
    @Environment(\.physicalMetrics) private var metrics

    var body: some View {
        GeometryReader { geometry in
            RealityView { content in
                content.add(screen.entity)
            }
            .onChange(of: geometry.size, initial: true) { _, size in
                screen.fit(width: Float(metrics.convert(size.width, to: .meters)),
                           height: Float(metrics.convert(size.height, to: .meters)),
                           frame: Float(metrics.convert(frame, to: .meters)),
                           corner: Float(metrics.convert(corner, to: .meters)))
            }
        }
    }
}
