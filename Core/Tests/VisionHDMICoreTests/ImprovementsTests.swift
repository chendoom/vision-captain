// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct ImprovementsTests {
    let catalogue = Catalogue.builtIn

    private func facts(wants: Set<PlayTarget> = [.macGames], network: Double? = 120, strapMbps: Int? = nil, tested: Bool = false) -> SetupFacts {
        var mac = sampleMac(virtualDisplay: strapMbps != nil)
        if let strapMbps {
            mac.usbDevices = [UsbDeviceFact(productName: "Vision Pro", vendorID: 1452, productID: 4785, speedMbps: strapMbps)]
        }
        var results = TestResults(network: network.map { networkResult(worst: $0) })
        if tested {
            results.encode = EncodeTestResult(runs: [EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 9, p95Ms: 12, framesDropped: 0)])
            results.sharpness = SharpnessResult(screenWidthDegrees: 40, lowestSameAs4K: .p1440)
            results.smoothness = SmoothnessResult(measuredRateBeforeHz: 90, measuredRateAfterHz: 100, reached120Hz: false, personRating: .smooth)
        }
        return SetupFacts(mac: mac, headset: sampleHeadset(), answers: PersonAnswers(wants: wants), testResults: results)
    }

    private func list(_ target: PlayTarget, _ facts: SetupFacts) -> [Improvement] {
        let findings = TestFindings(
            network: facts.testResults.network,
            encode: facts.testResults.encode,
            virtualDisplayShowing: facts.mac?.visionVirtualDisplayActive ?? false,
            strapSlow: facts.strapWarningWords(catalogue: catalogue) != nil
        )
        return improvements(for: target, facts: facts, findings: findings, catalogue: catalogue)
    }

    @Test func aStrapAtUSB2SpeedIsAFixOnItsCable() throws {
        let fix = try #require(list(.macGames, facts(strapMbps: 480)).first { $0.kind == .fix })
        #expect(fix.title == catalogue.text(.fixStrapCable))
        #expect(fix.text.contains("480"))
        #expect(fix.parts == [.between(.headset, .mac)])
    }

    @Test func aFastStrapHasNothingToFix() {
        let fixes = list(.macGames, facts(strapMbps: 20_000)).filter { $0.kind == .fix }
        // Only multiplayer games' link: this Mac is on Wi-Fi.
        #expect(fixes.map(\.parts) == [[.between(.mac, .router)]])
    }

    @Test func fixesComeFirstAndTheNextTierLast() {
        func rank(_ kind: Improvement.Kind) -> Int {
            switch kind {
            case .fix: 0
            case .setting: 1
            case .test: 2
            case .nextTier: 3
            }
        }
        for facts in [facts(strapMbps: 480), facts()] {
            let ranks = list(.macGames, facts).map { rank($0.kind) }
            #expect(ranks == ranks.sorted())
        }
        let kinds = list(.macGames, facts(strapMbps: 480)).map(\.kind)
        #expect(kinds.first == .fix)
        #expect(kinds.contains(.setting))
    }

    @Test func testsNotRunYetAreListedUntilTheyRun() {
        let untested = list(.macGames, facts(strapMbps: 480)).map(\.kind)
        #expect(untested.contains(.test(.encode)))
        #expect(untested.contains(.test(.sharpness)))
        #expect(untested.contains(.test(.smoothness)))
        let tested = list(.macGames, facts(strapMbps: 480, tested: true)).map(\.kind)
        #expect(!tested.contains { if case .test = $0 { true } else { false } })
    }

    @Test func theMacsTestOnlyWhereTheGamePassesThroughTheMac() {
        let cloud = list(.geforceNow, facts(wants: [.geforceNow])).map(\.kind)
        #expect(!cloud.contains(.test(.encode)))
        #expect(cloud.contains(.test(.sharpness)))
    }

    @Test func settingsHaveShortTitlesAndTheirPlace() throws {
        let setting = try #require(list(.geforceNow, facts(wants: [.geforceNow])).first { $0.kind == .setting })
        #expect(setting.title == "Choose 4K at 90 fps in GeForce NOW")
        #expect(setting.text.count > setting.title.count)
        #expect(setting.parts == [.device(.headset)])
    }

    @Test func theNextTierLightsWhatItAdds() throws {
        // Mac games over Wi-Fi: the strap's cable goes further.
        let next = try #require(list(.macGames, facts()).first { $0.kind == .nextTier })
        #expect(next.title.hasPrefix("Go further: "))
        #expect(next.parts.contains(.between(.mac, .headset)))
    }

    @Test func theNextTierLeavesWhatStaysTheSameUnlit() throws {
        // PS5 in Vision Captain goes up to a capture card through this Mac: the Mac
        // and the card are new, the PS5 and the Vision Pro stay the same, and the
        // console's network link isn't lit.
        let next = try #require(list(.ps5, facts(wants: [.ps5])).first { $0.kind == .nextTier })
        #expect(next.id == "next:ps5:capture-mac")
        #expect(next.parts.contains(.device(.mac)))
        #expect(next.parts.contains(.device(.captureCard)))
        #expect(!next.parts.contains(.device(.source)))
        #expect(!next.parts.contains(.device(.headset)))
        #expect(!next.parts.contains(.between(.source, .router)))
    }

    @Test func aFixHasOneIDOnEveryPlatform() {
        let a = list(.macGames, facts(strapMbps: 480)).first { $0.kind == .fix }
        #expect(a?.id == "fix:\(catalogue.text(.fixStrapCable))")
    }

    @Test func aLineIsTheSameWhicheverWayRound() {
        #expect(PicturePart.between(.mac, .router) == PicturePart.between(.router, .mac))
        #expect(PicturePart.between(.mac, .headset).devices.sorted { "\($0)" < "\($1)" } == [.headset, .mac])
    }
}
