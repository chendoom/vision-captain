// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

/// How the person last had the viewer's picture and screen, kept between
/// openings and launches: the curve was forgotten each time (decided 26 Nov
/// 2026; until then Curved, 3D and Smooth motion started off at each opening).
public struct ViewerLook: Codable, Equatable, Sendable {
    public var curved = false
    /// How much Curved bends, in radians. Nil is the viewer's own starting curve.
    public var curve: Double?
    public var threeD = false
    /// How far 3D stands out, 0.1 to 1. Nil is the viewer's own start.
    public var strength: Double?
    public var smooth = false
    /// The capture card's picture size, as its id. Nil is the card's own best.
    public var sizeID: String?

    public init() {}

    /// A file from before a field was added reads as that field's default.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        curved = try values.decodeIfPresent(Bool.self, forKey: .curved) ?? false
        curve = try values.decodeIfPresent(Double.self, forKey: .curve)
        threeD = try values.decodeIfPresent(Bool.self, forKey: .threeD) ?? false
        strength = try values.decodeIfPresent(Double.self, forKey: .strength)
        smooth = try values.decodeIfPresent(Bool.self, forKey: .smooth) ?? false
        sizeID = try values.decodeIfPresent(String.self, forKey: .sizeID)
    }

    /// The saved curve kept inside what the screen can do, or `start` when
    /// none was saved or it isn't a number.
    public func curve(in range: ClosedRange<Double>, start: Double) -> Double {
        guard let curve, curve.isFinite else { return start }
        return min(max(curve, range.lowerBound), range.upperBound)
    }

    /// The saved 3D strength inside 0.1 to 1, or `start`.
    public func strength(start: Double) -> Double {
        guard let strength, strength.isFinite else { return start }
        return min(max(strength, 0.1), 1)
    }
}
