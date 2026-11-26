// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import ARKit
import Foundation
import Metal
import Observation
import QuartzCore
import RealityKit
import VisionHDMICore

/// What the person says after comparing A, B and C.
enum SameChoice: String, CaseIterable, Identifiable {
    case allThree, aAndB, aAndC, bAndC, allDifferent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allThree: "All three"
        case .aAndB: "A and B"
        case .aAndC: "A and C"
        case .bAndC: "B and C"
        case .allDifferent: "All different"
        }
    }

    /// Positions in the shuffled order.
    private var positions: [Int] {
        switch self {
        case .allThree: [0, 1, 2]
        case .aAndB: [0, 1]
        case .aAndC: [0, 2]
        case .bAndC: [1, 2]
        case .allDifferent: []
        }
    }

    /// The lowest resolution that looked the same as 4K. If 4K wasn't in the group
    /// that looked the same, 4K looked sharper than both.
    func lowestSameAs4K(order: [SharpnessResolution]) -> SharpnessResolution {
        let same = positions.map { order[$0] }
        guard same.contains(.p2160) else { return .p2160 }
        return same.min { $0.rawValue < $1.rawValue } ?? .p2160
    }
}

/// One run of the sharpness test: the screen, what's showing, and the answer.
@MainActor
@Observable
final class SharpnessSession {
    enum Stage: Equatable {
        case preparing, comparing, revealed, failed
    }

    static let labels = ["A", "B", "C"]

    /// The width range and fixed distance, from the catalogue.
    private(set) var settings = TestSettings.Sharpness()

    private(set) var stage = Stage.preparing
    /// Which resolution sits behind A, B and C.
    private(set) var order = SharpnessResolution.allCases.shuffled()
    private(set) var result: SharpnessResult?
    var choice: SameChoice?

    /// Index into `order`.
    var shown = 0 {
        didSet { showCurrentChart() }
    }

    var widthDegrees = TestSettings.Sharpness().startingWidthDegrees {
        didSet { sizeScreen() }
    }

    /// The real width of the screen at this angle.
    var widthMeters: Double {
        2 * settings.distanceMeters * tan(widthDegrees / 2 * .pi / 180)
    }

    /// Everything hangs from this, so moving it moves the screen and the controls together.
    @ObservationIgnored let rig = Entity()
    @ObservationIgnored private let screen = ModelEntity(mesh: .generatePlane(width: 1, height: 9.0 / 16.0))
    @ObservationIgnored private var materials: [SharpnessResolution: UnlitMaterial] = [:]
    @ObservationIgnored private let tracking = WorldTrackingProvider()
    @ObservationIgnored private let arSession = ARKitSession()

    init() {
        rig.position = [0, 1.4, 0]
        screen.position = [0, 0, -Float(settings.distanceMeters)]
        screen.isEnabled = false
        rig.addChild(screen)
        sizeScreen()
    }

    // MARK: Getting ready

    /// Draws the charts and puts the screen in front of the person.
    func prepare(settings: TestSettings.Sharpness) async {
        guard stage == .preparing else { return }
        self.settings = settings
        screen.position = [0, 0, -Float(settings.distanceMeters)]
        widthDegrees = settings.startingWidthDegrees
        do {
            for resolution in SharpnessResolution.allCases {
                let image = try await Task.detached(priority: .userInitiated) {
                    try TestChart.makeImage(for: resolution)
                }.value
                let texture = try await TextureResource(
                    image: image,
                    options: .init(semantic: .color, mipmapsMode: .allocateAndGenerateAll)
                )
                materials[resolution] = Self.material(showing: texture)
                #if DEBUG
                DebugLaunch.log("chart: \(texture.width)x\(texture.height), \(texture.mipmapLevelCount) mipmap levels")
                #endif
            }
        } catch {
            stage = .failed
            return
        }
        await startTracking()
        await placeInFrontOfPerson()
        showCurrentChart()
        screen.isEnabled = true
        stage = .comparing
    }

    /// Unlit, so the room's light doesn't change the chart. No tone mapping, so
    /// the colours stay as drawn. Trilinear and anisotropic, so the mipmaps blend
    /// and the far edges of a wide screen stay clean.
    private static func material(showing texture: TextureResource) -> UnlitMaterial {
        let sampling = MTLSamplerDescriptor()
        sampling.minFilter = .linear
        sampling.magFilter = .linear
        sampling.mipFilter = .linear
        sampling.maxAnisotropy = 16
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: .white, texture: .init(texture, sampler: .init(sampling)))
        return material
    }

    private func startTracking() async {
        // Reading the head's position needs no permission. If that ever changes,
        // this falls back to the default position rather than asking.
        guard WorldTrackingProvider.isSupported, WorldTrackingProvider.requiredAuthorizations.isEmpty else { return }
        try? await arSession.run([tracking])
    }

    /// Level with the person's eyes and straight ahead, ignoring any head tilt.
    /// The simulator has no head tracking, so the default position stays.
    func placeInFrontOfPerson() async {
        guard WorldTrackingProvider.isSupported else { return }
        for _ in 0..<30 {
            if tracking.state == .running,
               let head = tracking.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()),
               head.isTracked {
                let pose = head.originFromAnchorTransform
                let forward = -SIMD3<Float>(pose.columns.2.x, pose.columns.2.y, pose.columns.2.z)
                rig.position = SIMD3<Float>(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z)
                rig.orientation = simd_quatf(angle: atan2(-forward.x, -forward.z), axis: [0, 1, 0])
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    // MARK: Changing what's shown

    private func sizeScreen() {
        // The mesh is 1 m wide.
        screen.scale = SIMD3<Float>(repeating: Float(widthMeters))
    }

    private func showCurrentChart() {
        guard let material = materials[order[shown]] else { return }
        screen.model?.materials = [material]
    }

    // MARK: Answering

    /// Reveals what A, B and C were and returns the result.
    func reveal() -> SharpnessResult? {
        guard let choice else { return nil }
        let found = SharpnessResult(screenWidthDegrees: widthDegrees, lowestSameAs4K: choice.lowestSameAs4K(order: order))
        result = found
        stage = .revealed
        return found
    }

    /// Starts again with a new shuffle, ready for another screen size.
    func compareAgain() {
        order = SharpnessResolution.allCases.shuffled()
        choice = nil
        result = nil
        shown = 0
        stage = .comparing
    }
}
