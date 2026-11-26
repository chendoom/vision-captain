// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
#if DEBUG
import AVFoundation
import RemotePlayCenterKit
import RemotePlayKit
import SwiftUI

/// A plain window for trying Remote Play on the Mac, which has no viewer of
/// its own: Let's play's steps, then the picture in a display layer. Debug
/// builds only. Mac: `--remote-play`. Vision Pro: `--screen remote-play`
/// (there the real way in is Let's play and the viewer).
struct RemotePlayTrialView: View {
    @State private var center = RemotePlayCenter.shared
    @State private var layer = AVSampleBufferDisplayLayer()
    @State private var passcode = ""

    var body: some View {
        Group {
            if center.playingConsole != nil {
                playing
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Play your PS5").font(.title)
                        Text("A trial of Remote Play on chiaki-ng's core \(RemotePlay.coreVersion). Debug builds only.")
                            .foregroundStyle(.secondary)
                        RemotePlayStepsView()
                        if let ending = center.ending { Label(ending, systemImage: "info.circle") }
                        Button("Play") {
                            guard let console = center.console else { return }
                            let renderer = Renderer(layer.sampleBufferRenderer)
                            center.play(console) { renderer.show($0) }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!center.isReadyToPlay || center.playIsOnItsWay)
                    }
                    .padding(32)
                    .frame(maxWidth: 760, alignment: .leading)
                }
            }
        }
        .onAppear { layer.videoGravity = .resizeAspect }
    }

    private var playing: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                RemotePlayLayerView(layer: layer)
                if center.state != .playing {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(center.step.map { "Connecting: \(String(describing: $0))" } ?? "Connecting…")
                    }
                    .foregroundStyle(.white)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            HStack(spacing: 14) {
                Text(center.playingConsole?.name ?? "").font(.headline)
                if let statistics = center.statistics {
                    Text(String(format: "%.1f Mbps · %.1f%% lost · %.0f ms", statistics.megabitsPerSecond, statistics.packetLoss * 100, statistics.roundTripMilliseconds))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(center.feed.controllerName ?? "No controller").font(.subheadline).foregroundStyle(.secondary)
                if let message = center.message { Text(message).font(.subheadline) }
                if center.needsPasscode {
                    SecureField("Passcode", text: $passcode).textFieldStyle(.roundedBorder).frame(maxWidth: 120)
                    Button("Send") {
                        center.sendPasscode(passcode)
                        passcode = ""
                    }
                }
                Spacer()
                // The trial screen is Debug only: the controller's own rumble, with no PS5 in it.
                Button("Test rumble") { center.testRumble() }
                    .help(center.rumbleTest ?? "Tries each place the controller can rumble and writes what happened to the log")
                Button("PS") { center.goHome() }
                Button("Stop") { center.stop(restingConsole: false) }
                Button("Stop and rest the PS5") { center.stop(restingConsole: true) }
            }
            .padding(12)
        }
    }

    /// Shows frames from the session's thread. The renderer takes samples from any thread.
    private final class Renderer: @unchecked Sendable {
        private let renderer: AVSampleBufferVideoRenderer
        init(_ renderer: AVSampleBufferVideoRenderer) { self.renderer = renderer }

        func show(_ sample: CMSampleBuffer) -> Bool {
            if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
                // Start again from the console's next full frame.
                renderer.flush()
                return false
            }
            renderer.enqueue(sample)
            return true
        }
    }
}

#if os(macOS)
private struct RemotePlayLayerView: NSViewRepresentable {
    let layer: AVSampleBufferDisplayLayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = .black
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(layer)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
#else
private struct RemotePlayLayerView: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer

    func makeUIView(context: Context) -> LayerHost {
        let view = LayerHost()
        view.backgroundColor = .black
        view.layer.addSublayer(layer)
        return view
    }

    func updateUIView(_ view: LayerHost, context: Context) {}

    final class LayerHost: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            layer.sublayers?.forEach { $0.frame = bounds }
        }
    }
}
#endif
#endif
