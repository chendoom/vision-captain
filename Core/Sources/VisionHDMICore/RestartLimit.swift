// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
/// How often something that has stopped may be started again. A restart that
/// doesn't take is asked for again at once by whatever noticed it had
/// stopped, and each try can shut out everything else: a rumble engine made
/// again on every message left no room for the controller's presses (25 Nov
/// 2026). So only a few tries are allowed in any stretch of time, and the
/// rest are refused until the oldest has aged out. Times are seconds on any
/// one clock.
public struct RestartLimit: Sendable, Equatable {
    public let most: Int
    public let seconds: Double
    /// When the tries still counted were made, oldest first.
    private var tries: [Double] = []
    /// Tries refused since the last `takeRefused`.
    private var refused = 0

    /// Three tries in any ten seconds, unless said otherwise.
    public init(most: Int = 3, seconds: Double = 10) {
        self.most = most
        self.seconds = seconds
    }

    /// True if a restart may go ahead now, which counts it as a try.
    public mutating func allows(now: Double) -> Bool {
        tries.removeAll { now - $0 >= seconds }
        guard tries.count < most else {
            refused += 1
            return false
        }
        tries.append(now)
        return true
    }

    /// Tries refused since the last call, for a log.
    public mutating func takeRefused() -> Int {
        defer { refused = 0 }
        return refused
    }
}
