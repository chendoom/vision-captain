// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.

/// Remembers a stop that was asked for while a game was still starting.
///
/// Starting can take half a minute: waiting for the console to answer, waking
/// it, connecting. For all of that time there is no session to tell to leave,
/// so a stop (the viewer closing, the Stop button) has nothing to act on. It is
/// kept here, and whoever is starting asks at each step whether to go on.
public struct PlayStart: Sendable, Equatable {
    public private(set) var isStarting = false
    public private(set) var stopWasAsked = false

    public init() {}

    /// A game begins to start. A stop asked for earlier is forgotten.
    public mutating func begin() {
        isStarting = true
        stopWasAsked = false
    }

    /// A stop is asked for. True when it was kept for the start under way;
    /// false when nothing is starting, so the caller acts on it another way.
    public mutating func stop() -> Bool {
        guard isStarting else { return false }
        stopWasAsked = true
        return true
    }

    /// Asked between the steps of starting: true when it should give up now.
    public var shouldGiveUp: Bool { isStarting && stopWasAsked }

    /// Starting is over, with a session or without. True when a stop was
    /// asked for meanwhile: a session that did start must be closed at once.
    public mutating func finish() -> Bool {
        defer {
            isStarting = false
            stopWasAsked = false
        }
        return isStarting && stopWasAsked
    }
}

/// Counts the things under way that make the screen wait, so that one of them
/// ending doesn't say the others have.
public struct BusyCount: Sendable, Equatable {
    private var count = 0

    public init() {}

    public var isBusy: Bool { count > 0 }

    public mutating func begin() { count += 1 }

    public mutating func end() { count = max(0, count - 1) }
}

/// Decides whether a game the console refused as "in use" is tried again.
///
/// For some seconds after a game is stopped the PS5 still counts it as going,
/// and turns a new one away as already in use: Play straight after Stop took
/// several presses (found in play, 26 Nov 2026). So a refusal of that kind
/// soon after our own stop is tried again by itself, a limited number of times.
public struct LettingGo: Sendable {
    /// How long after a stop an "in use" refusal is taken to be our own last game.
    public static let seconds = 30
    /// How many tries it gets.
    public static let mostTries = 10

    private var leftAt: ContinuousClock.Instant?
    public private(set) var tries = 0

    public init() {}

    /// The person stopped a game that was playing.
    public mutating func left(at now: ContinuousClock.Instant = .now) { leftAt = now }

    /// A game reached playing: whatever was being let go has gone.
    public mutating func playing() { tries = 0 }

    /// A game ended. True when it should be started again by itself: the
    /// console said it was in use, soon after our own stop, and the tries
    /// haven't run out. Each true counts as a try.
    public mutating func shouldTryAgain(consoleInUse: Bool, now: ContinuousClock.Instant = .now) -> Bool {
        guard consoleInUse, tries < Self.mostTries, let leftAt, now - leftAt < .seconds(Self.seconds) else { return false }
        tries += 1
        return true
    }
}

/// Which way a game reaches the console.
public enum PlayRoute: Sendable, Equatable {
    /// The console answers on this network.
    case atHome
    /// It doesn't: through PlayStation Network, which needs the sign-in.
    case overInternet
    /// It doesn't answer here, and nobody is signed in to go the other way.
    case needsSignIn

    public static func choose(answersHere: Bool, signedIn: Bool) -> PlayRoute {
        if answersHere { return .atHome }
        return signedIn ? .overInternet : .needsSignIn
    }
}
