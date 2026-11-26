// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct TierTests {
    let catalogue = Catalogue.builtIn

    private func network(_ worst: Double) -> NetworkTestResult {
        NetworkTestResult(averageMbps: worst * 1.3, worstSecondMbps: worst, medianRoundTripMs: 12, jitterMs: 20, durationSeconds: 10)
    }

    private var facts: SetupFacts {
        SetupFacts(mac: sampleMac(virtualDisplay: true), headset: sampleHeadset())
    }

    private func here(_ positions: [TierPosition]) -> Int? {
        positions.first { $0.status == .youAreHere }?.number
    }

    @Test func everyWayToPlayHasTiers() {
        for target in PlayTarget.allCases {
            #expect(catalogue.tiers(for: target).count >= 2, "\(target)")
        }
        #expect(catalogue.tiers(for: .ps5) == catalogue.ladder)
    }

    @Test func everyTierHasShortWordsForItsCard() {
        for target in PlayTarget.allCases {
            for rung in catalogue.tiers(for: target) {
                #expect(rung.quality?.isEmpty == false, "\(rung.id)")
                #expect(rung.cost?.isEmpty == false, "\(rung.id)")
            }
        }
    }

    @Test func aNewPersonStartsOnTheBestFreeTier() throws {
        for target in [PlayTarget.xbox, .macGames] {
            let positions = tierPositions(for: target, facts: facts, findings: TestFindings(), catalogue: catalogue)
            #expect(here(positions) == 1, "\(target)")
            #expect(positions[1].status == .next, "\(target)")
        }
        // The PS5's one free tier is Vision Captain's own Remote Play, its first, so
        // that's where a new person stands, with a capture card next (decided 26 Nov 2026).
        let ps5 = tierPositions(for: .ps5, facts: facts, findings: TestFindings(), catalogue: catalogue)
        #expect(ps5.map(\.status) == [.youAreHere, .next, .later, .later])
        #expect(ps5.first { $0.status == .youAreHere }?.rung.routes == ["ps5-vision-captain"])
        #expect(ps5.first { $0.status == .next }?.rung.id == "capture-mac")
        #expect(tierRoute(for: .ps5, facts: facts, findings: TestFindings(), catalogue: catalogue)?.id == "ps5-vision-captain")
        // With a second free tier below it, a new person still stands on the better one.
        let below = try CatalogueFile.withAFreeWayBelowThePS5sBest()
        let two = tierPositions(for: .ps5, facts: facts, findings: TestFindings(), catalogue: below)
        #expect(two.map(\.status) == [.done, .youAreHere, .next, .later, .later])
        #expect(tierRoute(for: .ps5, facts: facts, findings: TestFindings(), catalogue: below)?.id == "ps5-vision-captain")
    }

    @Test func owningACaptureCardMovesConsolesUp() {
        var owned = facts
        owned.answers.ownsCaptureCard = true
        let ps5 = tierPositions(for: .ps5, facts: owned, findings: TestFindings(), catalogue: catalogue)
        #expect(here(ps5) == 2)
        let xbox = tierPositions(for: .xbox, facts: owned, findings: TestFindings(), catalogue: catalogue)
        #expect(here(xbox) == 2)
    }

    @Test func geforceNowTiersFollowTheNetworkTest() {
        let yours = tierPositions(for: .geforceNow, facts: facts, findings: TestFindings(network: network(36.3)), catalogue: catalogue)
        #expect(yours.map(\.status) == [.done, .youAreHere, .next])
        let fast = tierPositions(for: .geforceNow, facts: facts, findings: TestFindings(network: network(60)), catalogue: catalogue)
        #expect(here(fast) == 3)
        let slow = tierPositions(for: .geforceNow, facts: facts, findings: TestFindings(network: network(10)), catalogue: catalogue)
        #expect(here(slow) == nil)
        #expect(slow.first?.status == .next)
        let untested = tierPositions(for: .geforceNow, facts: facts, findings: TestFindings(), catalogue: catalogue)
        #expect(untested.allSatisfy { $0.status == nil })
    }

    @Test func yourOwnTierPlaysItsRouteEvenWhenEverythingFreeFellShort() throws {
        var tried = facts
        tried.answers.wants = [.ps5]
        tried.answers.pathTrials["ps5-vision-captain"] = PathTrial(tried: true, goodEnough: false)
        let positions = tierPositions(for: .ps5, facts: tried, findings: TestFindings(), catalogue: catalogue)
        #expect(here(positions) == 1)
        // The old rules say "buy a capture card". Your own tier still shows its way to play.
        #expect(tierRoute(for: .ps5, facts: tried, findings: TestFindings(), catalogue: catalogue)?.id == "ps5-vision-captain")
        // With a free tier below it, also tried, that's still the best free tier's,
        // Vision Captain's own, not the one below.
        let below = try CatalogueFile.withAFreeWayBelowThePS5sBest()
        tried.answers.pathTrials[CatalogueFile.wayBelowID] = PathTrial(tried: true, goodEnough: false)
        #expect(here(tierPositions(for: .ps5, facts: tried, findings: TestFindings(), catalogue: below)) == 2)
        #expect(tierRoute(for: .ps5, facts: tried, findings: TestFindings(), catalogue: below)?.id == "ps5-vision-captain")
    }

    @Test func yourTierPrefersAWayYouFoundGoodEnough() throws {
        // No PS5 tier has two ways now, so this is a catalogue with a second on the first.
        let two = try CatalogueFile.withTwoWaysOnThePS5sFirstRung()
        let other = CatalogueFile.otherWayID
        #expect(tierRoute(for: .ps5, facts: facts, findings: TestFindings(), catalogue: two)?.id == "ps5-vision-captain")
        var tried = facts
        tried.answers.pathTrials[other] = PathTrial(tried: true, goodEnough: true)
        #expect(tierRoute(for: .ps5, facts: tried, findings: TestFindings(), catalogue: two)?.id == other)
        var oneTried = facts
        oneTried.answers.pathTrials["ps5-vision-captain"] = PathTrial(tried: true, goodEnough: false)
        #expect(tierRoute(for: .ps5, facts: oneTried, findings: TestFindings(), catalogue: two)?.id == other)
    }

    @Test func aTierNamingAMissingRouteIsRejected() throws {
        let data = try CatalogueFile.edited { object in
            var tiers = object["tiers"] as? [String: Any] ?? [:]
            var xbox = tiers["xbox"] as? [[String: Any]] ?? []
            xbox[0]["routes"] = ["no-such-route"]
            tiers["xbox"] = xbox
            object["tiers"] = tiers
        }
        let edited = try Catalogue.decode(data)
        #expect(CatalogueValidator.contentProblems(in: edited, from: data).contains { $0.contains("no-such-route") })
    }

    @Test func aFileWithoutTiersUsesTheBuiltInOnes() throws {
        let edited = try Catalogue.decode(CatalogueFile.edited { $0["tiers"] = nil })
        #expect(edited.tiers(for: .xbox) == catalogue.tiers(for: .xbox))
    }
}
