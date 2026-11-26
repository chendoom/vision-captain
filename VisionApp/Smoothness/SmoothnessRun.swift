// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Observation
import QuartzCore
import VisionHDMICore

/// One run of the smoothness test: measure the usual rate, ask for 120 Hz, measure
/// again, then ask the person how it looked.
@MainActor
@Observable
final class SmoothnessRun {
    enum Stage: Equatable {
        case ready, measuringUsual, asking, measuringRequest, rating, finished
    }

    private(set) var stage = Stage.ready
    /// From the catalogue, set when the run begins.
    private(set) var settings = TestSettings.Smoothness()
    private(set) var rateBeforeHz: Double?
    private(set) var rateAfterHz: Double?
    /// False when the headset says it won't change rates for apps right now.
    private(set) var rateMatchingAllowed: Bool?
    var requests120Hz = false

    @ObservationIgnored private var stageStart: CFTimeInterval?
    @ObservationIgnored private var timestamps: [CFTimeInterval] = []

    var showsBar: Bool {
        stage != .ready && stage != .finished
    }

    func begin(settings: TestSettings.Smoothness) {
        self.settings = settings
        requests120Hz = false
        rateBeforeHz = nil
        rateAfterHz = nil
        move(to: .measuringUsual)
    }

    func rateMatchingKnown(_ allowed: Bool) {
        rateMatchingAllowed = allowed
    }

    private func move(to next: Stage) {
        stage = next
        stageStart = nil
        timestamps = []
    }

    /// Runs on every display tick.
    func tick(_ timestamp: CFTimeInterval) {
        guard stage == .measuringUsual || stage == .asking || stage == .measuringRequest else { return }
        let start = stageStart ?? timestamp
        stageStart = start
        let elapsed = timestamp - start
        timestamps.append(timestamp)

        switch stage {
        case .measuringUsual where elapsed >= settings.measureSeconds:
            rateBeforeHz = Self.rateHz(from: timestamps)
            requests120Hz = true
            move(to: .asking)
        case .asking where elapsed >= settings.settleSeconds:
            move(to: .measuringRequest)
        case .measuringRequest where elapsed >= settings.measureSeconds:
            rateAfterHz = Self.rateHz(from: timestamps)
            move(to: .rating)
        default:
            break
        }
    }

    /// The real rate, from the typical gap between ticks. Using the middle gap
    /// means an occasional late tick doesn't count as a slower display.
    private static func rateHz(from timestamps: [CFTimeInterval]) -> Double? {
        guard timestamps.count > 1 else { return nil }
        let gaps = zip(timestamps.dropFirst(), timestamps).map { $0 - $1 }
        let typical = NetworkTestMath.percentile(gaps, 0.5)
        return typical > 0 ? 1 / typical : nil
    }

    /// Ends the run with the person's rating.
    func finish(rating: SmoothnessRating, toleranceHz: Double) -> SmoothnessResult {
        requests120Hz = false
        move(to: .finished)
        let reached = rateAfterHz.map { abs($0 - settings.requestedRateHz) <= toleranceHz } ?? false
        return SmoothnessResult(
            measuredRateBeforeHz: rateBeforeHz,
            measuredRateAfterHz: rateAfterHz,
            reached120Hz: reached,
            personRating: rating
        )
    }

    func reset() {
        requests120Hz = false
        move(to: .ready)
    }
}
