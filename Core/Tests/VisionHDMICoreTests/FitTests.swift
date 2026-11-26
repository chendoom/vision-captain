// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct FitTests {
    let catalogue = Catalogue.builtIn

    private func network(_ worst: Double) -> NetworkTestResult {
        NetworkTestResult(averageMbps: worst * 1.3, worstSecondMbps: worst, medianRoundTripMs: 12, jitterMs: 20, durationSeconds: 10)
    }

    private func route(_ id: String) throws -> Route {
        try #require(catalogue.route(id))
    }

    private var facts: SetupFacts {
        SetupFacts(mac: sampleMac(virtualDisplay: true), headset: sampleHeadset())
    }

    // MARK: GeForce NOW

    @Test func geforceNowIsAGoalWithItsOwnRoute() throws {
        let gfn = try route("geforce-now")
        #expect(gfn.sources == [.geforceNow])
        #expect(gfn.steps.contains { $0.link?.url.host() == "play.geforcenow.com" })
        #expect(goalRoute(for: .geforceNow, facts: facts, catalogue: catalogue)?.id == "geforce-now")
        #expect(catalogue.wording.label(for: .geforceNow) == "GeForce NOW")
    }

    @Test func geforceNowFitFollowsNVIDIAsNumbers() throws {
        let gfn = try route("geforce-now")
        let fast = try #require(fitLine(for: gfn, findings: TestFindings(network: network(60)), catalogue: catalogue))
        #expect(fast.isPerfect)
        #expect(fast.text.contains("4K at 90 fps"))

        let yours = try #require(fitLine(for: gfn, findings: TestFindings(network: network(36.3)), catalogue: catalogue))
        #expect(!yours.isPerfect)
        #expect(yours.text.contains("1080p at 60 fps"))
        #expect(yours.text.contains("36.3"))

        let slow = try #require(fitLine(for: gfn, findings: TestFindings(network: network(12)), catalogue: catalogue))
        #expect(!slow.isPerfect)
        #expect(slow.text.contains("25"))

        let untested = try #require(fitLine(for: gfn, findings: TestFindings(), catalogue: catalogue))
        #expect(untested.text.contains("Test the Wi-Fi"))
    }

    @Test func geforceNowSettingsPickOneQuality() throws {
        let gfn = try route("geforce-now")
        let settings = bestSettings(for: gfn, findings: TestFindings(network: network(36.3)), catalogue: catalogue)
        #expect(settings.count == 1)
        #expect(settings.first?.text.contains("1080p at 60 fps") == true)
        #expect(settings.first?.place == .headset)
        let fast = bestSettings(for: gfn, findings: TestFindings(network: network(80)), catalogue: catalogue)
        #expect(fast.map(\.text).joined().contains("4K and 90 fps"))
        #expect(!fast.map(\.text).joined().contains("1080p"))
    }

    // MARK: Other routes

    @Test func remotePlayIsAtItsBestOnYourNetwork() throws {
        let fit = try #require(goalFit(for: .ps5, facts: facts, findings: TestFindings(network: network(36.3)), catalogue: catalogue))
        #expect(fit.isPerfect)
        #expect(fit.text.contains("Sony asks for 15"))
        #expect(fit.short == "Fits your Wi-Fi")
    }

    @Test func remotePlayBelowSonysNumberIsNotPerfect() throws {
        let fit = try #require(fitLine(for: route("ps5-vision-captain"), findings: TestFindings(network: network(9)), catalogue: catalogue))
        #expect(!fit.isPerfect)
    }

    @Test func macGamesFitsWhileTheVirtualDisplayShows() throws {
        let showing = try #require(fitLine(for: route("mac-games-virtual-display"), findings: TestFindings(virtualDisplayShowing: true), catalogue: catalogue))
        #expect(showing.isPerfect)
        let away = try #require(fitLine(for: route("mac-games-virtual-display"), findings: TestFindings(), catalogue: catalogue))
        #expect(!away.isPerfect)
        // Not yet, rather than short: nothing is wrong, something has to happen first.
        #expect(away.mark == .waiting)
    }

    @Test func aClaimOnlyOthersMadeIsNeverAGreenTick() throws {
        // Others report Xbox Remote Play needs about 10 Mbps. Nobody tested it here.
        let xbox = try #require(fitLine(for: route("xbox-portal"), findings: TestFindings(network: network(36.3)), catalogue: catalogue))
        #expect(xbox.mark == .reported)
        #expect(!xbox.isPerfect)
        #expect(xbox.short == "Should fit. Not tested here yet")
        let untested = try #require(fitLine(for: route("ps5-vision-captain"), findings: TestFindings(), catalogue: catalogue))
        #expect(untested.mark == .waiting)
    }

    @Test func anUnknownMarkFallsBackToThePlainLight() throws {
        let rules = try JSONDecoder().decode([AdviceRule].self, from: Data(#"[{"text":"a","isPerfect":true,"mark":"somethingNew"},{"text":"b","mark":"reported"}]"#.utf8))
        #expect(rules.map(\.mark) == [.good, .reported])
    }

    @Test func noFitLineOrSettingLeavesAPlaceholder() throws {
        let findingsList = [TestFindings(), TestFindings(network: network(5)), TestFindings(network: network(36.3)), TestFindings(network: network(120), virtualDisplayShowing: true)]
        for route in catalogue.routes {
            for findings in findingsList {
                let lines = (fitLine(for: route, findings: findings, catalogue: catalogue).map { [$0] } ?? []) + bestSettings(for: route, findings: findings, catalogue: catalogue)
                for line in lines {
                    #expect(!line.text.contains("{"), "\(route.id): \(line.text)")
                }
            }
        }
    }

    @Test func everyTestedRouteSaysSomethingWhenTested() {
        // A route with fit rules always has a line once the network has been tested.
        for route in catalogue.routes where !route.fit.isEmpty {
            for worst in [5.0, 20, 36.3, 120] {
                #expect(fitLine(for: route, findings: TestFindings(network: network(worst), virtualDisplayShowing: true), catalogue: catalogue) != nil, "\(route.id) at \(worst)")
            }
        }
    }

    // MARK: Rules

    @Test func encodeConditionsReadTheLevels() throws {
        let data = try CatalogueFile.edited { object in
            var routes = object["routes"] as? [[String: Any]] ?? []
            routes[0]["fit"] = [
                ["encodePasses": "4K", "isPerfect": true, "text": "Sends {encode}"],
                ["encodeFails": "4K", "text": "Up to {encode}"],
            ]
            object["routes"] = routes
        }
        let edited = try Catalogue.decode(data)
        let encode = EncodeTestResult(runs: [
            EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 5, p95Ms: 7, framesDropped: 0),
            EncodeRun(width: 2560, height: 1440, fps: 60, medianMs: 8, p95Ms: 11, framesDropped: 0),
            EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 10, p95Ms: 21, framesDropped: 0),
        ])
        let line = try #require(fitLine(for: edited.routes[0], findings: TestFindings(encode: encode), catalogue: edited))
        #expect(line.text == "Up to 1440p")
        #expect(!line.isPerfect)
    }

    @Test func savedAnswersFromANewerAppStillLoad() throws {
        // A headset build from before GeForce NOW drops the value it doesn't know.
        let answers = try JSONDecoder().decode(PersonAnswers.self, from: Data(#"{"wants":["ps5","geforceNow","somethingNew"]}"#.utf8))
        #expect(answers.wants == [.ps5, .geforceNow])
    }
}
