// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
/// Counts the times something has been started afresh, so work begun before
/// the latest can tell it is out of date. Work takes the number when it begins
/// and checks it when it has a result: after a restart the number has moved on
/// and the result is let go. The capture viewer counts its openings and
/// closings this way, and Smooth motion its changes of picture size.
public struct Generation: Sendable, Equatable {
    /// The current one's number.
    public private(set) var number = 0

    public init() {}

    /// Starts a new one, which puts everything begun before it out of date.
    /// Returns the new number.
    @discardableResult
    public mutating func advance() -> Int {
        number += 1
        return number
    }

    /// False for a number taken before the last `advance`.
    public func isCurrent(_ number: Int) -> Bool {
        number == self.number
    }
}
