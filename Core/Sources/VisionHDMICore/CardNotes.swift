// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
/// What to write down each time the capture viewer looks for its card. It
/// looks whenever a camera is plugged in or unplugged, so the same answer
/// comes many times over: each is written once.
public struct CardNotes: Sendable, Equatable {
    /// What a look that found no card is worth writing.
    public enum Gone: Sendable, Equatable {
        /// A card that was there has gone.
        case unplugged
        /// There has been none since the viewer opened.
        case noCard
    }

    /// The card last written down, by its ID.
    private var notedCard: String?
    private var notedNoCard = false

    public init() {}

    /// A look found no card. What to write, or nil when it has been written already.
    public mutating func gone() -> Gone? {
        defer {
            notedCard = nil
            notedNoCard = true
        }
        if notedCard != nil { return .unplugged }
        if !notedNoCard { return .noCard }
        return nil
    }

    /// A look found this card. True when it is to be written: it is not the
    /// one written last, or it went away in between.
    public mutating func found(_ id: String) -> Bool {
        guard notedCard != id else { return false }
        notedCard = id
        notedNoCard = false
        return true
    }
}
