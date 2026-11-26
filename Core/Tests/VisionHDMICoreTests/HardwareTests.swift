// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct HardwareTests {
    let catalogue = Catalogue.builtIn

    /// The Vision Pro as this MacBook Air saw it on a strap with a USB 2 charging cable.
    private func visionProOnUSB(speedMbps: Int? = 480) -> UsbDeviceFact {
        UsbDeviceFact(productName: "Vision Pro", vendorID: 1452, productID: 4785, speedMbps: speedMbps)
    }

    private func facts(strap: UsbDeviceFact? = nil, answer: StrapKind = .none, virtualDisplay: Bool = false, overCable: Bool? = nil, cards: [CaptureDeviceFact] = []) -> SetupFacts {
        var mac = sampleMac(captureDevices: cards, virtualDisplay: virtualDisplay)
        mac.usbDevices = [UsbDeviceFact(productName: "USB2.0 Hub", vendorID: 0x2109, productID: 0x2822, speedMbps: 480)] + (strap.map { [$0] } ?? [])
        mac.virtualDisplayOverCable = overCable
        return SetupFacts(mac: mac, headset: sampleHeadset(), answers: PersonAnswers(wants: [.macGames, .ps5], strap: answer))
    }

    private func here(_ target: PlayTarget, _ facts: SetupFacts) -> String? {
        tierPositions(for: target, facts: facts, findings: TestFindings(), catalogue: catalogue).first { $0.status == .youAreHere }?.id
    }

    // MARK: Spotting the strap

    @Test func aVisionProOnUSBIsAStrap() throws {
        let plugged = facts(strap: visionProOnUSB())
        #expect(try #require(plugged.strapLink(catalogue: catalogue)).speedMbps == 480)
        #expect(facts().strapLink(catalogue: catalogue) == nil)
        // Another Apple device on USB isn't one.
        let phone = facts(strap: UsbDeviceFact(productName: "iPhone", vendorID: 1452, productID: 4776))
        #expect(phone.strapLink(catalogue: catalogue) == nil)
    }

    @Test func theVisionProsBatteryOnTheMacIsNotAStrap() throws {
        // Seen on 15 Nov 2026: the battery charging from the Mac while the strap
        // carried an Ethernet adapter. It hid the cable behind a strap that wasn't there.
        var onEthernet = facts(strap: UsbDeviceFact(productName: "Apple Vision Pro Battery", vendorID: 1452, productID: 30723, speedMbps: 12))
        #expect(onEthernet.strapLink(catalogue: catalogue) == nil)
        onEthernet.headset?.networkInterfaceTypes = ["wired", "wifi"]
        #expect(onEthernet.headsetOnEthernet(catalogue: catalogue))
        // A file from before the battery was known still leaves it out.
        let older = try JSONDecoder().decode(StrapTable.self, from: Data(#"{"vendorID": 1452, "usbNames": ["Vision Pro"]}"#.utf8))
        #expect(older.usbNotNames == ["Battery"])
    }

    @Test func aStrapPluggedInMeetsTheNeedUnlessItIsAGen1() {
        #expect(facts(strap: visionProOnUSB()).meetsStrapNeed(catalogue: catalogue))
        #expect(!facts(strap: visionProOnUSB(), answer: .gen1).meetsStrapNeed(catalogue: catalogue))
        // Said, but not plugged in, it still counts, as before.
        #expect(facts(answer: .gen2).meetsStrapNeed(catalogue: catalogue))
        #expect(!facts().meetsStrapNeed(catalogue: catalogue))
    }

    @Test func onlyUSB2SpeedIsSlow() {
        #expect(facts(strap: visionProOnUSB(speedMbps: 480)).slowStrapMbps(catalogue: catalogue) == 480)
        #expect(facts(strap: visionProOnUSB(speedMbps: 10_000)).slowStrapMbps(catalogue: catalogue) == nil)
        #expect(facts(strap: visionProOnUSB(speedMbps: nil)).slowStrapMbps(catalogue: catalogue) == nil)
    }

    @Test func pluggingInTheStrapPutsMacGamesOnGold() {
        #expect(here(.macGames, facts()) == "mac-wifi")
        #expect(here(.macGames, facts(strap: visionProOnUSB())) == "mac-cable")
    }

    // MARK: The walk to Gold

    private func cableSteps(_ facts: SetupFacts) throws -> [StepAdvice] {
        try #require(routeAdvice("virtual-display-cable", for: .macGames, facts: facts, catalogue: catalogue)).steps
    }

    @Test func theStrapStepTicksItselfAndWarnsAboutUSB2() throws {
        let waiting = try cableSteps(facts())
        #expect(waiting[0].state == .notYet)
        #expect(waiting[0].checkWarning == nil)

        let slow = try cableSteps(facts(strap: visionProOnUSB()))
        #expect(slow[0].state == .passed)
        #expect(try #require(slow[0].checkWarning).contains("480 Mbps"))

        let fast = try cableSteps(facts(strap: visionProOnUSB(speedMbps: 10_000)))
        #expect(fast[0].checkWarning == nil)
    }

    @Test func theCableStepTicksOnlyWhenThePictureGoesOverTheCable() throws {
        let words = catalogue
        #expect(try cableSteps(facts())[1].checkNote == words.text(.checkCableNoStrap))
        #expect(try cableSteps(facts(strap: visionProOnUSB()))[1].checkNote == words.text(.checkCableNotYet))

        let onWifi = try cableSteps(facts(strap: visionProOnUSB(), virtualDisplay: true, overCable: false))[1]
        #expect(onWifi.state == .notYet)
        #expect(onWifi.checkNote == words.text(.checkCableOnWifi))

        let overCable = try cableSteps(facts(strap: visionProOnUSB(), virtualDisplay: true, overCable: true))[1]
        #expect(overCable.state == .passed)
        #expect(overCable.checkNote == words.text(.checkCablePassed))
    }

    @Test func theCableLinkInTheDiagramShowsItsSpeed() throws {
        let rung = try #require(catalogue.tiers(for: .macGames).first { $0.id == "mac-cable" })
        // USB 2 is plenty for Mac Virtual Display, so it's green with a warning, as in the setup status.
        let slow = try #require(makeTierDiagram(rung, facts: facts(strap: visionProOnUSB()), findings: TestFindings(), catalogue: catalogue))
        #expect(slow.links[0].state == .good)
        #expect(slow.links[0].detail.contains("480 Mbps"))
        #expect(slow.links[0].warning != nil)
        let fast = try #require(makeTierDiagram(rung, facts: facts(strap: visionProOnUSB(speedMbps: 20_000)), findings: TestFindings(), catalogue: catalogue))
        #expect(fast.links[0].state == .good)
        #expect(fast.links[0].detail.contains("20 Gbps"))
        #expect(fast.links[0].warning == nil)
    }

    // MARK: Which link carries the picture

    @Test func theLinkThatSentMoreCarriesThePicture() {
        let strap = catalogue.strap
        // What this Mac measured with Mac Virtual Display on a still screen.
        let overCable = LinkTraffic(before: ["anri2": 9_115_461, "llw0": 73_760_586, "awdl0": 21_948_027, "en0": 1],
                                    after: ["anri2": 9_316_814 + 660_000, "llw0": 73_760_586, "awdl0": 21_950_532, "en0": 90_000_000],
                                    strap: strap)
        #expect(overCable.isOverCable == true)
        let overWifi = LinkTraffic(before: ["anri2": 0, "llw0": 0], after: ["anri2": 4_000, "llw0": 900_000], strap: strap)
        #expect(overWifi.isOverCable == false)
    }

    @Test func tooLittleSentCanNotTell() {
        #expect(LinkTraffic(cableBytes: 3_000, wifiBytes: 500).isOverCable == nil)
        // A still screen, as measured over a strap.
        #expect(LinkTraffic(cableBytes: 20_585, wifiBytes: 0).isOverCable == true)
    }

    @Test func aCounterThatWrapsStillCounts() {
        let traffic = LinkTraffic(before: ["anri2": UInt32.max - 9_999], after: ["anri2": 90_000], strap: catalogue.strap)
        #expect(traffic.cableBytes == 100_000)
    }

    @Test func aLinkThatAppearedInBetweenIsLeftOut() {
        let traffic = LinkTraffic(before: [:], after: ["anri3": 5_000_000], strap: catalogue.strap)
        #expect(traffic.cableBytes == 0)
    }

    // MARK: The port, cable and strap

    /// What this Mac read on 4 Nov: port 2, an Anker 240 W cable that only carries USB 2,
    /// and a strap that calls itself DevBand.
    private func port(cableSpeed: Int? = 480, transports: [String] = ["CC", "USB2", "USB3", "CIO", "DisplayPort"], product: Int = 30727, hasCable: Bool = true) -> StrapPortFact {
        let cable = CableFact(vendorID: 10522, productID: 32864, highestSpeedMbps: cableSpeed, maxAmps: 5, carries240W: true)
        return StrapPortFact(portNumber: 2, portTransports: transports, cable: hasCable ? cable : nil, strapVendorID: 1452, strapProductID: product, strapMakerName: "DevBand")
    }

    private func withPort(_ port: StrapPortFact?, speed: Int? = 480, answer: StrapKind = .none, virtualDisplay: Bool = true, overCable: Bool? = true) -> SetupFacts {
        var setup = facts(strap: visionProOnUSB(speedMbps: speed), answer: answer, virtualDisplay: virtualDisplay, overCable: overCable)
        setup.mac?.strapPort = port
        return setup
    }

    @Test func theCableChipSaysWhatItCarries() throws {
        // The two Anker cables on this Mac, as their chips sent them.
        let anker = try #require(CableFact(vdos: [0x1800291A, 0, 0x82E20000, 0x000A4E40], productType: 3, vendorID: 10522, productID: 33506))
        #expect(anker.highestSpeedMbps == 480)
        #expect(anker.maxAmps == 5)
        #expect(anker.carries240W)
        #expect(!anker.isActive)
        // A 40 Gbps active cable.
        let fast = try #require(CableFact(vdos: [0, 0, 0, 0b011 | 0b01 << 5], productType: 4, vendorID: nil, productID: nil))
        #expect(fast.highestSpeedMbps == 40_000)
        #expect(fast.maxAmps == 3)
        #expect(fast.isActive)
        // Something that isn't a cable.
        #expect(CableFact(vdos: [0, 0, 0, 0], productType: 2, vendorID: nil, productID: nil) == nil)
    }

    @Test func theStrapIsKnownByItsID() {
        #expect(withPort(port()).detectedStrapKind(catalogue: catalogue) == .gen2)
        // Detected wins over what the person said.
        #expect(withPort(port(), answer: .gen1).meetsStrapNeed(catalogue: catalogue))
        // An ID nobody has confirmed falls back to the answer.
        #expect(withPort(port(product: 1), answer: .gen1).strapKind(catalogue: catalogue) == .gen1)
        #expect(!withPort(port(product: 1), answer: .gen1).meetsStrapNeed(catalogue: catalogue))
    }

    @Test func theSlowPartIsNamed() throws {
        let words = catalogue
        #expect(withPort(port())  .strapWarningWords(catalogue: words) == words.text(.strapSlowCable, value: "480 Mbps"))
        #expect(withPort(port(transports: ["CC", "USB2"])).strapWarningWords(catalogue: words) == words.text(.strapSlowPort, value: "480 Mbps"))
        #expect(withPort(port(hasCable: false)).strapWarningWords(catalogue: words) == words.text(.strapSlowNoChip, value: "480 Mbps"))
        #expect(withPort(port(cableSpeed: 40_000)).strapWarningWords(catalogue: words) == words.text(.strapSlowReplug, value: "480 Mbps"))
        #expect(withPort(port(product: 1), answer: .gen1).strapWarningWords(catalogue: words) == words.text(.strapSlowGen1, value: "480 Mbps"))
        #expect(withPort(nil).strapWarningWords(catalogue: words) == words.text(.checkStrapSlow, value: "480 Mbps"))
        #expect(withPort(port(cableSpeed: 40_000), speed: 10_000).strapWarningWords(catalogue: words) == nil)
    }

    // MARK: The fast link

    /// What this Mac read on 5 Nov: the strap on port 2 by a 40 Gbps cable, with a
    /// 20 Gb/s Thunderbolt link beside a USB link that stayed at 480 Mbps.
    private func fastPort(usb4: USB4LinkFact? = USB4LinkFact(speedMbps: 20_000)) -> StrapPortFact {
        let cable = CableFact(vendorID: 11221, productID: 0, highestSpeedMbps: 40_000, maxAmps: 5, carries240W: true)
        return StrapPortFact(portNumber: 2, portTransports: ["CC", "USB2", "USB3", "CIO", "DisplayPort"], cable: cable, strapVendorID: 1452, strapProductID: 30727, strapMakerName: "DevBand", usb4Link: usb4)
    }

    /// The same, after the USB link dropped and only the fast link stayed up.
    private func fastLinkOnly(overCable: Bool? = false) -> SetupFacts {
        var setup = facts(virtualDisplay: true, overCable: overCable)
        setup.mac?.strapPort = fastPort()
        return setup
    }

    @Test func theFastLinksSpeedIsRead() {
        // As this Mac's Thunderbolt port gave it, which System Information called 20 Gb/s.
        #expect(USB4LinkFact(speedCode: 8, width: 2).speedMbps == 20_000)
        #expect(USB4LinkFact(speedCode: 8, width: 1).speedMbps == 10_000)
        #expect(USB4LinkFact(speedCode: 12, width: 2).speedMbps == 40_000)
        // A code this build doesn't know gives no speed rather than a wrong one.
        #expect(USB4LinkFact(speedCode: 99, width: 2).speedMbps == nil)
        #expect(USB4LinkFact(speedCode: 8, width: nil).speedMbps == nil)
    }

    @Test func todaysCableChipSaysFortyGigabits() throws {
        let cable = try #require(CableFact(vdos: [0x1C602BD5, 0, 0, 0x000A4643], productType: 3, vendorID: 11221, productID: 0))
        #expect(cable.highestSpeedMbps == 40_000)
        #expect(cable.maxAmps == 5)
        #expect(cable.carries240W)
        #expect(!cable.isActive)
    }

    @Test func aFastLinkBesideTheUSBLinkIsTheStrapsSpeed() throws {
        let setup = withPort(fastPort(), speed: 480)
        #expect(try #require(setup.strapLink(catalogue: catalogue)).speedMbps == 20_000)
        #expect(setup.slowStrapMbps(catalogue: catalogue) == nil)
        #expect(setup.strapWarningWords(catalogue: catalogue) == nil)
        #expect(!setup.strapMissingUSBLink(catalogue: catalogue))
        let line = picture(setup).macToHeadset
        #expect(line.title == "The strap's cable, 20 Gbps")
        #expect(line.warning == nil)
        #expect(line.detail.contains(catalogue.text(.netDirectFast)))
        #expect(try cableSteps(setup)[0].checkWarning == nil)
    }

    @Test func aFastLinkAloneIsStillTheStrap() throws {
        let setup = fastLinkOnly()
        #expect(try #require(setup.mac).hasStrapCable(catalogue: catalogue))
        #expect(try #require(setup.strapLink(catalogue: catalogue)).speedMbps == 20_000)
        #expect(setup.meetsStrapNeed(catalogue: catalogue))
        #expect(here(.macGames, setup) == "mac-cable")
        #expect(setup.connectedHardware(catalogue: catalogue).contains(HardwareItem.strap.key))
    }

    @Test func aFastLinkWithoutTheUSBLinkSaysToReplug() throws {
        let setup = fastLinkOnly(overCable: false)
        #expect(setup.strapMissingUSBLink(catalogue: catalogue))
        #expect(setup.strapWarningWords(catalogue: catalogue) == catalogue.text(.strapNoUSBLink))
        let steps = try cableSteps(setup)
        #expect(steps[0].state == .passed)
        #expect(steps[0].checkWarning == catalogue.text(.strapNoUSBLink))
        #expect(steps[1].state != .passed)
        #expect(steps[1].checkNote == catalogue.text(.checkCableNoUSBLink))
        let line = picture(setup).macToHeadset
        #expect(line.warning == catalogue.text(.strapNoUSBLink))
        #expect(line.detail.contains(catalogue.text(.netDirectVDOnWifi)))
    }

    @Test func aFastLinkOfUnknownSpeedIsNotCalledSlow() throws {
        let setup = withPort(fastPort(usb4: USB4LinkFact()), speed: 480)
        #expect(try #require(setup.strapLink(catalogue: catalogue)).speedMbps == nil)
        #expect(setup.strapWarningWords(catalogue: catalogue) == nil)
    }

    @Test func anOlderCatalogueStillKnowsTheFastLinksName() throws {
        let json = #"{"vendorID": 1452, "usbNames": ["Vision Pro"]}"#
        let table = try JSONDecoder().decode(StrapTable.self, from: Data(json.utf8))
        #expect(table.isUSB4Name("RealityDevice17,1"))
        #expect(!table.isUSB4Name("MacBook Pro"))
    }

    // MARK: The line straight across

    private func picture(_ facts: SetupFacts) -> NetworkPicture {
        makeNetworkPicture(facts: facts, catalogue: catalogue, testedOn: nil)
    }

    @Test func withNoStrapAndNothingShowingTheLineIsDown() {
        let line = picture(facts()).macToHeadset
        #expect(line.isMissing)
        #expect(line.isDown)
        #expect(line.title == catalogue.text(.netDirectDown))
        #expect(line.parts.isEmpty)
    }

    @Test func theStrapLineNamesItsPortCableAndStrap() {
        let line = picture(withPort(port())).macToHeadset
        #expect(!line.isMissing)
        // USB 2 carries far more than Mac Virtual Display was seen to use: green, with a warning.
        #expect(line.isPerfect)
        #expect(line.warning == catalogue.text(.strapSlowCable, value: "480 Mbps"))
        #expect(line.title == "The strap's cable, 480 Mbps")
        #expect(line.parts == ["Port 2 (Thunderbolt)", "Anker cable, USB 2 only", "Developer Strap, Gen 2"])
        #expect(line.detail.contains(catalogue.text(.netDirectVDHere)))
    }

    @Test func aFastStrapCarryingThePictureIsGreen() {
        let line = picture(withPort(port(cableSpeed: 40_000), speed: 10_000)).macToHeadset
        #expect(line.isPerfect)
        #expect(line.warning == nil)
        #expect(line.parts[1] == "Anker cable, up to 40 Gbps")
        // Fast, but the picture went over Wi-Fi: could be better.
        #expect(!picture(withPort(port(cableSpeed: 40_000), speed: 10_000, overCable: false)).macToHeadset.isPerfect)
    }

    @Test func aTestOverTheCableIsNotCalledTheRouter() {
        var setup = withPort(port())
        setup.testResults.network = NetworkTestResult(averageMbps: 300, worstSecondMbps: 250, medianRoundTripMs: 2, jitterMs: 1, durationSeconds: 10, macInterface: "anri2")
        let drawn = picture(setup)
        #expect(drawn.routerToHeadset.detail == catalogue.text(.netTestOverCable))
        #expect(drawn.macToHeadset.detail.contains("250 Mbps"))
        #expect(drawn.throughRouter == catalogue.text(.netViaRouterNoTest))
        // Over Wi-Fi, it measured the router's side.
        setup.testResults.network?.macInterface = "en0"
        #expect(picture(setup).throughRouter == catalogue.text(.netViaRouter))
        #expect(picture(setup).routerToHeadset.detail != catalogue.text(.netTestOverCable))
    }

    @Test func anEthernetAdapterOnUSB2IsGreenWithAWarning() {
        var setup = facts()
        setup.mac?.ethernet = [EthernetFact(name: "en5", linkSpeedMbps: 2_500, usbSpeedMbps: 480)]
        let link = picture(setup).macToRouter
        #expect(link.isPerfect)
        #expect(link.warning == catalogue.text(.netEthernetUSB2, value: "480 Mbps"))
        setup.mac?.ethernet = [EthernetFact(name: "en5", linkSpeedMbps: 2_500, usbSpeedMbps: 5_000)]
        #expect(picture(setup).macToRouter.isPerfect)
        #expect(picture(setup).macToRouter.warning == nil)
    }
}

@Suite struct HistoryTests {
    let catalogue = Catalogue.builtIn
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func network(_ worst: Double, minutesAgo: Double, interface: String = "en0") -> TestResults {
        TestResults(network: NetworkTestResult(averageMbps: worst, worstSecondMbps: worst, medianRoundTripMs: 5, jitterMs: 2, durationSeconds: 10, measuredOn: now.addingTimeInterval(-minutesAgo * 60), macInterface: interface))
    }

    private func setup(strapSpeed: Int? = nil) -> SetupFacts {
        var mac = sampleMac()
        if let strapSpeed {
            mac.usbDevices = [UsbDeviceFact(productName: "Vision Pro", vendorID: 1452, productID: 4785, speedMbps: strapSpeed)]
            mac.strapPort = StrapPortFact(portNumber: 2, portTransports: ["USB2", "USB3", "CIO"], cable: CableFact(vendorID: 10522, highestSpeedMbps: 480), strapProductID: 30727)
        }
        return SetupFacts(mac: mac, headset: sampleHeadset())
    }

    @Test func aFreshResultIsKeptWithItsSetupOnce() throws {
        var history = TestHistory()
        let first = history.record(network(200, minutesAgo: 1), facts: setup(strapSpeed: 480), catalogue: catalogue, now: now)
        #expect(first)
        // The same result again adds nothing.
        let again = history.record(network(200, minutesAgo: 1), facts: setup(), catalogue: catalogue, now: now)
        #expect(!again)
        let run = try #require(history.runs(of: .network).first)
        #expect(run.setup.hasStrap)
        #expect(run.setup.strapSpeedMbps == 480)
        #expect(run.setup.strapKind == .gen2)
        #expect(run.setup.testInterface == "en0")
        #expect(run.results.encode == nil)
    }

    @Test func anOldResultIsNotGivenTodaysSetup() {
        var history = TestHistory()
        let added = history.record(network(200, minutesAgo: 60), facts: setup(), catalogue: catalogue, now: now)
        #expect(!added)
        #expect(history.runs.isEmpty)
    }

    @Test func onlySoManyRunsOfEachTestAreKept() {
        var history = TestHistory()
        for minute in 0..<(TestHistory.keptPerTest + 5) {
            let at = now.addingTimeInterval(Double(minute) * 60)
            history.record(network(100 + Double(minute), minutesAgo: 0, interface: "en0").shifted(to: at), facts: setup(), catalogue: catalogue, now: at)
        }
        #expect(history.runs(of: .network).count == TestHistory.keptPerTest)
        #expect(history.runs.first?.results.network?.worstSecondMbps == Double(100 + TestHistory.keptPerTest + 4))
    }

    @Test func whatChangedSinceTheRunBelowIsMarked() throws {
        var history = TestHistory()
        history.record(network(46, minutesAgo: 9), facts: setup(), catalogue: catalogue, now: now)
        history.record(network(200, minutesAgo: 1), facts: setup(strapSpeed: 480), catalogue: catalogue, now: now)
        let rows = historyRows(.network, history: history, catalogue: catalogue)
        #expect(rows.count == 2)
        // Newest first. The strap line changed, the Wi-Fi and the test's way didn't.
        let newest = rows[0]
        #expect(newest.result.contains("200 Mbps"))
        #expect(newest.mark == .good)
        #expect(newest.lines.map(\.changed) == [false, false, false, true, false])
        #expect(newest.lines[3].text == "Strap: Port 2 (Thunderbolt), Anker cable, USB 2 only, Developer Strap, Gen 2, at 480 Mbps")
        // The oldest has nothing to compare with.
        #expect(rows[1].lines.allSatisfy { !$0.changed })
        #expect(rows[1].lines[3].text == catalogue.text(.histNoStrap))
        #expect(rows[1].mark == .short)
    }

    @Test func aTestOverTheCableSaysSo() throws {
        var history = TestHistory()
        history.record(network(300, minutesAgo: 1, interface: "anri2"), facts: setup(strapSpeed: 480), catalogue: catalogue, now: now)
        let row = try #require(historyRows(.network, history: history, catalogue: catalogue).first)
        #expect(row.lines[1].text == catalogue.text(.histTestCable))
    }

    @Test func aTestNotRunHasNoSummary() throws {
        #expect(resultSummary(.sharpness, results: TestResults(), catalogue: catalogue) == nil)
        let network = try #require(resultSummary(.network, results: network(46, minutesAgo: 0), catalogue: catalogue))
        #expect(network.mark == .short)
        #expect(network.text.contains("46 Mbps"))
    }

    @Test func aDamagedRunLeavesOutOnlyItself() throws {
        var history = TestHistory()
        history.record(network(200, minutesAgo: 1), facts: setup(), catalogue: catalogue, now: now)
        var json = String(decoding: try JSONEncoder().encode(history), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"runs\":[", with: "\"runs\":[{\"kind\":\"fromTheFuture\"},")
        let read = try JSONDecoder().decode(TestHistory.self, from: Data(json.utf8))
        #expect(read.runs.count == 1)
    }
}

private extension TestResults {
    /// The same network result, measured at another moment.
    func shifted(to date: Date) -> TestResults {
        var copy = self
        copy.network?.measuredOn = date
        return copy
    }
}
