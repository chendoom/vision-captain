// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation

/// Owns the lifetime of one object made by the core, so that no call can
/// reach it while it is being destroyed, or afterwards.
///
/// Every call into the object goes through `use`, which holds a claim on it
/// for as long as the call runs. `close` first refuses new claims, then waits
/// for the calls already inside to return, and only then destroys the object.
/// Callers need no order of their own: a call that comes too late is skipped.
///
/// Calls run side by side; only the claim and its release take the lock.
/// `close` blocks its thread while it waits, so call it off the main thread.
final class NativeLifetime: @unchecked Sendable {
    // `address`, `claims` and `isClosing` are only touched holding `condition`.
    private let condition = NSCondition()
    private var address: UInt = 0
    private var claims = 0
    private var isClosing = false

    /// Takes charge of the object. Call it once, before any `use`.
    func hold(_ address: UInt) {
        condition.lock()
        self.address = address
        condition.unlock()
    }

    /// Runs `body` with the object's address, unless there is none or it is
    /// closing; then `body` is not run and the result is nil.
    func use<Result>(_ body: (UInt) -> Result) -> Result? {
        condition.lock()
        guard address != 0, !isClosing else {
            condition.unlock()
            return nil
        }
        claims += 1
        let held = address
        condition.unlock()
        defer {
            condition.lock()
            claims -= 1
            if claims == 0 { condition.broadcast() }
            condition.unlock()
        }
        return body(held)
    }

    /// Destroys the object once no call is inside it. Only the first call
    /// does anything; it returns true once `destroy` has run. Must not be
    /// called from inside `use`.
    @discardableResult
    func close(_ destroy: (UInt) -> Void) -> Bool {
        condition.lock()
        guard address != 0, !isClosing else {
            condition.unlock()
            return false
        }
        isClosing = true
        while claims > 0 { condition.wait() }
        let held = address
        address = 0
        condition.unlock()
        destroy(held)
        return true
    }
}
