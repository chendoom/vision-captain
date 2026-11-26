// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Network
import Testing
@testable import VisionHDMICore

@Suite struct OneScreenTests {
    let catalogue = Catalogue.builtIn

    private func facts(wants: Set<PlayTarget> = [.ps5, .macGames], network: Double? = nil, strapMbps: Int? = nil) -> SetupFacts {
        var mac = sampleMac()
        if let strapMbps {
            mac.usbDevices = [UsbDeviceFact(productName: "Vision Pro", vendorID: 1452, productID: 4785, speedMbps: strapMbps)]
        }
        return SetupFacts(mac: mac, headset: sampleHeadset(), answers: PersonAnswers(wants: wants), testResults: TestResults(network: network.map { networkResult(worst: $0) }))
    }

    private func findings(_ facts: SetupFacts) -> TestFindings {
        TestFindings(network: facts.testResults.network)
    }

    private func step(_ app: LinkSituation.HeadsetApp, paired: Bool = true, hadChance: Bool = false, failure: LinkFailure? = nil, facts: SetupFacts? = nil, findings: TestFindings? = nil) -> OneScreenStep? {
        let facts = facts ?? self.facts(network: 120)
        let link = LinkSituation(headsetApp: app, macIsPaired: paired, reconnectHadItsChance: hadChance, failure: failure)
        return oneScreenStep(link: link, facts: facts, findings: findings ?? self.findings(facts), catalogue: catalogue)
    }

    // MARK: Both apps running first

    @Test func theFirstStepIsOpeningTheVisionProApp() {
        #expect(step(.notSeen) == .openHeadsetApp)
        #expect(step(.notSeen, paired: false) == .openHeadsetApp)
    }

    @Test func theCodeComesOnlyOnceTheVisionProAppIsOpen() {
        #expect(step(.seen(hasKey: false)) == .compareCodes)
        #expect(step(.seen(hasKey: false), paired: false) == .compareCodes)
    }

    @Test func aSavedPairingGetsItsChanceBeforeTheCode() {
        #expect(step(.seen(hasKey: true)) == .reconnecting)
        #expect(step(.seen(hasKey: true), hadChance: true) == .compareCodes)
        // This Mac lost its pairing, so the Vision Pro's key is no use.
        #expect(step(.seen(hasKey: true), paired: false) == .compareCodes)
    }

    @Test func onlyFailuresThePersonMustFixStopTheSteps() {
        #expect(step(.notSeen, failure: .localNetworkDenied) == .fixLink(.localNetworkDenied))
        #expect(step(.connected, failure: .keyStorageFailed) == .fixLink(.keyStorageFailed))
        #expect(step(.seen(hasKey: false), failure: .pairingStopped) == .compareCodes)
        #expect(step(.notSeen, failure: .connectionLost) == .openHeadsetApp)
    }

    // MARK: Once connected

    @Test func connectedWithoutAResultTestsTheWiFi() {
        let untested = facts()
        #expect(step(.connected, facts: untested) == .testNetwork(again: false))
        // A result from a connection no longer in use is out of date.
        let tested = facts(network: 120)
        #expect(step(.connected, facts: tested, findings: TestFindings()) == .testNetwork(again: true))
    }

    @Test func connectedAndTestedHasNoStepAcrossTheTop() {
        // From here, each platform's card holds its own ways to improve.
        #expect(step(.connected) == nil)
        #expect(step(.connected, facts: facts(wants: [.macGames], network: 120)) == nil)
        #expect(step(.connected, facts: facts(network: 120, strapMbps: 480)) == nil)
    }

    // MARK: Words

    @Test func eachStepSaysWhereToLook() {
        #expect(oneScreenStepWords(.openHeadsetApp, catalogue: catalogue).place == .headset)
        #expect(oneScreenStepWords(.compareCodes, catalogue: catalogue).place == .both)
        #expect(oneScreenStepWords(.testNetwork(again: false), catalogue: catalogue).place == .both)
    }

    @Test func theWordsComeFromTheCatalogue() {
        let open = oneScreenStepWords(.openHeadsetApp, catalogue: catalogue)
        #expect(open.title == catalogue.text(.oneOpenTitle))
        #expect(open.help == catalogue.text(.oneOpenHelp))
        let test = oneScreenStepWords(.testNetwork(again: false), catalogue: catalogue)
        #expect(test.text.contains("10 seconds"))
        #expect(oneScreenStepWords(.testNetwork(again: true), catalogue: catalogue).title == catalogue.text(.oneTestAgainTitle))
        #expect(oneScreenStepWords(.fixLink(.localNetworkDenied), catalogue: catalogue).text == LinkFailure.localNetworkDenied.message(in: catalogue))
    }

    @Test func platformsComeInOneOrderWithMacGamesAlways() {
        #expect(playedPlatforms(PersonAnswers(wants: [.geforceNow, .ps5])) == [.ps5, .macGames, .geforceNow])
        #expect(playedPlatforms(PersonAnswers(wants: [])) == [.macGames])
        #expect(playedPlatforms(PersonAnswers(wants: Set(PlayTarget.allCases))) == platformOrder)
        // What's coming soon has no tab until it comes (decided 18 Nov 2026).
        #expect(platformTabs(PersonAnswers(wants: Set(PlayTarget.allCases)), comingSoon: [.ps5, .xbox]) == [.macGames, .geforceNow])
        #expect(platformTabs(PersonAnswers(wants: Set(PlayTarget.allCases)), comingSoon: [.xbox]) == [.ps5, .macGames, .geforceNow])
        #expect(platformTabs(PersonAnswers(wants: [.ps5]), comingSoon: []) == [.ps5, .macGames])
    }

    // MARK: The Vision Pro's announcement

    @Test func theAnnouncementSaysOnlyWhetherThereIsASavedPairing() {
        #expect(SeenHeadset.from(name: "Vision Pro", txt: SeenHeadset.txtRecord(hasKey: true)) == SeenHeadset(name: "Vision Pro", hasKey: true))
        #expect(SeenHeadset.from(name: "Vision Pro", txt: SeenHeadset.txtRecord(hasKey: false)).hasKey == false)
        // A missing record means no saved pairing, so the Mac offers its code at once.
        #expect(SeenHeadset.from(name: "Vision Pro (2)", txt: nil).hasKey == false)
        #expect(SeenHeadset.from(name: "Vision Pro", txt: NWTXTRecord(["key": "yes"])).hasKey == false)
        #expect(HeadsetPresence.serviceName == "Vision Pro")
    }
}

@Suite struct MacGamesOnTheStrapTests {
    let catalogue = Catalogue.builtIn

    private func fit(strapMbps: Int, showing: Bool) -> AdviceLine? {
        var mac = sampleMac(virtualDisplay: showing)
        mac.usbDevices = [UsbDeviceFact(productName: "Vision Pro", vendorID: 1452, productID: 4785, speedMbps: strapMbps)]
        // Showing, it was measured going over the cable.
        mac.virtualDisplayOverCable = showing ? true : nil
        let facts = SetupFacts(mac: mac, headset: sampleHeadset(), answers: PersonAnswers(wants: [.macGames]))
        let findings = TestFindings(
            virtualDisplayShowing: showing,
            strapSlow: facts.strapWarningWords(catalogue: catalogue) != nil,
            virtualDisplayOverCable: mac.virtualDisplayOverCable,
            strapOnMac: true
        )
        return goalFit(for: .macGames, facts: facts, findings: findings, catalogue: catalogue)
    }

    @Test func aSlowStrapSaysSoOnMacGames() throws {
        #expect(try #require(fit(strapMbps: 480, showing: true)).mark == .short)
        #expect(try #require(fit(strapMbps: 20_000, showing: true)).mark == .good)
        #expect(try #require(fit(strapMbps: 480, showing: false)).mark == .waiting)
    }
}
