// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import OSLog
import VisionHDMICore

/// The sync test at this Mac: while the Vision Pro's viewer measures the sync
/// test video, this watches the same capture device's picture for the flashes
/// and is handed its sound for the steps in its tone, both timed by when they reach this
/// Mac, on its own clock. The capture device's own timestamps drifted apart,
/// about 3 ms a minute (20 Nov 2026). It says how far apart the device itself
/// delivers them, which the Vision Pro's own numbers then add to.
final class SyncProbe: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let bench = SyncBench()
    private let queue = DispatchQueue(label: "dev.chendoom.visioncaptain.sync")
    // Only touched on `queue`.
    private var session: AVCaptureSession?
    private var run = 0

    /// Starts watching the picture of the capture device named like one of `cardNames`.
    func start(cardNames: [String]) {
        queue.async { [self] in
            run += 1
            let run = run
            Task {
                let allowed = await AVCaptureDevice.requestAccess(for: .video)
                queue.async { [self] in
                    guard run == self.run, session == nil else { return }
                    open(cardNames: cardNames, allowed: allowed)
                }
            }
        }
    }

    private func open(cardNames: [String], allowed: Bool) {
        let log = Logger(subsystem: "dev.chendoom.visioncaptain", category: "sync")
        let cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices
        guard allowed,
              let name = MacFacts.soundInput(among: cameras.map(\.localizedName), cards: cardNames),
              let camera = cameras.first(where: { $0.localizedName == name }),
              let input = try? AVCaptureDeviceInput(device: camera) else {
            log.notice("sync test: no capture device's picture to watch here")
            return
        }
        let session = AVCaptureSession()
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        bench.clear()
        self.session = session
        session.startRunning()
        log.notice("sync test: watching \(camera.localizedName, privacy: .public)")
    }

    func stop() {
        queue.async { [self] in
            run += 1
            session?.stopRunning()
            session = nil
            bench.clear()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let image = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        bench.saw(image, at: SyncBench.now)
    }

    /// The sound the relay just captured. Its last frame came now, so each
    /// frame before it came that much sooner.
    func heard(_ pcm: Data) {
        let now = SyncBench.now
        let frames = pcm.count / SoundStreamFormat.bytesPerFrame
        bench.heard(pcm) { frame in (now - Double(frames - frame) / SoundStreamFormat.sampleRate, nil) }
    }
}
