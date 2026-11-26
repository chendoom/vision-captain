// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// Which way suits a platform, from what's known. Pure functions of the facts,
// like the guidance rules, so the screen can't drift from them and every answer
// can be tested.

// MARK: - Goals

/// What to do for one thing the person wants to play.
public enum GoalAdvice: Sendable, Equatable {
    /// Walk through this route. `isFirst` is false once something else was tried.
    case tryRoute(RouteAdvice, isFirst: Bool)
    /// Everything free has been tried. This purchase is next.
    case buy(Purchase)
    /// A route was good enough. Nil if none of this goal's routes was.
    case allSet(RouteAdvice?)
}

/// The one thing to do next for this goal, from the same rules as the rest of the
/// guidance. Choosing "Play PS5" says they have a PS5, and having finished setup
/// says they have a Mac and a headset, so the rules don't ask.
public func goalAdvice(for target: PlayTarget, facts: SetupFacts, catalogue: Catalogue) -> GoalAdvice {
    let focused = goalFacts(for: target, facts: facts)
    let guidance = makeGuidance(facts: focused, catalogue: catalogue)
    let routes = guidance.readyNow + guidance.needsSomething
    let tried = routes.contains { focused.answers.pathTrials[$0.id]?.tried == true }

    switch guidance.nextStep.kind {
    case .tryFree:
        let first = guidance.nextStep.routeIDs.lazy.compactMap { id in routes.first { $0.id == id } }.first
        if let first { return .tryRoute(first, isFirst: !tried) }
    case .buy:
        if let purchase = guidance.nextStep.purchase { return .buy(purchase) }
    case .allSet, .chooseWhatToPlay, .confirmOwnership:
        break
    }
    let goodEnough = routes.first { route in
        let trial = focused.answers.pathTrials[route.id]
        return trial?.tried == true && trial?.goodEnough == true
    }
    return .allSet(goodEnough)
}

/// The facts as one goal sees them: only this goal is wanted, and its console,
/// the Mac and the headset are owned.
public func goalFacts(for target: PlayTarget, facts: SetupFacts) -> SetupFacts {
    var focused = facts
    focused.answers.wants = [target]
    focused.answers.ownsMac = true
    focused.answers.ownsHeadset = true
    if let console = target.console {
        focused.answers.markOwned(console)
    }
    return focused
}

/// One route's steps and checks, as one goal sees them.
public func routeAdvice(_ routeID: String, for target: PlayTarget, facts: SetupFacts, catalogue: Catalogue) -> RouteAdvice? {
    let guidance = makeGuidance(facts: goalFacts(for: target, facts: facts), catalogue: catalogue)
    return (guidance.readyNow + guidance.needsSomething).first { $0.id == routeID }
}
