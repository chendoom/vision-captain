// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Synchronization

/// Hands one worker the newest item only. An item offered while the worker is
/// busy waits in a single slot, and a newer one replaces it there, so a worker
/// slower than its source holds at most two items: the one it is working on and
/// the one waiting. Nothing queues behind it.
///
/// The work runs on `queue`, one item at a time. At most one block of this
/// type's is ever on the queue, so other work put on the same queue runs
/// between items and is never kept behind a backlog.
public final class NewestOnly<Item: Sendable>: Sendable {
    private struct State {
        var isOn = false
        var waiting: Item?
        /// A block is on the queue, or the work is running.
        var isScheduled = false
    }

    private let state = Mutex(State())
    private let queue: DispatchQueue
    private let work: @Sendable (Item) -> Void

    /// - Parameter work: Called on `queue` with each item taken from the slot.
    public init(queue: DispatchQueue, work: @escaping @Sendable (Item) -> Void) {
        self.queue = queue
        self.work = work
    }

    /// Whether items are being taken. False again as soon as `stop()` returns,
    /// so work under way can check it before it reports a result.
    public var isOn: Bool { state.withLock { $0.isOn } }

    public func start() {
        state.withLock { $0.isOn = true }
    }

    /// Takes effect at once, from any thread: the waiting item is let go and no
    /// further work begins. Work already under way finishes by itself.
    public func stop() {
        state.withLock {
            $0.isOn = false
            $0.waiting = nil
        }
    }

    /// The newest item. It replaces one still waiting.
    public func offer(_ item: Item) {
        let schedule = state.withLock { state -> Bool in
            guard state.isOn else { return false }
            state.waiting = item
            guard !state.isScheduled else { return false }
            state.isScheduled = true
            return true
        }
        if schedule { queue.async { [self] in runOne() } }
    }

    private func runOne() {
        let item = state.withLock { state -> Item? in
            let item = state.isOn ? state.waiting : nil
            state.waiting = nil
            if item == nil { state.isScheduled = false }
            return item
        }
        guard let item else { return }
        work(item)
        // An item that came during the work goes next, after anything else
        // already on the queue.
        let again = state.withLock { state -> Bool in
            if state.isOn, state.waiting != nil { return true }
            state.waiting = nil
            state.isScheduled = false
            return false
        }
        if again { queue.async { [self] in runOne() } }
    }
}
