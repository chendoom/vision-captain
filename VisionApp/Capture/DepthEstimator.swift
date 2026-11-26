// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CoreML
import CoreVideo
import Foundation
import Synchronization
import VideoToolbox
import VisionHDMICore

/// 3D: guesses how near each part of the flat picture is, so the picture's
/// screen can stand out in relief (decided 19 Nov 2026, from P5M's idea). Uses
/// Depth Anything V2 Small, Apple's Core ML copy (Apache 2.0, the 24 MB INT8
/// one, huggingface.co/apple/coreml-depth-anything-v2-small), about 25 ms a
/// picture on the Vision Pro's Neural Engine (measured 19 Nov 2026), so depth
/// keeps up about 30 times a second, on the newest frame each time.
///
/// It's a guess from one picture: it can't know what's behind things, and flat
/// games get odd depth. The model is kept in VisionApp/DepthModel (decided
/// 19 Nov 2026); its licence and source are in docs/third-party.md.
final class DepthEstimator: @unchecked Sendable {
    /// The model's name in the app, as compiled from VisionApp/DepthModel.
    static let modelName = "DepthAnythingV2SmallF16INT8"
    static var isInTheApp: Bool { Bundle.main.url(forResource: modelName, withExtension: "mlmodelc") != nil }

    private let queue = DispatchQueue(label: "dev.chendoom.visioncaptain.depth")
    private let columns: Int
    private let rows: Int
    /// Called on the queue with each new depth grid, 0 far to 1 near, row by row from the top.
    var onDepth: (@Sendable ([Float]) -> Void)?
    /// A line for the logs.
    var onNote: (@Sendable (String) -> Void)?

    private var model: MLModel?
    private var inputName = ""
    private var inputSize = (width: 518, height: 392)
    private var isLoading = false
    /// The one frame waiting for the model. Inference is slower than capture
    /// can be, so frames must not queue: each would keep its pixel buffer, and
    /// the depth would fall further behind the picture.
    private let newest: NewestOnly<FrameBox>
    private var transfer: VTPixelTransferSession?
    private var scaled: CVPixelBuffer?
    private var smoothed: [Float] = []
    private var milliseconds: [Double] = []
    private var countingSince = ContinuousClock.now
    /// Steadier 3D, from the Logs' tests: each point is the average of its part
    /// of the picture, and the near and far ends move slowly between guesses.
    private var steady = false
    private var range: (low: Float, high: Float)?

    /// - Parameters: the grid's squares across and down; it has one more point each way.
    init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
        let queue = queue
        let run = Mutex<(@Sendable (FrameBox) -> Void)?>(nil)
        newest = NewestOnly(queue: queue) { frame in run.withLock { $0 }?(frame) }
        run.withLock { $0 = { [weak self] frame in self?.guess(from: frame.buffer) } }
    }

    func start() {
        newest.start()
        queue.async { [self] in
            smoothed = []
            range = nil
            loadIfNeeded()
        }
    }

    func setSteady(_ on: Bool) {
        queue.async { [self] in
            steady = on
            range = nil
            smoothed = []
        }
    }

    /// Stops at once: the waiting frame is let go here, not after the work
    /// already on the queue, and a guess under way is not reported.
    func stop() {
        newest.stop()
        queue.async { [self] in
            smoothed = []
        }
    }

    /// The newest frame. Only the newest waits; older ones are dropped. A frame
    /// that comes before the model has loaded is dropped too.
    func offer(_ frame: FrameBox) {
        newest.offer(frame)
    }

    // MARK: On the queue

    private func loadIfNeeded() {
        guard model == nil, !isLoading else { return }
        guard let url = Bundle.main.url(forResource: Self.modelName, withExtension: "mlmodelc") else {
            onNote?("3D can't run: the depth model isn't in this build")
            return
        }
        isLoading = true
        let started = ContinuousClock.now
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        // Loading compiles the model for the Neural Engine the first time, several seconds.
        MLModel.load(contentsOf: url, configuration: configuration) { [weak self] result in
            guard let self else { return }
            self.queue.async {
                self.isLoading = false
                switch result {
                case .success(let model):
                    guard let (name, input) = model.modelDescription.inputDescriptionsByName.first(where: { $0.value.imageConstraint != nil }),
                          let image = input.imageConstraint else {
                        self.onNote?("3D can't run: the depth model takes no picture")
                        return
                    }
                    self.model = model
                    self.inputName = name
                    self.inputSize = (image.pixelsWide, image.pixelsHigh)
                    self.scaled = Self.buffer(width: image.pixelsWide, height: image.pixelsHigh, format: image.pixelFormatType)
                    let took = started.duration(to: .now)
                    self.onNote?(String(format: "3D ready: the depth model loaded in %.1f s", Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18))
                case .failure(let error):
                    self.onNote?("3D can't run: \(error.localizedDescription)")
                }
            }
        }
    }

    private func guess(from frame: CVPixelBuffer) {
        guard let model, let scaled else { return }
        if transfer == nil {
            var session: VTPixelTransferSession?
            VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session)
            transfer = session
        }
        guard let transfer, VTPixelTransferSessionTransferImage(transfer, from: frame, to: scaled) == noErr else { return }
        let started = ContinuousClock.now
        guard let input = try? MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(pixelBuffer: scaled)]),
              let output = try? model.prediction(from: input),
              let raw = Self.grid(from: output, columns: columns + 1, rows: rows + 1, averaging: steady),
              var low = raw.min(), var high = raw.max() else { return }
        // Relative depth, larger nearer: spread to 0...1. Each picture has its
        // own near and far; steady, they follow a tenth of the way each guess,
        // so the whole relief doesn't pulse when something near comes or goes.
        if steady, let range {
            (low, high) = DepthGrid.steadied(low: low, high: high, after: range)
        }
        range = (low, high)
        let depth = DepthGrid.spread(raw, low: low, high: high)
        let took = started.duration(to: .now)
        milliseconds.append(Double(took.components.seconds) * 1000 + Double(took.components.attoseconds) / 1e15)
        // Half of each new guess, half of the last: less flicker frame to frame.
        // Stopped while the model ran: this guess is for a picture no longer shown.
        guard newest.isOn else { return }
        smoothed = smoothed.count == depth.count ? zip(smoothed, depth).map { ($0 + $1) / 2 } : depth
        onDepth?(smoothed)
        report()
    }

    private func report() {
        let now = ContinuousClock.now
        guard countingSince.duration(to: now) >= .seconds(10) else { return }
        countingSince = now
        let sorted = milliseconds.sorted()
        if !sorted.isEmpty {
            onNote?(String(format: "3D in the last 10 s: %d depth guesses, %.1f ms each (median)", sorted.count, sorted[sorted.count / 2]))
        }
        milliseconds = []
    }

    // MARK: Pieces

    private static func buffer(width: Int, height: Int, format: OSType) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &made)
        return made
    }

    /// The model's depth as a grid of `columns` × `rows` points, as the model
    /// gives it, larger nearer. The model saw the picture stretched to its own
    /// size, so the grid maps straight across. `averaging` takes each point from
    /// the pixels around it, not the one under it.
    static func grid(from output: MLFeatureProvider, columns: Int, rows: Int, averaging: Bool = false) -> [Float]? {
        guard let name = output.featureNames.first, let value = output.featureValue(for: name) else { return nil }
        var read: ((Int, Int) -> Float)?
        var width = 0
        var height = 0
        if let image = value.imageBufferValue {
            width = CVPixelBufferGetWidth(image)
            height = CVPixelBufferGetHeight(image)
            CVPixelBufferLockBaseAddress(image, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(image) else { return nil }
            let stride = CVPixelBufferGetBytesPerRow(image)
            switch CVPixelBufferGetPixelFormatType(image) {
            case kCVPixelFormatType_OneComponent16Half:
                read = { x, y in Float(base.advanced(by: y * stride).assumingMemoryBound(to: Float16.self)[x]) }
            case kCVPixelFormatType_OneComponent32Float:
                read = { x, y in base.advanced(by: y * stride).assumingMemoryBound(to: Float.self)[x] }
            case kCVPixelFormatType_OneComponent8:
                read = { x, y in Float(base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)[x]) }
            default:
                return nil
            }
            return DepthGrid.sample(read!, width: width, height: height, columns: columns, rows: rows, averaging: averaging)
        }
        if let array = value.multiArrayValue, array.shape.count >= 2 {
            height = array.shape[array.shape.count - 2].intValue
            width = array.shape[array.shape.count - 1].intValue
            read = { x, y in array[y * width + x].floatValue }
            return DepthGrid.sample(read!, width: width, height: height, columns: columns, rows: rows, averaging: averaging)
        }
        return nil
    }
}
