// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import AVKit
import QuartzCore
import SwiftUI
import UIKit

/// A vertical bar that moves in steps at exactly 60 updates per second, whatever
/// rate the display runs at. It also holds the `CADisplayLink` that measures that
/// rate, and makes the request for 120 Hz.
struct BarStage: UIViewRepresentable {
    /// When true, the headset is asked for 120 Hz.
    var requests120Hz: Bool
    /// The rate to ask for, from the catalogue.
    var requestedRateHz: Float
    /// Called on every display tick, with the tick's timestamp.
    var onTick: (CFTimeInterval) -> Void
    /// Called once the window is known, with whether the headset allows rate changes.
    var onRateMatchingKnown: (Bool) -> Void

    func makeUIView(context: Context) -> BarStageView {
        let view = BarStageView()
        view.onTick = onTick
        view.onRateMatchingKnown = onRateMatchingKnown
        return view
    }

    func updateUIView(_ view: BarStageView, context: Context) {
        view.onTick = onTick
        view.requestedRate = requestedRateHz
        view.requests120Hz = requests120Hz
    }
}

final class BarStageView: UIView {
    /// The bar's own rate. This never changes with the display.
    private static let updatesPerSecond = 60.0
    private static let pointsPerStep: CGFloat = 8
    private static let barWidth: CGFloat = 28

    var requestedRate: Float = 120
    var onTick: (CFTimeInterval) -> Void = { _ in }
    var onRateMatchingKnown: (Bool) -> Void = { _ in }

    var requests120Hz = false {
        didSet {
            if requests120Hz != oldValue { applyRequest() }
        }
    }

    private let bar = CALayer()
    private var displayLink: CADisplayLink?
    private var firstTimestamp: CFTimeInterval?
    private var lastStep = -1

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        bar.backgroundColor = UIColor.white.cgColor
        layer.addSublayer(bar)
        layer.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not used from a storyboard")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: bounds.height)
        bar.position.y = bounds.midY
        CATransaction.commit()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            // Leave the display the way it was found.
            stopLink()
            displayManager?.preferredDisplayCriteria = nil
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, displayLink == nil else { return }
        onRateMatchingKnown(displayManager?.isDisplayCriteriaMatchingEnabled ?? false)
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        applyRequest()
    }

    private func stopLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    /// `avDisplayManager` is an Objective-C category in AVKit. A category makes no
    /// link-time reference, so importing AVKit alone leaves it out of the app, and
    /// calling this crashes with "unrecognized selector". Naming the class in
    /// `isKind(of:)` is what links AVKit, in Release as well. It's a real call
    /// rather than `_ = AVDisplayManager.self`, which the optimiser could remove.
    private var displayManager: AVDisplayManager? {
        guard let window, window.responds(to: #selector(getter: UIWindow.avDisplayManager)) else { return nil }
        let manager = window.avDisplayManager
        return manager.isKind(of: AVDisplayManager.self) ? manager : nil
    }

    /// As ALVR does it: a display criteria hint and a matching link range. It's
    /// only a hint, and the headset can ignore it, which is what the test measures.
    private func applyRequest() {
        guard let displayLink else { return }
        guard requests120Hz else {
            displayManager?.preferredDisplayCriteria = nil
            displayLink.preferredFrameRateRange = .default
            return
        }
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: kCMVideoCodecType_HEVC,
            width: 1920,
            height: 1080,
            extensions: nil,
            formatDescriptionOut: &format
        )
        if let format {
            displayManager?.preferredDisplayCriteria = AVDisplayCriteria(refreshRate: requestedRate, formatDescription: format)
        }
        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: requestedRate, maximum: requestedRate, preferred: requestedRate)
    }

    @objc private func tick(_ link: CADisplayLink) {
        onTick(link.timestamp)

        // The step comes from the clock, so a faster or uneven display can't
        // change how often the bar moves.
        let first = firstTimestamp ?? link.targetTimestamp
        firstTimestamp = first
        let step = Int((link.targetTimestamp - first) * Self.updatesPerSecond)
        guard step != lastStep else { return }
        lastStep = step

        // Back and forth, so there's no jump at the edge.
        let travel = max(bounds.width - Self.barWidth, 1)
        let distance = (CGFloat(step) * Self.pointsPerStep).truncatingRemainder(dividingBy: travel * 2)
        let offset = distance <= travel ? distance : travel * 2 - distance

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bar.position.x = Self.barWidth / 2 + offset
        CATransaction.commit()
    }
}
