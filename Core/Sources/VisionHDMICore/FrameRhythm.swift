// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// Smooth motion, the capture viewer's frame generation (decided 19 Nov 2026,
// from P5M's idea). A console sends 60 frames a second over HDMI whatever the
// game runs at: a 30 fps game sends each picture twice. This tells the real
// frames from the repeats, from a small grid of brightness samples per frame,
// and says when to make an in-between frame: between two real frames that are
// two frames apart (a 30 fps rhythm), unless the picture changed so much that
// it's a new scene, where an in-between frame would smear.
//
// Apple's interpolation on visionOS makes evenly spaced frames, so only the
// two-apart rhythm, the common 30 fps case, gets one; other rhythms pass through.

public struct FrameRhythm: Sendable {
    public enum Verdict: Sendable, Equatable {
        /// The same picture as the last frame: hold what's shown.
        case repeated
        /// A new picture, `framesApart` frames after the last new one.
        /// `makeBetween` when a frame should be made between the two.
        case new(framesApart: Int, makeBetween: Bool)
    }

    /// Mean difference per sample, out of 255, below which a frame repeats the last.
    public static let repeatLimit = 0.5
    /// Mean difference per sample above which it's a new scene.
    public static let sceneCutLimit = 48.0

    private var last: [UInt8]?
    private var repeatsSinceNew = 0

    public init() {}

    /// Judges the next frame from its brightness samples, always the same grid.
    public mutating func next(_ samples: [UInt8]) -> Verdict {
        guard let last, last.count == samples.count, !samples.isEmpty else {
            self.last = samples
            repeatsSinceNew = 0
            return .new(framesApart: 1, makeBetween: false)
        }
        let difference = Self.meanDifference(last, samples)
        if difference < Self.repeatLimit {
            repeatsSinceNew += 1
            return .repeated
        }
        let apart = repeatsSinceNew + 1
        repeatsSinceNew = 0
        self.last = samples
        return .new(framesApart: apart, makeBetween: apart == 2 && difference < Self.sceneCutLimit)
    }

    /// Forgets the last frame, as after a change of picture size.
    public mutating func reset() {
        last = nil
        repeatsSinceNew = 0
    }

    static func meanDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var total = 0
        for index in a.indices {
            total += abs(Int(a[index]) - Int(b[index]))
        }
        return Double(total) / Double(a.count)
    }
}
