// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

/// GeForce NOW with a cable all the way: a USB Ethernet adapter in the strap.
@Suite struct WiredHeadsetTests {
    let catalogue = Catalogue.builtIn

    private func network(_ worst: Double) -> NetworkTestResult {
        NetworkTestResult(averageMbps: worst * 1.3, worstSecondMbps: worst, medianRoundTripMs: 12, jitterMs: 20, durationSeconds: 10)
    }

    /// - Parameters:
    ///   - strapOnMac: the strap cabled to this Mac.
    ///   - wired: the Vision Pro says it has a wired link.
    private func facts(strapOnMac: Bool = false, wired: Bool = false, answer: StrapKind = .none) -> SetupFacts {
        var mac = sampleMac(ethernet: [EthernetFact(name: "en5", linkSpeedMbps: 2500)])
        mac.usbDevices = strapOnMac ? [UsbDeviceFact(productName: "Vision Pro", vendorID: 1452, productID: 4785, speedMbps: 480)] : []
        var headset = sampleHeadset()
        headset.networkInterfaceTypes = wired ? ["wifi", "wired"] : ["wifi"]
        return SetupFacts(mac: mac, headset: headset, answers: PersonAnswers(wants: [.geforceNow, .macGames], strap: answer))
    }

    private func wiredPath(_ facts: SetupFacts, findings: TestFindings) throws -> WayPath {
        let route = try #require(catalogue.route("geforce-now-wired"))
        let rung = try #require(catalogue.tiers(for: .geforceNow).first { $0.id == "gfn-4k90" })
        let picture = try #require(makeWayDiagram(route, on: rung, facts: facts, findings: findings, catalogue: catalogue))
        return try #require(wayPath(picture))
    }

    @Test func aWiredLinkCountsOnlyWhenTheStrapIsNotOnTheMac() {
        #expect(facts(wired: true).headsetOnEthernet(catalogue: catalogue))
        // Cabled to this Mac, the strap's port is taken, so a wired link is that cable.
        #expect(!facts(strapOnMac: true, wired: true).headsetOnEthernet(catalogue: catalogue))
        #expect(!facts().headsetOnEthernet(catalogue: catalogue))
    }

    @Test func aStrapCarryingAnAdapterIsStillInUse() {
        let wired = facts(wired: true)
        #expect(wired.meetsStrapNeed(catalogue: catalogue))
        #expect(wired.connectedHardware(catalogue: catalogue).contains(HardwareItem.strap.key))
        // A Gen 1 the person told us about still doesn't meet a Gen 2 need.
        #expect(!facts(wired: true, answer: .gen1).meetsStrapNeed(catalogue: catalogue))
    }

    @Test func aWiFiResultIsOutOfDateOnceTheCableIsIn() {
        let onWifi = networkConnectionKey(facts(), catalogue: catalogue)
        let onCable = networkConnectionKey(facts(wired: true), catalogue: catalogue)
        #expect(onWifi == macConnectionKey(facts().mac), "a key saved before this still matches on Wi-Fi")
        #expect(onCable != onWifi)
    }

    @Test func theWiredWayIsListedBesideWiFiOnEveryQuality() throws {
        for rung in catalogue.tiers(for: .geforceNow) {
            #expect(rung.routes == ["geforce-now", "geforce-now-wired"], "\(rung.id)")
        }
        #expect(catalogue.route("geforce-now-wired")?.kind == .guide)
    }

    @Test func itsPictureDrawsTheCableToTheVisionPro() throws {
        let unplugged = try wiredPath(facts(strapOnMac: true), findings: TestFindings(network: network(292.8)))
        #expect(unplugged.devices.map(\.spot) == [.source, .router, .headset])
        #expect(unplugged.legs[1].link.title == catalogue.text(.netHeadsetWired))
        #expect(unplugged.legs[1].link.state == .needsBuying)

        // Plugged in, the Vision Pro's own link isn't the slow part, measured or
        // not: the network test, sent from the Mac, measures the Mac's side.
        let untested = try wiredPath(facts(wired: true), findings: TestFindings(headsetOnEthernet: true))
        #expect(untested.legs[1].link.state == .good)
        let slowMac = try wiredPath(facts(wired: true), findings: TestFindings(network: network(41), headsetOnEthernet: true))
        #expect(slowMac.legs[1].link.state == .good)
        #expect(slowMac.legs[1].link.detail == catalogue.text(.linkEthernetGood))
    }

    @Test func itsFirstStepTicksWhenTheVisionProIsOnEthernet() throws {
        func first(_ facts: SetupFacts) throws -> StepAdvice {
            try #require(routeAdvice("geforce-now-wired", for: .geforceNow, facts: facts, catalogue: catalogue)?.steps.first)
        }
        let stillOnMac = try first(facts(strapOnMac: true))
        #expect(stillOnMac.state == .notYet)
        #expect(stillOnMac.checkNote == catalogue.text(.checkEthernetStrapOnMac))
        #expect(try first(facts()).checkNote == catalogue.text(.checkEthernetNotYet))
        let plugged = try first(facts(wired: true))
        #expect(plugged.state == .passed)
        #expect(plugged.checkNote == catalogue.text(.checkEthernetPassed))
    }

    @Test func itsFitWaitsForTheCableThenJudgesIt() throws {
        let route = try #require(catalogue.route("geforce-now-wired"))
        let onWifi = try #require(fitLine(for: route, findings: TestFindings(network: network(292.8)), catalogue: catalogue))
        #expect(onWifi.mark == .waiting, "a Wi-Fi result says nothing about the cable")
        let onCable = try #require(fitLine(for: route, findings: TestFindings(network: network(900), headsetOnEthernet: true), catalogue: catalogue))
        #expect(onCable.mark == .good)
        #expect(onCable.text.contains("900"))
    }

    @Test func theSetupPictureSaysEthernetOnlyForAnAdapter() {
        let cable = makeNetworkPicture(facts: facts(wired: true), catalogue: catalogue, testedOn: nil)
        #expect(cable.routerToHeadset.title == catalogue.text(.netHeadsetWired))
        let strapOnMac = makeNetworkPicture(facts: facts(strapOnMac: true, wired: true), catalogue: catalogue, testedOn: nil)
        #expect(strapOnMac.routerToHeadset.title == catalogue.text(.netHeadsetWifi))
    }
}
