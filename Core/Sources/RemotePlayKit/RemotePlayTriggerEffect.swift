// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation

/// One adaptive trigger's effect as the console sends it for a DualSense: a
/// mode byte and ten parameter bytes.
public struct RemotePlayTriggerEffect: Equatable, Sendable {
    public var mode: UInt8
    public var parameters: [UInt8]

    public init(mode: UInt8, parameters: [UInt8]) {
        self.mode = mode
        self.parameters = parameters + Array(repeating: 0, count: max(0, 10 - parameters.count))
    }

    /// What the trigger should do, in the terms Apple's controller API takes.
    /// Positions and strengths run 0 to 1; the ten zones run from the
    /// trigger's rest to fully pulled.
    public enum Action: Equatable, Sendable {
        case off
        /// Resists from a position on.
        case feedback(start: Float, strength: Float)
        /// Resists by zone.
        case zonedFeedback(strengths: [Float])
        /// Resists between two positions, then gives: a gun's trigger.
        case weapon(start: Float, end: Float, strength: Float)
        /// Buzzes from a position on.
        case vibration(start: Float, amplitude: Float, frequency: Float)
        /// Buzzes by zone.
        case zonedVibration(amplitudes: [Float], frequency: Float)
    }

    /// Reads the DualSense's effect bytes. Modes this doesn't know turn the effect off.
    public var action: Action {
        let p = parameters
        func zones(mask: UInt16, packed: UInt32) -> [Float] {
            (0..<10).map { zone in
                mask & (1 << UInt16(zone)) == 0 ? 0 : Float(((packed >> UInt32(zone * 3)) & 0x7) + 1) / 8
            }
        }
        let mask = UInt16(p[0]) | UInt16(p[1]) << 8
        let packed = UInt32(p[2]) | UInt32(p[3]) << 8 | UInt32(p[4]) << 16 | UInt32(p[5]) << 24
        switch mode {
        case 0x01:
            return p[1] == 0 ? .off : .feedback(start: Float(p[0]) / 255, strength: Float(p[1]) / 255)
        case 0x02:
            return p[2] == 0 ? .off : .weapon(start: Float(p[0]) / 255, end: Float(p[1]) / 255, strength: Float(p[2]) / 255)
        case 0x06:
            return p[1] == 0 ? .off : .vibration(start: Float(p[2]) / 255, amplitude: Float(p[1]) / 255, frequency: Float(p[0]) / 255)
        case 0x21:
            return mask == 0 ? .off : .zonedFeedback(strengths: zones(mask: mask, packed: packed))
        case 0x25:
            // Two bits of the mask mark where the resistance starts and ends.
            let marked = (0..<10).filter { mask & (1 << UInt16($0)) != 0 }
            guard let start = marked.first, let end = marked.last, start != end else { return .off }
            return .weapon(start: Float(start) / 9, end: Float(end) / 9, strength: Float(p[2] + 1) / 8)
        case 0x26:
            return mask == 0 ? .off : .zonedVibration(amplitudes: zones(mask: mask, packed: packed), frequency: Float(p[8]) / 255)
        default:
            return .off
        }
    }
}
