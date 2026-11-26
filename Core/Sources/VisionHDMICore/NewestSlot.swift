// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Synchronization

/// One place for the newest item on its way to a consumer that takes them when
/// it can, such as a frame waiting for the main thread. A newer item replaces
/// one still waiting, so a consumer slower than its source holds one item at
/// most and never falls behind. Unlike `NewestOnly`, the caller arranges the
/// consumer's turn itself: `put` says when one is needed.
public final class NewestSlot<Item: Sendable>: Sendable {
    private let held = Mutex<Item?>(nil)

    public init() {}

    /// Puts the newest item in the slot, in place of any still waiting. True
    /// when nothing was waiting, so the consumer must be asked to `take`;
    /// false when a turn is already on its way and will find this item.
    public func put(_ item: Item) -> Bool {
        held.withLock { held in
            defer { held = item }
            return held == nil
        }
    }

    /// The waiting item, which leaves the slot. Nil when it has been taken or cleared.
    public func take() -> Item? {
        held.withLock { held in
            defer { held = nil }
            return held
        }
    }

    /// Lets the waiting item go, as when the consumer stops.
    public func clear() {
        held.withLock { $0 = nil }
    }
}
