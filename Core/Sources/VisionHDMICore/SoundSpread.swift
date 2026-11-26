// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

/// Where the sound's two points sit around the picture, when it's set to come
/// from the picture's left and right edges and then moved by hand (decided 20
/// Nov 2026). The defaults are the edges themselves, halfway up.
public struct SoundSpread: Codable, Equatable, Sendable {
    /// How far apart the two are, as a share of the picture's width: 0 is one
    /// point in its middle, 1 its edges, 2 twice as wide.
    public var width = 1.0
    /// How far above the picture's middle, as a share of its height: 0.5 is
    /// its top edge, -0.5 its bottom, and 1 half a picture above the top.
    public var height = 0.0
    /// How far towards the person from the picture's surface, in metres.
    /// Below zero is behind it.
    public var depth = 0.0

    public static let widthRange = 0.0...2.0
    public static let heightRange = -1.0...1.0
    public static let depthRange = -1.0...1.0

    public init() {}

    /// The two points on a picture of this size, in its own measure, from its
    /// top left corner with y running down.
    public func points(pictureWidth: Double, pictureHeight: Double) -> (left: (x: Double, y: Double), right: (x: Double, y: Double)) {
        let middleX = pictureWidth / 2
        let y = pictureHeight / 2 - height * pictureHeight
        let half = width * pictureWidth / 2
        return ((middleX - half, y), (middleX + half, y))
    }

    /// Settings move in steps this big, so a drag lands on round figures.
    public static let step = 0.05

    private static func stepped(_ value: Double, in range: ClosedRange<Double>) -> Double {
        min(max((value / step).rounded() * step, range.lowerBound), range.upperBound)
    }

    /// A dot dragged on a drawing of the picture from the front, to a place
    /// measured from the picture's top left corner with y running down: how
    /// far from its middle sets the width, for both sides alike, and how far
    /// up sets the height.
    public mutating func moveFront(toX x: Double, y: Double, pictureWidth: Double, pictureHeight: Double) {
        guard pictureWidth > 0, pictureHeight > 0 else { return }
        width = Self.stepped(abs(x - pictureWidth / 2) / (pictureWidth / 2), in: Self.widthRange)
        height = Self.stepped((pictureHeight / 2 - y) / pictureHeight, in: Self.heightRange)
    }

    /// A dot dragged on a drawing of the picture from above: `x` along the
    /// picture from its left end sets the width, and `nearer`, in metres
    /// toward the person from the picture, the depth.
    public mutating func moveFromAbove(toX x: Double, nearer: Double, pictureWidth: Double) {
        guard pictureWidth > 0 else { return }
        width = Self.stepped(abs(x - pictureWidth / 2) / (pictureWidth / 2), in: Self.widthRange)
        depth = Self.stepped(nearer, in: Self.depthRange)
    }

    /// Such as "100%".
    public var widthWords: String { "\(Int((width * 100).rounded()))%" }
    /// Above the middle as a share of the picture's height, such as "+20%"; nil in the middle.
    public var heightWords: String? {
        let percent = Int((height * 100).rounded())
        return percent == 0 ? nil : (percent > 0 ? "+\(percent)%" : "\(percent)%")
    }
    /// Such as "30 cm" towards the person, or "-20 cm" behind the picture.
    public var depthWords: String { "\(Int((depth * 100).rounded())) cm" }
}
