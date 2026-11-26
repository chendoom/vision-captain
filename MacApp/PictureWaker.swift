// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import OSLog
import VisionHDMICore

/// Reads a capture device's picture and throws it away, for as long as its
/// sound is captured. Some HDMI sticks send only silence until something
/// reads their picture: in a headset trial a UGREEN stick stayed silent, in
/// QuickTime too, until QuickTime's New Movie Recording opened it, picture and
/// all, and then its sound came through (26 Nov 2026). Nothing is kept or sent.
final class PictureWaker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.chendoom.visioncaptain.picture-waker")
    // Only touched on `queue`.
    private var session: AVCaptureSession?
    private var run = 0

    /// Starts reading the picture of the capture device named like one of `cardNames`.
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

    func stop() {
        queue.async { [self] in
            run += 1
            session?.stopRunning()
            session = nil
        }
    }

    private func open(cardNames: [String], allowed: Bool) {
        let log = Logger(subsystem: "dev.chendoom.visioncaptain", category: "sound")
        let cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices
        guard allowed,
              let name = MacFacts.soundInput(among: cameras.map(\.localizedName), cards: cardNames),
              let camera = cameras.first(where: { $0.localizedName == name }),
              let input = try? AVCaptureDeviceInput(device: camera) else {
            log.notice("picture waker: no picture to read here\(allowed ? "" : ": no camera access", privacy: .public)")
            return
        }
        let session = AVCaptureSession()
        let output = AVCaptureVideoDataOutput()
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
        self.session = session
        session.startRunning()
        log.notice("picture waker: reading \(camera.localizedName, privacy: .public)'s picture, so its sound flows")
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // Thrown away: only the reading matters.
    }
}
