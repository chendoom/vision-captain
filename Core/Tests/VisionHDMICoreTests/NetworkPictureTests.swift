// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct NetworkPictureTests {
    let catalogue = Catalogue.builtIn

    private func network(worst: Double) -> NetworkTestResult {
        NetworkTestResult(averageMbps: worst * 1.3, worstSecondMbps: worst, medianRoundTripMs: 11, jitterMs: 20, durationSeconds: 10)
    }

    private func passed(_ levels: [LevelCheck]) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: levels.map { ($0.name, $0.passed) })
    }

    // MARK: Levels

    @Test func everySizeGetsItsOwnLight() {
        let levels = networkLevels(network(worst: 34.6), catalogue: catalogue)
        #expect(levels.map(\.name) == ["1080p", "1440p", "4K"])
        #expect(passed(levels) == ["1080p": true, "1440p": false, "4K": false])
    }

    @Test func aShortfallSaysWhatWasNeededAndWhatItGot() throws {
        let levels = networkLevels(network(worst: 34.6), catalogue: catalogue)
        let fourK = try #require(levels.last)
        #expect(fourK.reason.contains("80"))
        #expect(fourK.reason.contains("34.6"))
        #expect(!fourK.reason.contains("{"))
    }

    @Test func networkLevelsUseTheSlowestSecondNotTheAverage() {
        var result = network(worst: 40)
        result.averageMbps = 500
        #expect(passed(networkLevels(result, catalogue: catalogue))["4K"] == false)
    }

    @Test func encodeLevelsJudgeTheSlowestFrames() throws {
        let result = EncodeTestResult(runs: [
            EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 4.9, p95Ms: 6.8, framesDropped: 0),
            EncodeRun(width: 2560, height: 1440, fps: 60, medianMs: 7.6, p95Ms: 11.2, framesDropped: 0),
            EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 10.4, p95Ms: 20.8, framesDropped: 0),
        ])
        let levels = encodeLevels(result, catalogue: catalogue)
        #expect(passed(levels) == ["1080p": true, "1440p": true, "4K": false])
        let fourK = try #require(levels.last)
        #expect(fourK.reason.contains("20.8"))
        #expect(fourK.reason.contains("16.7"))
    }

    @Test func tooManyDroppedFramesFailsAndSaysSo() throws {
        let result = EncodeTestResult(runs: [EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 4, p95Ms: 6, framesDropped: 9)])
        let level = try #require(encodeLevels(result, catalogue: catalogue).first)
        #expect(!level.passed)
        #expect(level.reason.contains("9"))
    }

    @Test func anOlderEncodeResultShowsTheSizesItHas() {
        // Runs from before 1440p was tested.
        let result = EncodeTestResult(runs: [
            EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 4.9, p95Ms: 6.8, framesDropped: 0),
            EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 10.4, p95Ms: 12, framesDropped: 0),
        ])
        #expect(encodeLevels(result, catalogue: catalogue).map(\.name) == ["1080p", "4K"])
    }

    @Test func theReasonPointsAtTheLikelySlowPart() {
        let wired = sampleMac(ethernet: [EthernetFact(name: "en5", linkSpeedMbps: 2500)])
        #expect(networkShortfallReason(mac: wired, catalogue: catalogue).contains("cable"))
        #expect(networkShortfallReason(mac: sampleMac(), catalogue: catalogue).contains("both on Wi-Fi"))
    }

    // MARK: The picture

    private func facts(mac: MacFacts?, result: NetworkTestResult? = nil) -> SetupFacts {
        SetupFacts(mac: mac, headset: sampleHeadset(), testResults: TestResults(network: result))
    }

    @Test func fastEthernetIsGreen() {
        let mac = sampleMac(ethernet: [EthernetFact(name: "en5", linkSpeedMbps: 2500)])
        let link = makeNetworkPicture(facts: facts(mac: mac), catalogue: catalogue, testedOn: nil).macToRouter
        #expect(link.isPerfect)
        #expect(link.title == "Ethernet, 2.5 Gbps")
    }

    @Test func slowEthernetAndWiFiAreYellow() {
        let slow = sampleMac(ethernet: [EthernetFact(name: "en5", linkSpeedMbps: 100)])
        let slowLink = makeNetworkPicture(facts: facts(mac: slow), catalogue: catalogue, testedOn: nil).macToRouter
        #expect(!slowLink.isPerfect)
        #expect(slowLink.detail.contains("100 Mbps"))

        let wifi = makeNetworkPicture(facts: facts(mac: sampleMac()), catalogue: catalogue, testedOn: nil).macToRouter
        #expect(!wifi.isPerfect)
        #expect(wifi.title.hasPrefix("Wi-Fi"))
    }

    @Test func theHeadsetLinkIsGreenOnlyWhenItCarries4K() {
        let mac = sampleMac(ethernet: [EthernetFact(name: "en5", linkSpeedMbps: 2500)])
        let key = macConnectionKey(mac)
        let slow = makeNetworkPicture(facts: facts(mac: mac, result: network(worst: 34.6)), catalogue: catalogue, testedOn: key).routerToHeadset
        #expect(!slow.isPerfect)
        #expect(slow.detail.contains("1080p"))
        let fast = makeNetworkPicture(facts: facts(mac: mac, result: network(worst: 120)), catalogue: catalogue, testedOn: key).routerToHeadset
        #expect(fast.isPerfect)
        let untested = makeNetworkPicture(facts: facts(mac: mac), catalogue: catalogue, testedOn: nil).routerToHeadset
        #expect(!untested.isPerfect)
    }

    @Test func aResultFromBeforeTheCableIsOutOfDate() {
        let onWiFi = sampleMac()
        let onCable = sampleMac(ethernet: [EthernetFact(name: "en5", linkSpeedMbps: 2500)])
        #expect(macConnectionKey(onWiFi) != macConnectionKey(onCable))
        let link = makeNetworkPicture(facts: facts(mac: onCable, result: network(worst: 120)), catalogue: catalogue, testedOn: macConnectionKey(onWiFi)).routerToHeadset
        #expect(!link.isPerfect)
        #expect(link.detail.contains("connection changed"))
    }

    @Test func macVirtualDisplayOnWiFiIsACompromise() {
        // A cable is better, whether or not this person has a strap.
        let line = makeNetworkPicture(facts: facts(mac: sampleMac(virtualDisplay: true)), catalogue: catalogue, testedOn: nil).macToHeadset
        #expect(line.isMissing)
        #expect(!line.isDown)
        #expect(!line.isPerfect)
        #expect(line.title == catalogue.text(.netDirectWifi))
        #expect(line.detail == catalogue.text(.netDirectNoneText))
    }

    @Test func notShowingThisMacTheLineIsDown() {
        let line = makeNetworkPicture(facts: facts(mac: sampleMac()), catalogue: catalogue, testedOn: nil).macToHeadset
        #expect(line.isDown)
        #expect(!line.isPerfect)
    }

    @Test func noPlaceholderIsLeftInTheWords() {
        let mac = sampleMac(ethernet: [EthernetFact(name: "en5", linkSpeedMbps: 100)])
        let picture = makeNetworkPicture(facts: facts(mac: mac, result: network(worst: 20)), catalogue: catalogue, testedOn: macConnectionKey(mac))
        for link in [picture.macToRouter, picture.routerToHeadset, picture.macToHeadset] {
            #expect(!link.title.contains("{") && !link.detail.contains("{"), "\(link.title)")
        }
    }

    // MARK: Limits

    @Test func newLimitsHaveDefaultsForOlderFiles() throws {
        let edited = try Catalogue.decode(CatalogueFile.edited { object in
            var limits = object["thresholds"] as? [String: Any] ?? [:]
            limits["mbpsFor1440p"] = nil
            limits["ethernetGoodMbps"] = nil
            object["thresholds"] = limits
        })
        #expect(edited.thresholds.mbpsFor1440p == 53)
        #expect(edited.thresholds.ethernetGoodMbps == 1_000)
    }

    @Test func the1440pLimitSitsBetweenTheOthers() {
        let limits = catalogue.thresholds
        #expect(limits.mbpsFor1080p < limits.mbpsFor1440p && limits.mbpsFor1440p < limits.mbpsFor4K)
    }
}
