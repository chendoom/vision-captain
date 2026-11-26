// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// The Mac app's one screen: the picture of the home, a card for each platform,
// and the one thing to do next. The first job is getting both apps running:
// the Mac shows its code only once Vision HDMI is open in the Vision Pro.

/// The platforms in the order the one screen lists them: consoles first, then
/// this Mac, then the cloud.
public let platformOrder: [PlayTarget] = [.ps5, .xbox, .macGames, .geforceNow]

/// The platforms the person plays, in `platformOrder`. Mac games are always
/// there, because this Mac is.
public func playedPlatforms(_ answers: PersonAnswers) -> [PlayTarget] {
    platformOrder.filter { $0 == .macGames || answers.wants.contains($0) }
}

/// The platform tabs: those you play that work now, in `platformOrder`, then
/// those coming soon, such as PS5, so the ones you can open come first.
public func platformTabs(_ answers: PersonAnswers, comingSoon: Set<PlayTarget>) -> [PlayTarget] {
    // A platform that's coming soon isn't shown at all until it comes (decided 18 Nov 2026).
    playedPlatforms(answers).filter { !comingSoon.contains($0) }
}

/// Where the two apps are with each other, as the next step reads it.
public struct LinkSituation: Sendable, Equatable {
    public enum HeadsetApp: Sendable, Equatable {
        /// Vision HDMI isn't open in a Vision Pro this Mac can see.
        case notSeen
        /// It's open and not connected. `hasKey` when it holds a saved pairing.
        case seen(hasKey: Bool)
        case connected
    }

    public var headsetApp: HeadsetApp
    /// This Mac holds a saved pairing, so a Vision Pro with its own can reconnect.
    public var macIsPaired: Bool
    /// True once a Vision Pro with a saved pairing has had its few seconds to
    /// reconnect by itself. Until then the code would only get in the way.
    public var reconnectHadItsChance: Bool
    /// Why the link isn't working, when it knows.
    public var failure: LinkFailure?

    public init(headsetApp: HeadsetApp, macIsPaired: Bool, reconnectHadItsChance: Bool = false, failure: LinkFailure? = nil) {
        self.headsetApp = headsetApp
        self.macIsPaired = macIsPaired
        self.reconnectHadItsChance = reconnectHadItsChance
        self.failure = failure
    }
}

/// The one thing to do next while getting connected, in order: get both apps
/// running, then test the Wi-Fi. After that there's no single next step: each
/// platform's card lists its own ways to improve. See `improvements(for:)`.
public enum OneScreenStep: Sendable, Equatable {
    /// Something only the person can fix, such as Local Network access.
    case fixLink(LinkFailure)
    case openHeadsetApp
    /// The Vision Pro is open with a saved pairing, and reconnecting by itself.
    case reconnecting
    /// The same code shows on both; the person says on each that they match.
    case compareCodes
    /// `again` when there was a result, but it's from a connection no longer in use.
    case testNetwork(again: Bool)

    /// Failures the next step stops at. Others, such as a pairing that was stopped, belong
    /// to the step they happened in, or retry by themselves.
    static let blocking: Set<LinkFailure> = [.localNetworkDenied, .keyStorageFailed, .versionMismatch, .couldNotStartPairing]
}

/// Nil once both apps are connected and the Wi-Fi is tested.
public func oneScreenStep(link: LinkSituation, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue) -> OneScreenStep? {
    if let failure = link.failure, OneScreenStep.blocking.contains(failure) { return .fixLink(failure) }
    switch link.headsetApp {
    case .notSeen:
        return .openHeadsetApp
    case .seen(let hasKey):
        return hasKey && link.macIsPaired && !link.reconnectHadItsChance ? .reconnecting : .compareCodes
    case .connected:
        break
    }
    if findings.network == nil { return .testNetwork(again: facts.testResults.network != nil) }
    return nil
}

/// What the next step says, and where to look.
public struct OneScreenStepWords: Sendable, Equatable {
    public let place: StepPlace
    public let title: String
    public let text: String
    public let helpTitle: String?
    public let help: String?
}

public func oneScreenStepWords(_ step: OneScreenStep, catalogue: Catalogue) -> OneScreenStepWords {
    func words(_ place: StepPlace, _ title: ScreenText, _ text: String, help: (ScreenText, ScreenText)? = nil) -> OneScreenStepWords {
        OneScreenStepWords(place: place, title: catalogue.text(title), text: text, helpTitle: help.map { catalogue.text($0.0) }, help: help.map { catalogue.text($0.1) })
    }
    let seconds = plainNumber(catalogue.networkTest.durationSeconds)
    switch step {
    case .fixLink(let failure):
        return words(.mac, .oneFixLinkTitle, failure.message(in: catalogue))
    case .openHeadsetApp:
        return words(.headset, .oneOpenTitle, catalogue.text(.oneOpenText), help: (.oneOpenHelpTitle, .oneOpenHelp))
    case .reconnecting:
        return words(.headset, .oneReconnectTitle, catalogue.text(.oneReconnectOrPair))
    case .compareCodes:
        return words(.both, .onePairTitle, catalogue.text(.onePairText), help: (.oneCodeHelpTitle, .oneCodeHelp))
    case .testNetwork(let again):
        return words(.both, again ? .oneTestAgainTitle : .oneTestTitle, catalogue.text(again ? .oneTestAgainText : .oneTestText, value: seconds))
    }
}
