// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct JourneyTests {
    let catalogue = Catalogue.builtIn

    // MARK: Route steps

    @Test func routeStepsSayWhereTheyHappen() throws {
        let ours = try #require(catalogue.route("ps5-vision-captain"))
        #expect(ours.steps.first?.place == .console)
        #expect(ours.steps[1].place == .headset)
        #expect(ours.steps.last?.place == nil)
        let throughMac = try #require(catalogue.route("capture-mac-display"))
        #expect(throughMac.steps.contains { $0.place == .mac })
    }

    @Test func anUnknownPlaceKeepsTheStep() throws {
        let edited = try Catalogue.decode(CatalogueFile.edited { object in
            var routes = object["routes"] as? [[String: Any]] ?? []
            var steps = routes[0]["steps"] as? [[String: Any]] ?? []
            steps[0]["place"] = "garden"
            routes[0]["steps"] = steps
            object["routes"] = routes
        })
        #expect(edited.routes.count == catalogue.routes.count)
        #expect(edited.routes[0].steps[0].place == nil)
    }

    // MARK: Goals

    private func connected(_ answers: PersonAnswers = PersonAnswers()) -> SetupFacts {
        var facts = SetupFacts(mac: sampleMac(virtualDisplay: true), headset: sampleHeadset(), answers: answers)
        facts.answers.wants = []
        return facts
    }

    private func route(_ advice: GoalAdvice) -> String? {
        if case .tryRoute(let route, _) = advice { return route.id }
        return nil
    }

    @Test func playingPS5StartsWithSomethingFree() {
        let advice = goalAdvice(for: .ps5, facts: connected(), catalogue: catalogue)
        #expect(route(advice) == "ps5-vision-captain")
        if case .tryRoute(_, let isFirst) = advice { #expect(isFirst) }
    }

    @Test func choosingAGoalNeedsNoOtherAnswers() {
        // Nothing owned and nothing wanted: the choice itself is the answer.
        for target in PlayTarget.allCases {
            #expect(route(goalAdvice(for: target, facts: connected(), catalogue: catalogue)) != nil, "\(target)")
        }
    }

    @Test func macGamesUseMacVirtualDisplay() {
        #expect(route(goalAdvice(for: .macGames, facts: connected(), catalogue: catalogue)) == "mac-games-virtual-display")
    }

    @Test func notGoodEnoughMovesToTheNextWay() throws {
        // Vision Captain's own Remote Play is the PS5's only free way now, so this
        // is a catalogue with a second free way below it.
        var answers = PersonAnswers()
        answers.pathTrials["ps5-vision-captain"] = PathTrial(tried: true, goodEnough: false)
        let advice = goalAdvice(for: .ps5, facts: connected(answers), catalogue: try CatalogueFile.withAFreeWayBelowThePS5sBest())
        #expect(route(advice) == CatalogueFile.wayBelowID)
        if case .tryRoute(_, let isFirst) = advice { #expect(!isFirst) }
    }

    @Test func afterEveryFreeWayItSaysWhatToBuy() {
        var answers = PersonAnswers()
        answers.pathTrials["ps5-vision-captain"] = PathTrial(tried: true, goodEnough: false)
        guard case .buy(let purchase) = goalAdvice(for: .ps5, facts: connected(answers), catalogue: catalogue) else {
            Issue.record("Expected something to buy")
            return
        }
        #expect(purchase.id == "capture-card")
    }

    @Test func goodEnoughIsAllSet() {
        var answers = PersonAnswers()
        answers.pathTrials["mac-games-virtual-display"] = PathTrial(tried: true, goodEnough: true)
        guard case .allSet(let found) = goalAdvice(for: .macGames, facts: connected(answers), catalogue: catalogue) else {
            Issue.record("Expected all set")
            return
        }
        #expect(found?.id == "mac-games-virtual-display")
    }

    @Test func oneGoalIgnoresTheOthers() {
        // A PS5 path that was good enough says nothing about Xbox.
        var answers = PersonAnswers(wants: [.ps5, .xbox])
        answers.pathTrials["ps5-vision-captain"] = PathTrial(tried: true, goodEnough: true)
        #expect(route(goalAdvice(for: .xbox, facts: connected(answers), catalogue: catalogue)) == "xbox-portal")
    }
}
