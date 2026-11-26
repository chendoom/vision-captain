// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct PlatformFocusTests {
    let catalogue = Catalogue.builtIn

    private func focus(
        _ target: PlayTarget = .macGames,
        mac: MacFacts = sampleMac(),
        strap: StrapKind = .none,
        network: Double? = 120,
        results: TestResults = TestResults(),
        app: LinkSituation.HeadsetApp = .connected,
        byOwnHardware: Bool = false,
        headsetControllers: [ControllerFact]? = [sampleController],
        headsetKinds: [String] = ["wifi"],
        internet: Double? = nil
    ) -> PlatformFocus {
        var results = results
        if let network { results.network = networkResult(worst: network) }
        // The Mac's internet test, which stands in until the Vision Pro runs its own.
        if let internet { results.internet = InternetTestResult(downloadMbps: internet, uploadMbps: 20, idleDelayMs: 20, busyDelayMs: 40, macConnection: macConnectionKey(mac)) }
        var answers = PersonAnswers(wants: [target])
        answers.strap = strap
        answers.judgesByOwnHardware = byOwnHardware
        var headset = sampleHeadset(controllers: headsetControllers)
        headset.networkInterfaceTypes = headsetKinds
        let facts = SetupFacts(mac: mac, headset: headset, answers: answers, testResults: results)
        let findings = TestFindings(
            network: results.network,
            encode: results.encode,
            virtualDisplayShowing: mac.visionVirtualDisplayActive,
            strapSlow: facts.strapWarningWords(catalogue: catalogue) != nil,
            virtualDisplayOverCable: mac.virtualDisplayOverCable,
            strapOnMac: facts.strapLink(catalogue: catalogue) != nil
        )
        return platformFocus(for: target, facts: facts, findings: findings, headsetApp: app, catalogue: catalogue)
    }

    private func strapped(_ speed: Int, overCable: Bool? = true) -> MacFacts {
        var mac = sampleMac(virtualDisplay: true)
        mac.usbDevices = [UsbDeviceFact(productName: "Vision Pro", vendorID: 1452, productID: 4785, speedMbps: speed)]
        mac.virtualDisplayOverCable = overCable
        return mac
    }

    private func part(_ focus: PlatformFocus, _ picturePart: PicturePart) -> FocusPart? {
        focus.parts.first { $0.key == .part(picturePart) }
    }

    @Test func macGamesIsItsPathThenTheControllerThenTheDisplaySettingsThenMultiplayer() {
        let parts = focus(mac: strapped(480)).parts
        #expect(parts.map(\.key) == [.part(.device(.mac)), .part(.between(.mac, .headset)), .part(.device(.headset)), .controller, .virtualDisplay, .part(.between(.mac, .router))])
        // A link's badge says what it is now, not a number (decided 15 Nov 2026).
        #expect(parts[1].badge == .link(.cable))
        let multiplayer = try? #require(parts.last)
        #expect(multiplayer?.badge == .multiplayer)
        #expect(multiplayer?.isOptional == true)
        #expect(multiplayer?.title == catalogue.text(.focusMultiplayer))
        #expect(multiplayer?.note == nil)
        #expect(parts.filter(\.isOptional).count == 1)
    }

    @Test func onlyThePartsItsGameUsesAreThere() {
        // GeForce NOW never touches this Mac, and has no Mac Virtual Display.
        let keys = focus(.geforceNow).parts.map(\.key)
        #expect(!keys.contains(.part(.device(.mac))))
        #expect(!keys.contains(.part(.between(.mac, .router))))
        #expect(!keys.contains(.virtualDisplay))
        #expect(keys.contains(.part(.between(.router, .headset))))
    }

    @Test func aMacOnWiFiWorksSoItsYellowNotRed() throws {
        let multiplayer = try #require(part(focus(mac: strapped(20_000)), .between(.mac, .router)))
        #expect(multiplayer.grade == .couldBeBetter)
        #expect(multiplayer.improvements.map(\.title) == [catalogue.text(.fixMacNetwork)])
        // Its words are about online play, not streaming to the Vision Pro.
        #expect(multiplayer.rows.first?.detail == catalogue.text(.focusMultiplayerWifi))
        #expect(multiplayer.improvements.first?.text == catalogue.text(.focusMultiplayerWifi))
        let wired = sampleMac(wifi: nil, ethernet: [EthernetFact(name: "en5", linkSpeedMbps: 2500)], virtualDisplay: true)
        #expect(part(focus(mac: wired), .between(.mac, .router))?.grade == .good)
    }

    @Test func multiplayerNeverOpensByItself() {
        // On the cable and fast, only the Mac's Wi-Fi could be better, and that's for multiplayer games only.
        var mac = strapped(20_000)
        mac.virtualDisplaySize = DisplaySizeFact(width: 3840, height: 2160)
        var results = TestResults()
        results.encode = EncodeTestResult(runs: [EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 4.9, p95Ms: 6.8, framesDropped: 0)])
        let focus = focus(mac: mac, results: results)
        #expect(focus.parts.last?.grade == .couldBeBetter)
        #expect(focus.worstPart == nil)
        #expect(focus.verdict.grade == .good)
    }

    @Test func aUSB2CableIsYellowWithItsFixOnTheCable() throws {
        let cable = try #require(part(focus(mac: strapped(480)), .between(.mac, .headset)))
        #expect(cable.grade == .couldBeBetter)
        #expect(cable.rows.contains { $0.id == "strap.link" && $0.grade == .couldBeBetter })
        #expect(cable.improvements.map(\.title) == [catalogue.text(.fixStrapCable)])
    }

    @Test func anOwnedStrapNotPluggedInIsNeverCalledOnTheCable() throws {
        // The person said they own a Gen 2, but it's not on this Mac.
        let focus = focus(mac: sampleMac(virtualDisplay: true), strap: .gen2)
        #expect(focus.verdict.grade == .couldBeBetter)
        #expect(focus.verdict.part == .part(.between(.mac, .headset)))
        let cable = try #require(part(focus, .between(.mac, .headset)))
        #expect(cable.grade == .couldBeBetter)
        #expect(cable.improvements.map(\.title) == [catalogue.text(.fixStrapPlugIn)])
    }

    @Test func onTheCableAndFastIsReady() throws {
        let focus = focus(mac: strapped(20_000))
        // Tests not run yet, other than the network test, don't stop it being green.
        #expect(focus.verdict.grade == .good)
        #expect(focus.verdict.headline == catalogue.text(.verdictBest))
        #expect(part(focus, .between(.mac, .headset))?.grade == .good)
    }

    @Test func theStrapSwitchIsOnTheLinkIntoTheVisionProEitherWay() throws {
        // No strap: Mac games go over Wi-Fi, and the switch is off at the top of that link.
        let wifi = try #require(part(focus(mac: sampleMac(virtualDisplay: true)), .between(.mac, .headset)))
        #expect(wifi.title == catalogue.text(.focusOverWifi))
        #expect(wifi.strapToggle == StrapToggle(isOn: false, isSeen: false))
        #expect(wifi.grade == .couldBeBetter)
        // Said to own one: the same link, now the strap's cable, with the switch on.
        let said = try #require(part(focus(mac: sampleMac(virtualDisplay: true), strap: .gen2), .between(.mac, .headset)))
        #expect(said.strapToggle == StrapToggle(isOn: true, isSeen: false))
        // Plugged in, this Mac sees it, so it stays on.
        #expect(part(focus(mac: strapped(480)), .between(.mac, .headset))?.strapToggle == StrapToggle(isOn: true, isSeen: true))
        // GeForce NOW can go wired through a strap, so its Vision Pro link has it too.
        #expect(part(focus(.geforceNow), .between(.router, .headset))?.strapToggle != nil)
        // Only the link into the Vision Pro has it.
        #expect(focus(mac: strapped(480)).parts.filter { $0.strapToggle != nil }.count == 1)
    }

    @Test func theStandardSizeIsOnlyInTheDisplaySettings() throws {
        let focus = focus(mac: sampleMac(virtualDisplay: true))
        let display = try #require(focus.parts.first { $0.key == .virtualDisplay })
        #expect(display.rows.map(\.id) == ["display.size"])
        #expect(display.improvements.map(\.kind) == [.setting])
        let elsewhere = focus.parts.filter { $0.key != .virtualDisplay }.flatMap { $0.rows.map(\.id) + $0.improvements.map(\.id) }
        #expect(!elsewhere.contains { $0.hasPrefix("display.") || $0 == display.improvements.first?.id })
        #expect(!focus.otherImprovements.contains { $0.kind == .setting })
    }

    @Test func aStandardSizeNeedsNoSetting() throws {
        var mac = sampleMac(virtualDisplay: true)
        mac.virtualDisplaySize = DisplaySizeFact(width: 3840, height: 2160)
        let display = try #require(focus(mac: mac).parts.first { $0.key == .virtualDisplay })
        #expect(display.grade == .good)
        #expect(display.improvements.isEmpty)
    }

    @Test func notShowingThisMacIsNoConnectionSoItsRed() throws {
        // Either way, the link into the Vision Pro says there's no connection.
        let wifi = try #require(part(focus(mac: sampleMac()), .between(.mac, .headset)))
        #expect(wifi.rows.first?.grade == .holdingBack)
        #expect(wifi.grade == .holdingBack)
        let cable = try #require(part(focus(mac: sampleMac(), strap: .gen2), .between(.mac, .headset)))
        #expect(cable.rows.first?.id == "link.connection")
        #expect(cable.grade == .holdingBack)
        // And so does the picture.
        let facts = SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: PersonAnswers(), testResults: TestResults())
        let link = makeNetworkPicture(facts: facts, catalogue: catalogue, testedOn: nil).macToHeadset
        #expect(link.isDown)
        #expect(link.title == catalogue.text(.netDirectDown))
    }

    @Test func showingOverWiFiOnTheCableWayCouldBeBetter() throws {
        let cable = try #require(part(focus(mac: strapped(20_000, overCable: false)), .between(.mac, .headset)))
        #expect(cable.rows.first?.grade == .couldBeBetter)
        let wifiWay = try #require(part(focus(mac: sampleMac(virtualDisplay: true)), .between(.mac, .headset)))
        #expect(wifiWay.rows.first?.grade == .couldBeBetter)
    }

    // MARK: The verdict

    @Test func notShowingThisMacMeansYouCantPlayMacGames() {
        let verdict = focus(mac: sampleMac()).verdict
        #expect(verdict.grade == .holdingBack)
        #expect(verdict.headline == catalogue.text(.verdictCant))
        #expect(verdict.reason == "\(catalogue.text(.compConnection)): \(catalogue.text(.netDirectDown))")
        #expect(verdict.part == .part(.between(.mac, .headset)))
    }

    @Test func overWiFiYouCanPlayWithACompromise() {
        // Green is as good as it gets for anyone, so Wi-Fi with no strap is yellow.
        let verdict = focus(mac: sampleMac(virtualDisplay: true)).verdict
        #expect(verdict.grade == .couldBeBetter)
        #expect(verdict.headline == catalogue.text(.verdictCompromise))
    }

    @Test func aLowerTierIsACompromiseThatNamesTheBetterWay() {
        // 30 Mbps carries GeForce NOW at 1080p, not at its best. On Ethernet the
        // Vision Pro's own link is as good as it gets, so the tier is the compromise.
        let verdict = focus(.geforceNow, network: 30, headsetKinds: ["wired", "wifi"], internet: 30).verdict
        #expect(verdict.grade == .couldBeBetter)
        #expect(verdict.reason?.hasPrefix("Better still: ") == true)
        #expect(verdict.part == nil)
    }

    @Test func byYourOwnHardwareABetterWayLeavesItGreen() {
        // The same lower tier, judged by what you have: green, still naming the better way.
        let verdict = focus(.geforceNow, network: 30, byOwnHardware: true, internet: 30).verdict
        #expect(verdict.grade == .good)
        #expect(verdict.headline == catalogue.text(.verdictBestYours))
        #expect(verdict.reason?.hasPrefix("Better still: ") == true)
        #expect(verdict.part == nil)
    }

    @Test func byYourOwnHardwareAFreeBetterWayStaysYellow() throws {
        // With a capture card on the Mac and a Gen 2 strap, the card straight into
        // the Vision Pro takes nothing new, so it's still a better way you can take.
        var mac = strapped(20_000)
        mac.captureDevices = [CaptureDeviceFact(name: "Elgato 4K X", modelID: "UVC Camera VendorID_4057 ProductID_156", usbSpeedMbps: 10_000)]
        let focus = focus(.ps5, mac: mac, strap: .gen2, byOwnHardware: true)
        #expect(focus.routeID == "capture-mac-display")
        let next = try #require(focus.goFurther)
        #expect(next.id == "next:ps5:capture-headset")
        #expect(!next.needsNewGear)
        #expect(focus.verdict.grade == .couldBeBetter)
        #expect(focus.verdict.part == nil)
    }

    @Test func byYourOwnHardwareVisionCaptainsRemotePlayIsGreenBelowACaptureCard() throws {
        // The only better way takes a capture card: new gear, which leaves it
        // green (decided 25 Nov 2026).
        let focus = focus(.ps5, byOwnHardware: true)
        #expect(focus.routeID == "ps5-vision-captain")
        let next = try #require(focus.goFurther)
        #expect(next.id == "next:ps5:capture-mac")
        #expect(next.needsNewGear)
        #expect(focus.verdict.grade == .good)
        #expect(focus.verdict.headline == catalogue.text(.verdictBestYours))
    }

    /// The owner's decision of 25 Nov 2026: with a Vision Pro, a PS5 and a
    /// controller, and no Mac or capture card, Vision Captain's own Remote Play is
    /// the best way, and "Better still" names a capture card, never Sony's app.
    @Test func withNoMacOrCardThePS5sBestWayIsVisionCaptainAndBetterStillIsACaptureCard() throws {
        var answers = PersonAnswers(wants: [.ps5])
        answers.ownsPS5 = true
        answers.ownsHeadset = true
        let facts = SetupFacts(mac: nil, headset: sampleHeadset(controllers: [sampleController]), answers: answers)
        #expect(!facts.ownsCaptureCard(catalogue: catalogue))
        let findings = makeFindings(facts: facts, testedOn: nil, macIsLive: false, catalogue: catalogue)
        #expect(tierRoute(for: .ps5, facts: facts, findings: findings, catalogue: catalogue)?.id == "ps5-vision-captain")
        let focus = platformFocus(for: .ps5, facts: facts, findings: findings, catalogue: catalogue)
        #expect(focus.routeID == "ps5-vision-captain")
        #expect(focus.ways.first(where: \.isChosen)?.routeID == "ps5-vision-captain")
        #expect(focus.verdict.grade != .holdingBack)
        let reason = try #require(focus.verdict.reason)
        #expect(reason.hasPrefix("Better still: "))
        #expect(!reason.localizedCaseInsensitiveContains("Sony"))
        #expect(!reason.contains("PS Remote Play"))
        #expect(reason.localizedCaseInsensitiveContains("capture card"))
        let next = try #require(focus.goFurther)
        #expect(next.id == "next:ps5:capture-mac")
        #expect(next.tierName == catalogue.ladder.first { $0.id == "capture-mac" }?.shortTitle)
        #expect(reason == catalogue.text(.verdictBetterStill, value: try #require(next.tierName)))
        // Sony's app is no way to choose any more (decided 26 Nov 2026). The ways
        // are listed best first, so Vision Captain's comes after the capture cards',
        // and it is still the one chosen.
        #expect(!focus.ways.contains { $0.routeID == "ps5-sony-mac" })
        #expect(focus.ways.map(\.routeID) == ["capture-direct", "capture-mac-display", "ps5-vision-captain"])
        #expect(wayRoutes(for: .ps5, catalogue: catalogue).map(\.id) == ["capture-direct", "capture-mac-display", "ps5-vision-captain"])
    }

    @Test func byYourOwnHardwareACompromiseInYourSetupStaysYellow() {
        // Wi-Fi with no strap is a compromise in your own setup, whatever green means.
        let verdict = focus(mac: sampleMac(virtualDisplay: true), byOwnHardware: true).verdict
        #expect(verdict.grade == .couldBeBetter)
        #expect(verdict.headline == catalogue.text(.verdictCompromise))
    }

    @Test func withAStrapWiFiThatsFastEnoughIsStillACompromise() throws {
        // A cable is steadier, and with a strap you can plug one in, whatever green means.
        let focus = focus(.geforceNow, strap: .gen2, network: 120, byOwnHardware: true, internet: 120)
        let wifi = try #require(part(focus, .between(.router, .headset)))
        #expect(wifi.grade == .couldBeBetter)
        #expect(wifi.improvements.map(\.title) == [catalogue.text(.fixHeadsetCable)])
        #expect(focus.verdict.grade == .couldBeBetter)
        #expect(focus.verdict.part == .part(.between(.router, .headset)))
    }

    @Test func withoutAStrapFastWiFiIsGreenByYourOwnHardware() throws {
        let yours = focus(.geforceNow, network: 120, byOwnHardware: true, internet: 120)
        #expect(part(yours, .between(.router, .headset))?.grade == .good)
        #expect(yours.verdict.grade == .good)
        // Judged against anyone's best, it says what a cable takes, with nothing to do here.
        let anyone = try #require(part(focus(.geforceNow, network: 120), .between(.router, .headset)))
        #expect(anyone.grade == .couldBeBetter)
        #expect(anyone.improvements.isEmpty)
        #expect(anyone.rows.first?.detail?.contains(catalogue.text(.linkWifiCableNeedsStrap)) == true)
    }

    @Test func withoutAnInternetTestGeforceNowIsNotCheckedYet() {
        // On Ethernet the Vision Pro's own link is fine, but nothing has measured
        // the internet the stream comes over, so it isn't green yet.
        let verdict = focus(.geforceNow, network: nil, headsetKinds: ["wired", "wifi"]).verdict
        #expect(verdict.grade == .unknown)
        #expect(verdict.reason == catalogue.text(.verdictCheckInternetFirst))
        #expect(verdict.part == .part(.between(.source, .router)))
        // With no Vision Pro connected, the Mac offers its own internet test, which it can run.
        let alone = focus(.geforceNow, network: nil, app: .seen(hasKey: true), headsetKinds: ["wired", "wifi"])
        #expect(alone.verdict.grade == .unknown)
        #expect(part(alone, .between(.source, .router))?.rows.first?.test?.test == .internet)
        // Measured by either device, it's judged.
        #expect(focus(.geforceNow, network: nil, headsetKinds: ["wired", "wifi"], internet: 400).verdict.grade != .unknown)
    }

    @Test func withoutTheNetworkTestItsNotCheckedYet() {
        let verdict = focus(.geforceNow, network: nil).verdict
        #expect(verdict.grade == .unknown)
        #expect(verdict.part == .part(.between(.router, .headset)))
    }

    @Test func redOnlyWhenYouCantPlay() throws {
        // Slower than GeForce NOW's lowest tier: can't play.
        #expect(focus(.geforceNow, network: 1).verdict.grade == .holdingBack)
        // A poor smoothness rating or slow encoding is a compromise.
        var results = TestResults()
        results.encode = EncodeTestResult(runs: [EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 30, p95Ms: 40, framesDropped: 9)])
        let mac = try #require(part(focus(mac: strapped(20_000), results: results), .device(.mac)))
        #expect(mac.grade != .holdingBack)
    }

    @Test func aResultNothingCanChangeIsInformationNotYellow() throws {
        // This Mac encodes up to 1080p, and the sharpness test found that's all this person needs.
        var results = TestResults()
        results.sharpness = SharpnessResult(screenWidthDegrees: 60, lowestSameAs4K: .p1080)
        results.encode = EncodeTestResult(runs: [
            EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 4.9, p95Ms: 6.8, framesDropped: 0),
            EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 10.4, p95Ms: 20.8, framesDropped: 1),
        ])
        // The Vision Pro ran at 100 Hz, with a slight stutter.
        results.smoothness = SmoothnessResult(measuredRateBeforeHz: 100, measuredRateAfterHz: 100, reached120Hz: false, personRating: .slightStutter)
        var mac = strapped(20_000)
        mac.virtualDisplaySize = DisplaySizeFact(width: 3840, height: 2160)
        let focus = focus(mac: mac, results: results)
        #expect(part(focus, .device(.mac))?.grade == .good)
        let smooth = try #require(part(focus, .device(.headset))?.rows.first { $0.id == "headset.smoothness" })
        #expect(smooth.grade == .info)
        #expect(smooth.detail?.contains(catalogue.text(.testSmoothSaidStutter)) == true)
        // Neither makes it yellow: nothing here would help.
        #expect(focus.verdict.grade == .good)
    }

    @Test func aMacShortOf4KIsACompromiseUntilTheSharpnessTestSaysItsEnough() throws {
        var results = TestResults()
        results.encode = EncodeTestResult(runs: [
            EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 4.0, p95Ms: 7.2, framesDropped: 0),
            EncodeRun(width: 2560, height: 1440, fps: 60, medianMs: 5.2, p95Ms: 8.6, framesDropped: 0),
            EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 18, p95Ms: 31.5, framesDropped: 4),
        ])
        func encoding(_ need: SharpnessResolution?) throws -> ComponentRow {
            var these = results
            these.sharpness = need.map { SharpnessResult(screenWidthDegrees: 60, lowestSameAs4K: $0) }
            return try #require(part(focus(mac: strapped(20_000), results: these), .device(.mac))?.rows.first { $0.id == "mac.encoding" })
        }
        // Not asked yet: yellow, and it says how to find out.
        let unknown = try encoding(nil)
        #expect(unknown.grade == .couldBeBetter)
        #expect(unknown.detail == catalogue.text(.compEncodeCheck, value: "1440p"))
        // 1080p looked the same as 4K: 1440p is plenty.
        let enough = try encoding(.p1080)
        #expect(enough.grade == .good)
        #expect(enough.detail == catalogue.text(.compEncodeEnough, value: "1080p"))
        // 4K looked sharper: still a compromise.
        #expect(try encoding(.p2160).grade == .couldBeBetter)
    }

    @Test func noControllerOnTheMacMeansYouCantPlayMacGames() throws {
        var mac = strapped(20_000)
        mac.controllers = []
        let focus = focus(mac: mac)
        #expect(focus.verdict.grade == .holdingBack)
        #expect(focus.verdict.part == .controller)
        #expect(focus.verdict.reason == "\(catalogue.text(.compController)): \(catalogue.text(.controllerNotConnected))")
        let controller = try #require(focus.parts.first { $0.key == .controller })
        let guide = try #require(controller.guide)
        #expect(guide.opensBluetooth)
        // Off first, since one still connected to a PS5 won't pair (18 Nov 2026).
        #expect(guide.steps.first?.text == catalogue.text(.controllerStepTurnOff))
        #expect(guide.steps.dropFirst().first?.text == catalogue.text(.controllerStepPairModeNext))
        // The step that names the buttons shows where they are, and only that one.
        #expect(guide.steps.filter { $0.picture == .controllerPairButtons }.map(\.text) == [catalogue.text(.controllerStepPairModeNext)])
        #expect(guide.steps.filter { $0.picture != nil }.count == 1)
    }

    @Test func aControllerOnTheVisionProIsntOneOnTheMac() throws {
        var mac = strapped(20_000)
        mac.controllers = []
        let controller = try #require(focus(mac: mac).parts.first { $0.key == .controller })
        #expect(controller.rows.first?.detail == catalogue.text(.controllerElsewhereHeadset))
    }

    @Test func geforceNowNeedsTheControllerOnTheVisionPro() throws {
        let focus = focus(.geforceNow, network: 120, headsetControllers: [])
        let controller = try #require(focus.parts.first { $0.key == .controller })
        #expect(controller.grade == .holdingBack)
        #expect(controller.guide?.opensBluetooth == false)
        #expect(controller.guide?.steps.map(\.text).contains(catalogue.text(.controllerStepHeadset)) == true)
    }

    @Test func aPairedControllerThatsOffIsTurnedOnNotPairedAgain() throws {
        var mac = strapped(20_000)
        mac.controllers = []
        mac.knownControllers = [ControllerFact(name: "DualSense Edge Wireless Controller", category: "DualSense")]
        let focus = focus(mac: mac, headsetControllers: [])
        let controller = try #require(focus.parts.first { $0.key == .controller })
        #expect(controller.rows.first?.value == catalogue.text(.controllerOff))
        #expect(controller.rows.first?.detail == catalogue.text(.controllerKnownOffMac, value: "DualSense Edge Wireless Controller"))
        #expect(controller.guide?.title == catalogue.text(.controllerTurnOn))
        #expect(controller.guide?.steps.first?.text == catalogue.text(.controllerStepTurnOnMac))
        #expect(focus.verdict.reason == "\(catalogue.text(.compController)): \(catalogue.text(.controllerOff))")
    }

    @Test func aControllerThatCantBeSeenIsNotKnownNotRed() throws {
        // An app that didn't look: grey, and it doesn't stop you playing.
        var mac = strapped(20_000)
        mac.controllers = nil
        let focus = focus(mac: mac)
        #expect(focus.parts.first { $0.key == .controller }?.grade == .unknown)
        #expect(focus.verdict.grade != .holdingBack)
    }

    @Test func eachConnectionKeepsItsOwnNetworkResult() throws {
        let earlier = Date(timeIntervalSinceReferenceDate: 816_262_672)
        let wifi = NetworkTestResult(averageMbps: 48, worstSecondMbps: 36.6, medianRoundTripMs: 11, jitterMs: 20, durationSeconds: 10, measuredOn: earlier)
        let wired = NetworkTestResult(averageMbps: 49, worstSecondMbps: 40.9, medianRoundTripMs: 6.9, jitterMs: 117, durationSeconds: 10, measuredOn: earlier.addingTimeInterval(3600))
        var results = TestResults()
        results.recordNetwork(wifi, on: "wifi-ghz5")
        results.recordNetwork(wired, on: "wifi-ghz5+headset-ethernet")
        #expect(results.network == wired)
        func current(_ kinds: [String]) -> (NetworkTestResult?, String?) {
            var headset = sampleHeadset()
            headset.networkInterfaceTypes = kinds
            let facts = SetupFacts(mac: sampleMac(), headset: headset, answers: PersonAnswers(wants: [.ps5]), testResults: results)
            let now = currentConnectionFacts(facts, catalogue: catalogue)
            return (now.facts.testResults.network, now.testedOn)
        }
        // Back on Wi-Fi, its own result comes back, current on that connection.
        let onWifi = current(["wifi"])
        #expect(onWifi.0 == wifi)
        #expect(onWifi.1 == "wifi-ghz5")
        // On Ethernet again, the wired result.
        #expect(current(["wired", "wifi"]).0 == wired)
        // Results from both apps keep each connection's newer one.
        let merged = TestResults(networkByConnection: ["wifi-ghz5": wifi]).merging(TestResults(networkByConnection: ["wifi-ghz5+headset-ethernet": wired]))
        #expect(merged.networkByConnection?.count == 2)
    }

    @Test func theNetworkTestsDelayHasALineOfItsOwn() throws {
        let rows = focus(.geforceNow, network: 120).parts.flatMap(\.rows)
        let delay = try #require(rows.first { $0.id == "headset.delay" })
        #expect(delay.title == catalogue.text(.compDelay))
        #expect(delay.grade == .info)
    }

    @Test func geforceNowIsJudgedByTheInternetAndTheVisionProsLinkNotTheMacs() throws {
        // The Mac-to-Vision-Pro test is held back by the Mac's Wi-Fi; the internet is fast.
        var results = TestResults()
        results.internet = InternetTestResult(downloadMbps: 369, uploadMbps: 91, idleDelayMs: 23, busyDelayMs: 141, macConnection: "wifi-ghz5")
        let mac = sampleMac(wifi: WiFiFact(band: .ghz5, rateMbps: 1200))
        // On Ethernet only the internet counts: 4K at 90, with nothing better.
        let wired = focus(.geforceNow, mac: mac, network: 41, results: results, headsetKinds: ["wired", "wifi"])
        #expect(wired.goFurther == nil)
        // Its Vision Pro link is green and named for the cable, not judged by the Mac's 41 Mbps.
        let link = try #require(wired.parts.first { $0.key == .part(.between(.router, .headset)) })
        #expect(link.grade == .good)
        #expect(link.rows.first?.value == catalogue.text(.netHeadsetWired))
        #expect(wired.verdict.grade == .good)
        // On Wi-Fi the slower of the two decides: 41 Mbps is 1080p, with 4K at 90 still better.
        let wifi = focus(.geforceNow, mac: mac, network: 41, results: results)
        #expect(wifi.goFurther?.tierName == "4K at 90 fps")
    }

    @Test func aStreamNotFromTheInternetStillJudgesTheVisionProsCableByTheTest() throws {
        // Remote Play streams over the home network, so the network test still judges the cable.
        let focus = focus(.ps5, network: 10, headsetKinds: ["wired", "wifi"])
        let link = try #require(focus.parts.first { $0.key == .part(.between(.router, .headset)) })
        #expect(link.grade != .good)
        #expect(link.rows.first?.value == catalogue.text(.compCableSlowest, value: "10"))
        // And it says what was measured.
        #expect(link.rows.first?.detail?.contains(catalogue.text(.measuredPath, fill: ["mac": catalogue.text(.measuredWifi), "headset": catalogue.text(.measuredEthernet)])) == true)
    }

    @Test func historySaysHowTheVisionProWasConnected() throws {
        var headset = sampleHeadset()
        headset.networkInterfaceTypes = ["wired", "wifi"]
        let facts = SetupFacts(mac: sampleMac(), headset: headset, answers: PersonAnswers(wants: [.ps5]))
        var history = TestHistory()
        let result = NetworkTestResult(averageMbps: 49, worstSecondMbps: 41, medianRoundTripMs: 7, jitterMs: 117, durationSeconds: 10, measuredOn: Date(), macInterface: "en0")
        _ = history.record(TestResults(network: result), facts: facts, catalogue: catalogue)
        let row = try #require(historyRows(.network, history: history, catalogue: catalogue).first)
        #expect(row.lines.map(\.text).contains(catalogue.text(.histHeadsetEthernet)))
        #expect(row.lines.map(\.text).contains(catalogue.text(.histStrapEthernet)))
    }

    @Test func thePS5sOwnLinkIsNamedForIt() throws {
        // The app can't see it, so it says whose it is and what it might be.
        let link = try #require(part(focus(.ps5), .between(.source, .router)))
        #expect(link.title == "PS5's connection")
        #expect(link.note == catalogue.text(.linkConsoleTitle))
    }

    /// An Elgato 4K X linked at 5 Gbps and played sharp, so it's green
    /// (18 Nov 2026), still saying 4K60 needs 10. USB 2 can't carry a picture.
    @Test func aCaptureCardAt5GbpsIsGreenAndUSB2IsRed() throws {
        func shown(_ speed: Int) -> PlatformFocus {
            var card = sampleCard
            card.usbSpeedMbps = speed
            var answers = PersonAnswers(wants: [.ps5])
            answers.ownsPS5 = true
            answers.ownsMac = true
            answers.ownsHeadset = true
            answers.ownsCaptureCard = true
            var results = TestResults()
            results.network = networkResult(worst: 120)
            let mac = sampleMac(captureDevices: [card], virtualDisplay: true)
            let facts = SetupFacts(mac: mac, headset: sampleHeadset(), answers: answers, testResults: results)
            let findings = TestFindings(network: results.network, virtualDisplayShowing: true)
            return platformFocus(for: .ps5, facts: facts, findings: findings, headsetApp: .connected, catalogue: catalogue)
        }
        func cardRow(_ focus: PlatformFocus) -> ComponentRow? {
            focus.parts.flatMap(\.rows).first { $0.id == "card.usb" }
        }
        let fast = shown(10_000)
        #expect(fast.routeID == "capture-mac-display")
        #expect(cardRow(fast)?.grade == .good)
        let five = shown(5_000)
        #expect(five.routeID == "capture-mac-display")
        #expect(cardRow(five)?.grade == .good)
        #expect(cardRow(five)?.detail?.contains("1080p and 1440p at 60") == true)
        // Red at USB 2, so a lower way that can work is shown instead: the tier
        // just below, Vision Captain's own Remote Play.
        #expect(shown(480).routeID == "ps5-vision-captain")
    }

    /// The card on the strap is the direct way, whatever was said about a strap,
    /// and its HDMI turns green once the viewer shows a picture (18 Nov 2026).
    @Test func aCardOnTheStrapIsTheDirectWayAndAPictureProvesTheHDMI() throws {
        func shown(signal: Bool?) -> PlatformFocus {
            var answers = PersonAnswers(wants: [.ps5])
            answers.ownsPS5 = true
            answers.ownsMac = true
            answers.ownsHeadset = true
            var headset = sampleHeadset()
            headset.captureDevices = [sampleCard]
            headset.captureSignal = signal
            var results = TestResults()
            results.network = networkResult(worst: 120)
            let facts = SetupFacts(mac: sampleMac(), headset: headset, answers: answers, testResults: results)
            let findings = TestFindings(network: results.network, virtualDisplayShowing: false)
            return platformFocus(for: .ps5, facts: facts, findings: findings, headsetApp: .connected, catalogue: catalogue)
        }
        func rows(_ focus: PlatformFocus) -> [ComponentRow] { focus.parts.flatMap(\.rows) }
        let waiting = shown(signal: nil)
        #expect(waiting.routeID == "capture-direct")
        #expect(!rows(waiting).contains { $0.value == catalogue.text(.linkHDMISeen) })
        let seen = shown(signal: true)
        #expect(seen.routeID == "capture-direct")
        #expect(rows(seen).contains { $0.value == catalogue.text(.linkHDMISeen) && $0.grade == .good })
        #expect(rows(seen).first { $0.id == "card.card" }?.grade == .good)
        #expect(rows(seen).first { $0.id == "strap.strap" }?.grade == .good)
        // The cable stream above it isn't built, so it doesn't make this yellow,
        // and isn't offered to go further to.
        #expect(seen.verdict.grade == .good, "\(seen.verdict.reason ?? "")")
        #expect(!seen.otherImprovements.contains { $0.kind == .nextTier })
        #expect(!seen.parts.contains { $0.improvements.contains { $0.kind == .nextTier } })
    }

    /// A way played with the Vision Pro alone doesn't wait for the Mac: with the
    /// Mac app away, the card on the strap is judged from what the Vision Pro
    /// sees, and is green, not grey with "open Vision Captain on your Mac"
    /// (decided 19 Nov 2026). A way through the Mac still waits for it.
    @Test func aWayWithoutTheMacIsJudgedWithoutIt() throws {
        func shown(_ way: String, macFacts: Bool = true) -> PlatformFocus {
            var answers = PersonAnswers(wants: [.ps5])
            answers.ownsPS5 = true
            answers.ownsMac = true
            answers.ownsHeadset = true
            answers.soundWay = .tv
            answers.chosenWays = ["ps5": way]
            var headset = sampleHeadset()
            headset.captureDevices = [sampleCard]
            headset.captureSignal = true
            var results = TestResults()
            results.network = networkResult(worst: 120)
            let facts = SetupFacts(mac: macFacts ? sampleMac() : nil, headset: headset, answers: answers, testResults: results)
            let findings = makeFindings(facts: facts, testedOn: nil, macIsLive: false, catalogue: catalogue)
            return platformFocus(for: .ps5, facts: facts, findings: findings, headsetApp: .seen(hasKey: macFacts), catalogue: catalogue)
        }
        for macFacts in [true, false] {
            let direct = shown("capture-direct", macFacts: macFacts)
            let rows = direct.parts.flatMap(\.rows)
            #expect(direct.routeID == "capture-direct")
            #expect(!direct.usesMac(catalogue))
            #expect(!direct.waitsForMac)
            #expect(!rows.contains { $0.id == macAwayRowID })
            #expect(rows.first { $0.id == "card.card" }?.grade == .good)
            #expect(rows.first { $0.id == "strap.strap" }?.grade == .good)
            #expect(rows.first { $0.id == "headset.app" }.map { [$0.value: $0.grade] } == [catalogue.text(.compOpenMacNotNeeded): .good])
            #expect(direct.verdict.grade == .good, "\(direct.verdict.reason ?? "")")
            #expect(direct.ways.first { $0.routeID == "capture-direct" }?.grade == .good)
        }
        // Through the Mac, it still waits for the Mac app.
        let throughMac = shown("capture-mac-display")
        #expect(throughMac.usesMac(catalogue))
        #expect(throughMac.parts.flatMap(\.rows).contains { $0.id == macAwayRowID })
        // Vision Captain's Remote Play runs in the Vision Pro too: its app row needs no Mac.
        let remote = shown("ps5-vision-captain")
        #expect(!remote.usesMac(catalogue))
        #expect(remote.parts.flatMap(\.rows).first { $0.id == "headset.app" }?.grade == .good)
        #expect(remote.verdict.reason != catalogue.text(.focusOpenMacApp))
    }

    /// The direct way's sound, chosen from four ways (decided 18 Nov 2026). The
    /// Mac's relay counts as chosen while the headset plays it.
    @Test func theDirectWayHasASoundPartToChooseFrom() throws {
        func shown(_ way: SoundWay?, relaying: Bool = false) -> FocusPart? {
            var answers = PersonAnswers(wants: [.ps5])
            answers.ownsPS5 = true
            answers.ownsMac = true
            answers.ownsHeadset = true
            answers.soundWay = way
            var headset = sampleHeadset()
            headset.captureDevices = [sampleCard]
            headset.captureSignal = true
            headset.soundFromMac = relaying
            var results = TestResults()
            results.network = networkResult(worst: 120)
            let facts = SetupFacts(mac: sampleMac(wifi: nil, ethernet: [EthernetFact(name: "en9", linkSpeedMbps: 1000)]), headset: headset, answers: answers, testResults: results)
            let findings = TestFindings(network: results.network, virtualDisplayShowing: false)
            return platformFocus(for: .ps5, facts: facts, findings: findings, headsetApp: .connected, catalogue: catalogue).parts.first { $0.key == .sound }
        }
        let none = try #require(shown(nil))
        #expect(none.soundChoice?.options.map(\.way) == SoundWay.allCases)
        #expect(none.soundChoice?.chosen == nil)
        #expect(none.grade == .unknown)
        #expect(try #require(shown(.tv)).grade == .good)
        #expect(try #require(shown(.fromMac)).grade == .couldBeBetter, "chosen, but the Mac isn't relaying yet")
        let relayed = try #require(shown(nil, relaying: true))
        #expect(relayed.soundChoice?.chosen == .fromMac)
        #expect(relayed.grade == .good)
        // A way whose sound reaches the Vision Pro has no sound part.
        #expect(focus(.ps5).parts.allSatisfy { $0.key != .sound })
    }

    /// What this app can't see, the person signs off (decided 18 Nov 2026).
    @Test func theConsolesLinkAndTheHDMICanBeSignedOff() throws {
        func shown(_ said: [String: String]) -> PlatformFocus {
            var answers = PersonAnswers(wants: [.ps5])
            answers.ownsPS5 = true
            answers.ownsMac = true
            answers.ownsHeadset = true
            answers.ownsCaptureCard = true
            answers.playsMultiplayer = true
            answers.saidSo = said
            var results = TestResults()
            results.network = networkResult(worst: 120)
            let facts = SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: answers, testResults: results)
            let findings = TestFindings(network: results.network, virtualDisplayShowing: false)
            return platformFocus(for: .ps5, facts: facts, findings: findings, headsetApp: .connected, catalogue: catalogue)
        }
        func row(_ focus: PlatformFocus, _ id: String) -> ComponentRow? { focus.parts.flatMap(\.rows).first { $0.id == id } }
        let unsaid = shown([:])
        let console = try #require(row(unsaid, "multiplayer.console"))
        #expect(console.grade == .unknown)
        #expect(console.ask?.options.map(\.value) == ["cable", "wifi"])
        #expect(row(shown([SaidSo.console: "cable"]), "multiplayer.console")?.grade == .good)
        #expect(row(shown([SaidSo.console: "wifi"]), "multiplayer.console")?.grade == .couldBeBetter)
    }

    /// Every built way to play a platform, to choose from; the chosen one shows
    /// (decided 18 Nov 2026).
    @Test func thePS5sWaysCanBeChosen() throws {
        func shown(_ chosen: String?) -> PlatformFocus {
            var answers = PersonAnswers(wants: [.ps5])
            answers.ownsPS5 = true
            answers.ownsMac = true
            answers.ownsHeadset = true
            answers.ownsCaptureCard = true
            if let chosen { answers.chosenWays = ["ps5": chosen] }
            var results = TestResults()
            results.network = networkResult(worst: 120)
            let facts = SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: answers, testResults: results)
            let findings = TestFindings(network: results.network, virtualDisplayShowing: false)
            return platformFocus(for: .ps5, facts: facts, findings: findings, headsetApp: .connected, catalogue: catalogue)
        }
        let best = shown(nil)
        // Listed best first, Vision Captain's own Remote Play too (decided 26 Nov 2026).
        #expect(best.ways.map(\.routeID) == ["capture-direct", "capture-mac-display", "ps5-vision-captain"])
        #expect(best.ways.filter(\.isChosen).map(\.routeID) == [best.routeID].compactMap { $0 })
        #expect(best.ways.first { $0.routeID == "ps5-vision-captain" }?.startsOn == .headset)
        // In the drop-down each says where it starts, unless its title already does
        // (decided 19 Nov 2026). Remote Play's names the app it runs in, so it
        // needs nothing after it (decided 26 Nov 2026).
        #expect(best.ways.map(\.titleSaysWhere) == [false, false, true])
        #expect(best.ways.map { $0.menuTitle(catalogue) } == [
            "Capture card straight into your Vision Pro",
            "Capture card through your Mac",
            "Remote Play in Vision Captain",
        ])
        // No PS5 title lacks where it starts now; Portal for Xbox's still gets it added.
        let portal = try #require(focus(.xbox).ways.first { $0.routeID == "xbox-portal" })
        #expect(!portal.titleSaysWhere)
        #expect(portal.menuTitle(catalogue) == "Portal for Xbox, in the Vision Pro")
        let remote = shown("ps5-vision-captain")
        #expect(remote.routeID == "ps5-vision-captain")
        #expect(remote.ways.first(where: \.isChosen)?.routeID == "ps5-vision-captain")
        // A way that's gone from the catalogue falls back to the best.
        #expect(shown("gone").routeID == best.routeID)
    }

    @Test func ps5ComesWithVersion11AndXboxIsStillComingSoon() {
        // 1.0, which App Review saw without PS5, keeps it coming soon; 1.1 offers it.
        #expect(catalogue.comingSoon(forAppVersion: "1.0") == [.ps5, .xbox])
        #expect(catalogue.comingSoon(forAppVersion: "1.1") == [.xbox])
        #expect(catalogue.comingSoon(forAppVersion: "1.2.3") == [.xbox])
        #expect(catalogue.comingSoon(forAppVersion: "0.9") == [.ps5, .xbox])
    }

    @Test func aPublishedFileCantSwitchXboxOnInThisBuild() throws {
        // App Review saw this build without Xbox, so nothing the file says offers it.
        let opened = try Catalogue.decode(CatalogueFile.edited { $0["comingSoon"] = [String]() })
        #expect(opened.comingSoon(forAppVersion: "9.9") == [.xbox])
        let fromNow = try Catalogue.decode(CatalogueFile.edited { $0["availableFrom"] = ["xbox": "1.0", "ps5": "1.1"] })
        #expect(fromNow.comingSoon(forAppVersion: "1.1") == [.xbox])
        #expect(!fromNow.offers(.xbox, toAppVersion: "2.0"))
    }

    @Test func geforceNowsInternetHasTheInternetTest() throws {
        // GeForce NOW streams over the Vision Pro's internet, so its internet part runs the Vision Pro's internet test.
        let rows = focus(.geforceNow, network: 120).parts.flatMap(\.rows)
        #expect(rows.contains { $0.test?.test == .headsetInternet })
        #expect(!rows.contains { $0.test?.test == .internet })
    }

    // MARK: The Vision Pro's connection and the Mac's

    /// The test setup on 15 Nov 2026: the Mac's internet measured on 5 GHz Wi-Fi,
    /// the Vision Pro on Ethernet through the strap.
    private func geforceNowOnTheCable(macBand: WiFiBand, headsetInternet: InternetTestResult? = nil, headsetKinds: [String] = ["wired", "wifi"]) -> PlatformFocus {
        var results = TestResults()
        results.internet = InternetTestResult(downloadMbps: 369, uploadMbps: 91, idleDelayMs: 23, busyDelayMs: 141, macConnection: "wifi-ghz5")
        results.headsetInternet = headsetInternet
        let mac = sampleMac(wifi: WiFiFact(band: macBand, rateMbps: 1200))
        return focus(.geforceNow, mac: mac, strap: .gen2, network: nil, results: results, headsetKinds: headsetKinds)
    }

    @Test func geforceNowStaysGreenWhenTheMacMovesToAnotherWiFiBand() throws {
        // Closing Mac Virtual Display moved the Mac from 5 GHz to 6 GHz. GeForce
        // NOW never touches the Mac, so nothing about it goes grey.
        let focus = geforceNowOnTheCable(macBand: .ghz6)
        let internet = try #require(part(focus, .between(.source, .router)))
        #expect(internet.grade == .good)
        #expect(internet.title == catalogue.text(.focusHeadsetInternet))
        #expect(internet.note == catalogue.text(.focusMeasuredFromMac))
        let cable = try #require(part(focus, .between(.router, .headset)))
        #expect(cable.grade == .good)
        #expect(cable.title == catalogue.text(.focusHeadsetConnection))
        #expect(cable.note == catalogue.text(.netHeadsetWired))
        // The network test from the Mac has no say over the cable.
        #expect(!cable.rows.contains { $0.test != nil })
        #expect(focus.verdict.grade == .good)
    }

    @Test func geforceNowsSettingFollowsTheStreamNotTheMacsWiFiTest() throws {
        // No network test on the Mac's new band, but the stream is measured: 4K at 90, not "test the Wi-Fi first".
        let focus = geforceNowOnTheCable(macBand: .ghz6)
        let settings = (focus.parts.flatMap(\.improvements) + focus.otherImprovements).filter { $0.kind == .setting }.map(\.title)
        #expect(settings == ["Choose 4K at 90 fps in GeForce NOW"])
    }

    @Test func theVisionProsOwnInternetTestJudgesGeforceNow() throws {
        // Measured in the Vision Pro on the cable: its own numbers, and no "from your Mac".
        let own = InternetTestResult(downloadMbps: 40, uploadMbps: 20, idleDelayMs: 12, busyDelayMs: 30, headsetConnection: "ethernet")
        let focus = geforceNowOnTheCable(macBand: .ghz6, headsetInternet: own)
        let internet = try #require(part(focus, .between(.source, .router)))
        #expect(internet.note == nil)
        #expect(internet.rows.first?.value.contains(catalogue.text(.linkInternetMeasuredHere, fill: ["value": "40 Mbps", "need": "25"])) == true)
        // 40 Mbps is 1080p, so 4K at 90 is still better.
        #expect(focus.goFurther?.tierName == "4K at 90 fps")
        // Measured on Wi-Fi, it says nothing about the cable: the Mac stands in again.
        let onWifi = InternetTestResult(downloadMbps: 40, uploadMbps: 20, idleDelayMs: 12, busyDelayMs: 30, headsetConnection: "wifi")
        let back = geforceNowOnTheCable(macBand: .ghz6, headsetInternet: onWifi)
        #expect(part(back, .between(.source, .router))?.note == catalogue.text(.focusMeasuredFromMac))
        #expect(back.goFurther == nil)
    }

    @Test func internetTooSlowForTheLowestTierCantPlayGeforceNow() throws {
        // 5 Mbps is under what 720p needs. Measured in the Vision Pro, that's can't play.
        let tooSlow = InternetTestResult(downloadMbps: 5, uploadMbps: 1, idleDelayMs: 12, busyDelayMs: 30, headsetConnection: "ethernet")
        let slow = geforceNowOnTheCable(macBand: .ghz6, headsetInternet: tooSlow)
        #expect(part(slow, .between(.source, .router))?.grade == .holdingBack)
        #expect(slow.verdict.grade == .holdingBack)
        // Measured from the Mac it only stands in, and the Mac's own Wi-Fi can
        // make it read lower, so it's a compromise, never can't.
        var results = TestResults()
        results.internet = InternetTestResult(downloadMbps: 5, uploadMbps: 1, idleDelayMs: 23, busyDelayMs: 141, macConnection: "wifi-ghz5")
        let fromMac = focus(.geforceNow, mac: sampleMac(wifi: WiFiFact(band: .ghz5, rateMbps: 1200)), strap: .gen2, network: nil, results: results, headsetKinds: ["wired", "wifi"])
        #expect(part(fromMac, .between(.source, .router))?.grade == .couldBeBetter)
        // Enough for the lowest tier and short of the best is still a compromise.
        let own = InternetTestResult(downloadMbps: 20, uploadMbps: 5, idleDelayMs: 12, busyDelayMs: 30, headsetConnection: "ethernet")
        let enough = geforceNowOnTheCable(macBand: .ghz6, headsetInternet: own)
        #expect(part(enough, .between(.source, .router))?.grade != .holdingBack)
    }

    @Test func onWiFiTheVisionProsOwnInternetTestJudgesItsWiFi() throws {
        // No network test from the Mac at all: what came in over the Wi-Fi judges it.
        let own = InternetTestResult(downloadMbps: 300, uploadMbps: 20, idleDelayMs: 12, busyDelayMs: 30, headsetConnection: "wifi")
        let focus = geforceNowOnTheCable(macBand: .ghz6, headsetInternet: own, headsetKinds: ["wifi"])
        let wifi = try #require(part(focus, .between(.router, .headset)))
        #expect(wifi.note == catalogue.text(.netHeadsetWifi))
        #expect(wifi.rows.first?.value == catalogue.text(.compWifiFromInternet, value: "300"))
        // Fast enough, but the strap could take a cable.
        #expect(wifi.grade == .couldBeBetter)
        #expect(focus.verdict.grade != .unknown)
    }

    @Test func multiplayerSaysItIsTheMacsConnectionAndInternet() throws {
        var answers = PersonAnswers(wants: [.macGames])
        answers.playsMultiplayer = true
        let facts = SetupFacts(mac: sampleMac(virtualDisplay: true), headset: sampleHeadset(), answers: answers)
        let focus = platformFocus(for: .macGames, facts: facts, findings: TestFindings(virtualDisplayShowing: true), catalogue: catalogue)
        let multiplayer = try #require(focus.parts.first { $0.badge == .multiplayer })
        #expect(multiplayer.rows.map(\.title) == [catalogue.text(.compMacConnection), catalogue.text(.compMacInternet)])
    }

    @Test func eachWayToPlaySaysHowToStartAGame() throws {
        // Mac games on a fast strap: open the game on the Mac, with its apps offered.
        let play = try #require(focus(mac: strapped(20_000)).play)
        #expect(play.steps.count >= 2)
        #expect(play.macApps.contains("com.valvesoftware.steam"))
        // Every way people play today has its steps; a capture card's viewer isn't built yet.
        for route in catalogue.routes where route.kind == .guide && !route.id.hasPrefix("capture") {
            #expect(route.play?.steps.isEmpty == false, "\(route.id) has no steps to start playing")
        }
    }

    @Test func smoothToYouIsGreenWhateverTheRate() throws {
        var results = TestResults()
        results.smoothness = SmoothnessResult(measuredRateBeforeHz: 100, measuredRateAfterHz: 100, reached120Hz: false, personRating: .smooth)
        let smooth = try #require(part(focus(mac: strapped(20_000), results: results), .device(.headset))?.rows.first { $0.id == "headset.smoothness" })
        #expect(smooth.grade == .good)
    }

    @Test func worstGradeIgnoresInformation() {
        #expect(worstGrade([.good, .info]) == .good)
        #expect(worstGrade([.info, .unknown]) == .info)
        #expect(worstGrade([.couldBeBetter, .info]) == .couldBeBetter)
    }

    @Test func theVerdictSaysWhatInShortAndThePartSaysWhy() throws {
        let focus = focus(mac: strapped(480))
        #expect(focus.verdict.grade == .couldBeBetter)
        #expect(focus.verdict.reason == "\(catalogue.text(.compLinkSpeed)): 480 Mbps")
        // The why is only in the part, which opens by itself.
        let cable = try #require(focus.worstPart)
        #expect(cable.rows.contains { $0.detail?.contains("480") == true })
        #expect(focus.verdict.reason?.contains("USB 2 speed") == false)
    }

    @Test func whenTheBestWayCantWorkNowALowerOneThatCanIsShown() throws {
        // PS5 with a capture card on the Mac: that way needs Mac Virtual Display, which
        // isn't showing. The tier below, Vision Captain's own Remote Play, needs no Mac.
        var answers = PersonAnswers(wants: [.ps5])
        answers.ownsPS5 = true
        answers.ownsMac = true
        answers.ownsHeadset = true
        answers.ownsCaptureCard = true
        var results = TestResults()
        results.network = networkResult(worst: 120)
        let mac = sampleMac(captureDevices: [CaptureDeviceFact(name: "Elgato 4K X", modelID: "UVC Camera VendorID_4057 ProductID_156", usbSpeedMbps: 10_000)])
        let facts = SetupFacts(mac: mac, headset: sampleHeadset(), answers: answers, testResults: results)
        let findings = TestFindings(network: results.network, virtualDisplayShowing: false)
        let best = try #require(tierRoute(for: .ps5, facts: facts, findings: findings, catalogue: catalogue))
        let focus = platformFocus(for: .ps5, facts: facts, findings: findings, catalogue: catalogue)
        #expect(best.id == "capture-mac-display")
        #expect(focus.routeID == "ps5-vision-captain")
        #expect(focus.verdict.grade == .couldBeBetter)
        let way = try #require(focus.wayTitle)
        #expect(focus.verdict.reason?.contains("With \(way) for now") == true)
        #expect(focus.verdict.reason?.contains(best.title) == true)
        #expect(focus.verdict.reason?.contains(catalogue.text(.netDirectDownText)) == true)

        // Showing this Mac, the best way is back.
        var showing = mac
        showing.visionVirtualDisplayActive = true
        let back = platformFocus(for: .ps5, facts: SetupFacts(mac: showing, headset: sampleHeadset(), answers: answers, testResults: results), findings: TestFindings(network: results.network, virtualDisplayShowing: true), catalogue: catalogue)
        #expect(back.routeID == best.id)
    }

    // MARK: In the Vision Pro, before the Mac app connects

    private func awayFromTheMac(_ target: PlayTarget, answers: PersonAnswers? = nil) -> PlatformFocus {
        var results = TestResults()
        results.network = networkResult(worst: 120)
        // The Vision Pro measured its own internet, which needs no Mac.
        results.headsetInternet = InternetTestResult(downloadMbps: 120, uploadMbps: 20, idleDelayMs: 12, busyDelayMs: 30, headsetConnection: "wifi")
        let facts = SetupFacts(mac: strapped(20_000), headset: sampleHeadset(), answers: answers ?? PersonAnswers(wants: [target]), testResults: results)
        let findings = makeFindings(facts: facts, testedOn: nil, macIsLive: false, catalogue: catalogue)
        return platformFocus(for: target, facts: facts, findings: findings, catalogue: catalogue)
    }

    @Test func withoutTheMacAppMacGamesWaitsForIt() throws {
        let focus = awayFromTheMac(.macGames)
        #expect(focus.verdict.grade == .unknown)
        #expect(focus.verdict.reason == catalogue.text(.focusOpenMacApp))
        // What the Mac last said isn't shown as if it were now, and nothing asks to be fixed.
        let cable = try #require(part(focus, .between(.mac, .headset)))
        #expect(cable.rows.map(\.id) == ["mac.away"])
        #expect(cable.improvements.isEmpty)
        // The switch is the person's answer, so it stays.
        #expect(cable.strapToggle != nil)
    }

    @Test func withoutTheMacAppAWayThatDoesntNeedItIsJudgedAsUsual() {
        #expect(awayFromTheMac(.geforceNow).verdict.grade != .unknown)
    }

    @Test func withoutTheMacAppPS5FallsBackToAWayWithoutIt() {
        var answers = PersonAnswers(wants: [.ps5])
        answers.ownsPS5 = true
        answers.ownsMac = true
        answers.ownsHeadset = true
        // The capture card's way goes through the Mac. Vision Captain's own Remote Play doesn't.
        answers.ownsCaptureCard = true
        let focus = awayFromTheMac(.ps5, answers: answers)
        #expect(focus.routeID == "ps5-vision-captain")
        #expect(!focus.waitsForMac)
        #expect(focus.verdict.reason?.contains(catalogue.text(.focusOpenMacApp)) == true)
    }

    @Test func theVisionProSeesTheStrapTheMacSees() throws {
        // A Gen 2 strap on a USB 2 cable shows only as the Vision Pro on USB.
        var mac = strapped(480)
        mac.usbDevices.append(UsbDeviceFact(productName: "Alex's keyboard", vendorID: 1, productID: 2))
        mac.audioInputs = ["Alex's AirPods"]
        let shared = mac.sharedWithHeadset(catalogue: catalogue)
        #expect(shared.usbDevices.count == 1)
        #expect(!shared.usbDevices.contains { $0.productName.contains("Alex") })
        #expect(shared.audioInputs.isEmpty)
        // Judged in the Vision Pro, it's the same cable as on the Mac.
        let onMac = try #require(part(focus(mac: mac), .between(.mac, .headset)))
        let inVisionPro = try #require(part(focus(mac: shared), .between(.mac, .headset)))
        #expect(inVisionPro.title == onMac.title)
        #expect(inVisionPro.rows == onMac.rows)
    }

    // MARK: The same screen in both apps

    @Test func theNewestScreenWinsAndSurvivesTheTrip() throws {
        var mac = ScreenState()
        mac.change { $0.platform = .ps5 }
        var headset = ScreenState()
        headset.setOpen([.part(.between(.mac, .headset)), .virtualDisplay], on: .macGames)
        // The Vision Pro changed last, so both take its state.
        #expect(mac.newest(headset) == headset)
        #expect(headset.newest(mac) == headset)
        // Sent as part of the facts, it comes back the same.
        let facts = SetupFacts(screen: headset)
        let decoded = try JSONDecoder().decode(SetupFacts.self, from: JSONEncoder().encode(facts))
        #expect(decoded.screen == headset)
        #expect(decoded.screen?.open(on: .macGames) == [.part(.between(.mac, .headset)), .virtualDisplay])
        #expect(decoded.screen?.open(on: .ps5) == nil)
    }

    @Test func onlyWhatsUsedIsSharedAndOffUntilChosen() throws {
        // A state saved or sent before the switch existed reads as off.
        let older = try JSONDecoder().decode(ScreenState.self, from: Data(#"{"platform": "xbox", "openParts": {}, "layout": {}}"#.utf8))
        #expect(older.simplePicture == nil)
        var headset = ScreenState()
        headset.change { $0.simplePicture = true }
        #expect(headset.changedOn != nil)
        // The Mac takes it from the Vision Pro, as it does the platform.
        #expect(ScreenState().newest(headset).simplePicture == true)
        let decoded = try JSONDecoder().decode(SetupFacts.self, from: JSONEncoder().encode(SetupFacts(screen: headset)))
        #expect(decoded.screen?.simplePicture == true)
    }

    @Test func noChangeKeepsItsDate() {
        var state = ScreenState()
        state.change { $0.platform = .xbox }
        let date = state.changedOn
        state.change { $0.platform = .xbox }
        #expect(state.changedOn == date)
    }

    // MARK: The internet test

    /// Parts of `networkQuality -c` from a MacBook Air on 13 Nov 2026.
    private let networkQualityOutput = #"{"base_rtt": 19.44, "dl_throughput": 405833344, "ul_throughput": 71976520, "responsiveness": 490.098, "interface_name": "en0"}"#

    @Test func macOSsNetworkTestIsRead() throws {
        let result = try #require(InternetTestResult(networkQualityJSON: Data(networkQualityOutput.utf8), macConnection: "wifi-ghz5"))
        #expect(Int(result.downloadMbps.rounded()) == 406)
        #expect(Int(result.uploadMbps.rounded()) == 72)
        #expect(Int(result.idleDelayMs.rounded()) == 19)
        // 490 round trips a minute is about 122 ms each while busy.
        #expect(Int(result.busyDelayMs.rounded()) == 122)
        #expect(InternetTestResult(networkQualityJSON: Data("{}".utf8), macConnection: nil) == nil)
    }

    private func internetRow(_ busy: Double, measuredOn connection: String? = nil) throws -> ComponentRow {
        var results = TestResults()
        let mac = strapped(20_000)
        results.internet = InternetTestResult(downloadMbps: 400, uploadMbps: 70, idleDelayMs: 19, busyDelayMs: busy, macConnection: connection ?? macConnectionKey(mac))
        let multiplayer = try #require(focus(mac: mac, results: results).parts.last)
        return try #require(multiplayer.rows.first { $0.id == "mac.internet" })
    }

    @Test func littleDelayWhenBusyIsGreenForOnlinePlay() throws {
        #expect(try internetRow(40).grade == .good)
        #expect(try internetRow(122).grade == .couldBeBetter)
        #expect(try internetRow(122).test?.test == .internet)
    }

    @Test func anInternetResultFromAnotherConnectionIsOutOfDate() throws {
        #expect(try internetRow(40, measuredOn: "ethernet-1000").grade == .unknown)
    }

    @Test func geForceNowsInternetLinkUsesTheMeasuredDownload() throws {
        var results = TestResults()
        results.network = networkResult(worst: 120)
        let mac = sampleMac()
        results.internet = InternetTestResult(downloadMbps: 400, uploadMbps: 70, idleDelayMs: 19, busyDelayMs: 40, macConnection: macConnectionKey(mac))
        let facts = SetupFacts(mac: mac, headset: sampleHeadset(), answers: PersonAnswers(wants: [.geforceNow]), testResults: results)
        let focus = platformFocus(for: .geforceNow, facts: facts, findings: makeFindings(facts: facts, testedOn: nil, catalogue: catalogue), catalogue: catalogue)
        let internet = try #require(focus.parts.first { $0.badge == .link(.internet) })
        #expect(internet.grade == .good)
    }

    // MARK: Ways chosen, and where things are plugged in

    private func ps5(way: String? = nil, headset: HeadsetFacts = sampleHeadset(), mac: MacFacts = sampleMac(), network: Double = 120, ownsCard: Bool = false, in other: Catalogue? = nil) -> PlatformFocus {
        let catalogue = other ?? self.catalogue
        var results = TestResults()
        results.network = networkResult(worst: network)
        var answers = PersonAnswers(wants: [.ps5], ownsPS5: true, ownsCaptureCard: ownsCard)
        if let way { answers.chosenWays = ["ps5": way] }
        let facts = SetupFacts(mac: mac, headset: headset, answers: answers, testResults: results)
        return platformFocus(for: .ps5, facts: facts, findings: makeFindings(facts: facts, testedOn: nil, catalogue: catalogue), headsetApp: .connected, catalogue: catalogue)
    }

    /// The Vision Pro on Ethernet through the strap, its controller paired with it and not the Mac.
    private func onEthernet(way: String? = "ps5-vision-captain", ownsCard: Bool = false, in other: Catalogue? = nil) -> PlatformFocus {
        var headset = sampleHeadset()
        headset.networkInterfaceTypes = ["wired", "wifi"]
        return ps5(way: way, headset: headset, mac: sampleMac(virtualDisplay: true, controllers: []), ownsCard: ownsCard, in: other)
    }

    @Test func aWaysMarkComesFromItsOwnParts() throws {
        // Vision Captain's Remote Play with every part green is green in the list, though the
        // verdict is yellow because a capture card would be better (decided 19 and 25 Nov 2026).
        let remote = onEthernet()
        #expect(remote.verdict.grade == .couldBeBetter)
        #expect(remote.verdict.part == nil)
        #expect(remote.ways.first { $0.routeID == "ps5-vision-captain" }?.grade == .good)
        // Owning a capture card doesn't change its own mark.
        #expect(onEthernet(ownsCard: true).ways.first { $0.routeID == "ps5-vision-captain" }?.grade == .good)
    }

    @Test func betterStillSaysWhatTheBetterWayNeeds() throws {
        // Vision Captain's own Remote Play now names a capture card as the better way.
        // That takes new gear, so nothing is added about what stops it.
        let remote = onEthernet()
        let shown = try #require(remote.verdict.reason)
        #expect(shown == catalogue.text(.verdictBetterStill, value: try #require(remote.goFurther?.tierName)))
        #expect(!shown.contains("Sony"))

        // No PS5 tier above the one you stand on is free and stopped any more, and
        // no PS5 way of the real file plays through the Mac without a card, so the
        // rule is asked directly of a catalogue with one: "Other app on your Mac",
        // which can't work while the controller is paired with the Vision Pro and
        // not the Mac. Were it the better way, the verdict that names it would also say so.
        let below = try CatalogueFile.withAFreeWayBelowThePS5sBest()
        #expect(onEthernet(in: below).ways.first { $0.routeID == CatalogueFile.wayBelowID }?.grade == .holdingBack)
        func naming(_ focus: PlatformFocus) throws -> PlatformFocus {
            let rung = try #require(below.ladder.first { $0.id == CatalogueFile.rungBelowID })
            let tier = try #require(rung.shortTitle)
            let further = Improvement(id: "next:ps5:\(rung.id)", kind: .nextTier, title: tier, text: "", parts: [], tierName: tier, needsNewGear: false)
            let better = catalogue.text(.verdictBetterStill, value: tier)
            return PlatformFocus(
                target: .ps5,
                verdict: PlatformVerdict(grade: .couldBeBetter, headline: focus.verdict.headline, reason: better, part: nil),
                wayTitle: focus.wayTitle,
                routeID: focus.routeID,
                parts: focus.parts,
                otherImprovements: focus.otherImprovements,
                goFurther: further
            )
        }
        func said(headset: HeadsetFacts, mac: MacFacts) throws -> (reason: String, better: String) {
            var results = TestResults()
            results.network = networkResult(worst: 120)
            var answers = PersonAnswers(wants: [.ps5], ownsPS5: true)
            answers.chosenWays = ["ps5": "ps5-vision-captain"]
            let facts = SetupFacts(mac: mac, headset: headset, answers: answers, testResults: results)
            let findings = makeFindings(facts: facts, testedOn: nil, catalogue: below)
            let focus = try naming(platformFocus(for: .ps5, facts: facts, findings: findings, headsetApp: .connected, catalogue: below))
            let better = try #require(focus.verdict.reason)
            let told = focus.sayingWhatTheBetterWayNeeds(facts: facts, findings: findings, headsetApp: .connected, catalogue: below, testedOn: nil)
            return (try #require(told.verdict.reason), better)
        }
        var headset = sampleHeadset()
        headset.networkInterfaceTypes = ["wired", "wifi"]
        let stopped = try said(headset: headset, mac: sampleMac(virtualDisplay: true, controllers: []))
        #expect(stopped.reason.hasPrefix(stopped.better))
        #expect(stopped.reason.count > stopped.better.count + 10)
        // With the controller on the Mac too, the better way works and nothing is added.
        let ready = try said(headset: headset, mac: sampleMac(virtualDisplay: true))
        #expect(ready.reason == ready.better)
    }

    @Test func thePictureNamesTheChosenApp() throws {
        let facts = SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: PersonAnswers(wants: [.ps5], ownsPS5: true))
        func app(_ id: String, in catalogue: Catalogue) throws -> String? {
            let rung = try #require(catalogue.ladder.first { $0.id == "remote-play-headset" })
            let route = try #require(catalogue.route(id))
            let picture = try #require(makeWayDiagram(route, on: rung, facts: facts, findings: TestFindings(), catalogue: catalogue))
            return picture.nodes.first { $0.kind == .headset }?.app
        }
        func tierApp(in catalogue: Catalogue) throws -> String? {
            let rung = try #require(catalogue.ladder.first { $0.id == "remote-play-headset" })
            return makeTierDiagram(rung, facts: facts, findings: TestFindings(), catalogue: catalogue)?.nodes.first { $0.kind == .headset }?.app
        }
        // The tier's one app is named on the way and on the tier.
        #expect(try app("ps5-vision-captain", in: catalogue) == "Vision Captain")
        #expect(try tierApp(in: catalogue) == "Vision Captain")
        // A tier with two apps names both, by their ways' titles, and each way only its own.
        let two = try CatalogueFile.withTwoWaysOnThePS5sFirstRung()
        #expect(try app("ps5-vision-captain", in: two) == "Remote Play in Vision Captain")
        #expect(try app(CatalogueFile.otherWayID, in: two) == "Other app")
        #expect(try tierApp(in: two) == "Remote Play in Vision Captain or Other app")
    }

    // MARK: Vision Captain's own Remote Play (25 Nov 2026)

    @Test func thePS5sRemotePlayWayIsVisionCaptainsOwnAndNeedsNoMac() throws {
        let route = try #require(catalogue.route("ps5-vision-captain"))
        #expect(route.play?.remotePlay == true)
        #expect(route.play?.viewer == false)
        #expect(route.play?.startsOn == .headset)
        #expect(!route.usesMac)
        #expect(Set(route.needs) == [.headset, .ps5])
        #expect(route.controller == ControllerLink(to: .headset, by: "Bluetooth"))
        #expect(route.evidence == .tested)
        // It's a way to choose, listed best first, so after the capture cards' (decided 26 Nov 2026).
        #expect(wayRoutes(for: .ps5, catalogue: catalogue).last?.id == "ps5-vision-captain")
        // The apps it replaced are gone, from the routes and from every tier.
        for gone in ["ps5-portal", "ps5-asobi"] {
            #expect(catalogue.route(gone) == nil)
            #expect(!catalogue.routes.contains { $0.id == gone })
            #expect(!catalogue.ladder.contains { $0.routes.contains(gone) })
        }
        #expect(catalogue.ladder.first { $0.id == "remote-play-headset" }?.routes == ["ps5-vision-captain"])
        // Xbox's ways are as they were.
        #expect(wayRoutes(for: .xbox, catalogue: catalogue).contains { $0.id == "xbox-portal" })
    }

    /// The Vision Pro alone: no Mac, so no network test has run or can.
    private func remotePlayAlone(controllers: [ControllerFact]? = [sampleController], network: Double? = nil) -> PlatformFocus {
        var answers = PersonAnswers(wants: [.ps5], ownsPS5: true)
        answers.chosenWays = ["ps5": "ps5-vision-captain"]
        var results = TestResults()
        if let network { results.network = networkResult(worst: network) }
        let facts = SetupFacts(mac: nil, headset: sampleHeadset(controllers: controllers), answers: answers, testResults: results)
        let findings = makeFindings(facts: facts, testedOn: nil, macIsLive: false, catalogue: catalogue)
        return platformFocus(for: .ps5, facts: facts, findings: findings, headsetApp: .notSeen, catalogue: catalogue)
    }

    @Test func remotePlayWithNoNetworkTestStillOffersLetsPlay() throws {
        let focus = remotePlayAlone()
        #expect(focus.routeID == "ps5-vision-captain")
        #expect(focus.play?.remotePlay == true)
        // Not grey, which would hide Let's play, and not red.
        #expect(focus.verdict.grade != .unknown, "\(focus.verdict.reason ?? "")")
        #expect(focus.verdict.grade != .holdingBack, "\(focus.verdict.reason ?? "")")
        #expect(!focus.waitsForMac)
        let rows = focus.parts.flatMap(\.rows)
        #expect(!rows.contains { $0.id == macAwayRowID })
        // The Wi-Fi row says it isn't tested, as an "i", with what Remote Play needs.
        let wifi = try #require(rows.first { $0.id == "headset.connection" })
        #expect(wifi.grade == .info)
        #expect(wifi.value == catalogue.text(.compWifiUntested))
        #expect(wifi.detail == catalogue.text(.remotePlayUntested))
        #expect(catalogue.text(.remotePlayUntested) == "Not tested. Remote Play needs about 15 Mbps.")
        // The game's sound comes with the stream: no sound part, and nothing of the Mac's.
        #expect(!focus.parts.contains { $0.key == .sound })
        #expect(!rows.contains { $0.id == "sound.way" })
        #expect(focus.ways.first { $0.routeID == "ps5-vision-captain" }?.grade != .unknown)
    }

    @Test func remotePlayStillNeedsItsController() {
        let without = remotePlayAlone(controllers: [])
        #expect(without.verdict.grade == .holdingBack)
    }

    @Test func remotePlayWithANetworkResultIsJudgedByIt() throws {
        // Fast Wi-Fi is yellow, since a cable is steadier; short of what the tier needs can't play. Both as before.
        let fast = try #require(remotePlayAlone(network: 120).parts.flatMap(\.rows).first { $0.id == "headset.connection" })
        #expect(fast.grade == .couldBeBetter)
        #expect(fast.detail != catalogue.text(.remotePlayUntested))
        #expect(fast.value == catalogue.text(.compWifiSlowest, value: "120"))
        let slow = try #require(remotePlayAlone(network: 5).parts.flatMap(\.rows).first { $0.id == "headset.connection" })
        #expect(slow.grade == .holdingBack)
    }

    @Test func anotherWayWithNoNetworkTestIsStillGrey() throws {
        // Only Vision Captain's own Remote Play is spared: a way without the flag waits for the test.
        let two = try CatalogueFile.withTwoWaysOnThePS5sFirstRung()
        var answers = PersonAnswers(wants: [.ps5], ownsPS5: true)
        answers.chosenWays = ["ps5": CatalogueFile.otherWayID]
        let facts = SetupFacts(mac: nil, headset: sampleHeadset(), answers: answers)
        let findings = makeFindings(facts: facts, testedOn: nil, macIsLive: false, catalogue: two)
        let focus = platformFocus(for: .ps5, facts: facts, findings: findings, headsetApp: .notSeen, catalogue: two)
        #expect(focus.routeID == CatalogueFile.otherWayID)
        #expect(focus.verdict.grade == .unknown)
        #expect(focus.parts.flatMap(\.rows).first { $0.id == "headset.connection" }?.grade == .unknown)
    }

    @Test func goFurtherNeverNamesTheWayBeingShown() throws {
        // On the first tier, the next one is named.
        let usual = ps5()
        let further = try #require(usual.goFurther)
        // Choosing the next tier's own way shows it, so further is the tier above that.
        let tiers = tierPositions(for: .ps5, facts: SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: PersonAnswers(wants: [.ps5], ownsPS5: true)), findings: TestFindings(), catalogue: catalogue)
        let next = try #require(tiers.first { $0.status == .next })
        #expect(further.id.hasSuffix(next.rung.id))
        let nextWay = try #require(next.rung.routes.first { id in usual.ways.contains { $0.routeID == id } })
        let shown = ps5(way: nextWay)
        #expect(shown.routeID == nextWay)
        let above = try #require(shown.goFurther)
        #expect(above.id != further.id)
        #expect(above.tierName != further.tierName)
        // So it's never "as good as it gets" with a tier still above.
        #expect(shown.verdict.headline != catalogue.text(.verdictBest))
    }

    @Test func geforceNowBelowItsFirstTierStillNamesIt() throws {
        var results = TestResults()
        results.headsetInternet = InternetTestResult(downloadMbps: 10, uploadMbps: 5, idleDelayMs: 12, busyDelayMs: 30, headsetConnection: "wifi")
        let slow = focus(.geforceNow, network: nil, results: results)
        #expect(slow.goFurther != nil)
    }

    @Test func onEthernetASlowLinkIsntFixedBySpeedingUpTheWiFi() throws {
        var headset = sampleHeadset()
        headset.networkInterfaceTypes = ["wired", "wifi"]
        var answers = PersonAnswers(wants: [.ps5], ownsPS5: true)
        answers.strap = .gen2
        var results = TestResults()
        results.network = networkResult(worst: 10)
        let facts = SetupFacts(mac: sampleMac(), headset: headset, answers: answers, testResults: results)
        let focus = platformFocus(for: .ps5, facts: facts, findings: makeFindings(facts: facts, testedOn: nil, catalogue: catalogue), headsetApp: .connected, catalogue: catalogue)
        let fixes = (focus.parts.flatMap(\.improvements) + focus.otherImprovements).map(\.title)
        #expect(fixes.contains(catalogue.text(.fixHeadsetEthernet)))
        #expect(!fixes.contains(catalogue.text(.fixHeadsetWifi)))
    }

    @Test func aCardInTheOtherDeviceIsntPluggedInForThisWay() throws {
        let card = CaptureDeviceFact(name: "Elgato 4K X", modelID: "UVC Camera VendorID_4057 ProductID_156")
        var headset = sampleHeadset()
        headset.captureDevices = [card]
        // The card is on the strap. The way through the Mac has no card.
        let throughMac = ps5(way: "capture-mac-display", headset: headset, ownsCard: true)
        #expect(throughMac.routeID == "capture-mac-display")
        let row = try #require(throughMac.parts.flatMap(\.rows).first { $0.id == "card.card" })
        #expect(row.grade != .good)
        #expect(row.value == catalogue.text(.compNotPlugged))
        // Straight into the Vision Pro, it's the card.
        let direct = ps5(way: "capture-direct", headset: headset, ownsCard: true)
        #expect(direct.parts.flatMap(\.rows).first { $0.id == "card.card" }?.value == card.name)
    }

    // MARK: What the other device sends

    @Test func anInternetResultThatCantBeRealIsLeftOut() throws {
        func results(download: String, measuredOn: Date = Date()) throws -> TestResults {
            let when = measuredOn.timeIntervalSinceReferenceDate
            let json = #"{"internet": {"downloadMbps": \#(download), "uploadMbps": 20, "idleDelayMs": 12, "busyDelayMs": 30, "measuredOn": \#(when)}}"#
            return try JSONDecoder().decode(TestResults.self, from: Data(json.utf8))
        }
        #expect(try results(download: "300").internet?.downloadMbps == 300)
        // Too large to show as a whole number: it would stop the app.
        #expect(try results(download: "1e300").internet == nil)
        #expect(try results(download: "-5").internet == nil)
        // Dated next month, it would beat every real result after it.
        #expect(try results(download: "300", measuredOn: Date().addingTimeInterval(30 * 24 * 3600)).internet == nil)
    }

    @Test func whatTheOtherDeviceCanAddToIsLimited() throws {
        let said = Dictionary(uniqueKeysWithValues: (0..<500).map { ("key\($0)", "yes") })
        var answers = PersonAnswers()
        answers.saidSo = said
        let read = try JSONDecoder().decode(PersonAnswers.self, from: JSONEncoder().encode(answers))
        #expect(read.saidSo.count == 64)
        var results = TestResults()
        results.networkByConnection = Dictionary(uniqueKeysWithValues: (0..<200).map { ("wifi-\($0)", networkResult(worst: Double($0))) })
        let kept = try JSONDecoder().decode(TestResults.self, from: JSONEncoder().encode(results))
        #expect(kept.networkByConnection?.count == 32)
        #expect(results.merging(results).networkByConnection?.count == 32)
    }

    // MARK: An older app on the other device

    @Test func answersFromAnOlderAppKeepWhatItDoesntKnow() {
        var ours = PersonAnswers(wants: [.ps5], changedOn: Date(timeIntervalSince1970: 100))
        ours.soundWay = .tv
        ours.saidSo = [SaidSo.hdmi: "ready"]
        ours.chosenWays = ["ps5": "ps5-vision-captain"]
        // The older app read ours, dropped those three, and then the person
        // switched Multiplayer on there.
        let theirs = PersonAnswers(wants: [.ps5], playsMultiplayer: true, changedOn: Date(timeIntervalSince1970: 200))
        let kept = ours.newest(theirs, fromOlderApp: true)
        #expect(kept.playsMultiplayer)
        #expect(kept.changedOn == theirs.changedOn)
        #expect(kept.soundWay == .tv)
        #expect(kept.saidSo == ours.saidSo)
        #expect(kept.chosenWays == ours.chosenWays)
        // From an app that knows them, its answers are taken whole.
        #expect(ours.newest(theirs).chosenWays.isEmpty)
        // Older answers never win.
        #expect(theirs.newest(ours, fromOlderApp: true) == theirs)
    }

    @Test func screenStateFromAnOlderAppKeepsWhatItDoesntKnow() {
        var ours = ScreenState(platform: .ps5, openParts: ["ps5": [.sound], "macGames": [.controller]], changedOn: Date(timeIntervalSince1970: 100))
        ours.simplePicture = true
        // The older app lost every open part to the one it didn't know, then
        // the person opened a part of Mac games there.
        let theirs = ScreenState(platform: .macGames, openParts: ["macGames": [.virtualDisplay]], changedOn: Date(timeIntervalSince1970: 200))
        let kept = ours.newest(theirs, fromOlderApp: true)
        #expect(kept.platform == .macGames)
        #expect(kept.openParts == ["ps5": [.sound], "macGames": [.virtualDisplay]])
        #expect(kept.simplePicture == true)
        #expect(ours.newest(theirs) == theirs)
    }

    @Test func aPartThisBuildDoesntKnowCostsOnlyItself() throws {
        let state = ScreenState(openParts: ["ps5": [.controller], "macGames": [.virtualDisplay]])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        var parts = try #require(json["openParts"] as? [String: [Any]])
        parts["ps5"]?.append(["partFromALaterBuild": [:]])
        json["openParts"] = parts
        let read = try JSONDecoder().decode(ScreenState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(read.openParts == state.openParts)
    }

    @Test func aMacAppTooOldToSendSoundSaysToUpdateIt() throws {
        var results = TestResults()
        results.network = networkResult(worst: 120)
        var answers = PersonAnswers(wants: [.ps5])
        answers.soundWay = .fromMac
        answers.chosenWays = ["ps5": "capture-direct"]
        var mac = sampleMac()
        func soundDetail() -> String? {
            let facts = SetupFacts(mac: mac, headset: sampleHeadset(), answers: answers, testResults: results)
            let focus = platformFocus(for: .ps5, facts: facts, findings: makeFindings(facts: facts, testedOn: nil, catalogue: catalogue), headsetApp: .connected, catalogue: catalogue)
            return focus.parts.first { $0.key == .sound }?.rows.first?.detail
        }
        // 1.1 (4) and earlier sent sound only after a yes on the Mac, and didn't
        // say whether it had any: this Vision Pro won't ask such a Mac.
        mac.appVersion = "1.1"
        #expect(soundDetail() == catalogue.text(.soundFromMacUpdate))
        mac.captureSound = false
        #expect(soundDetail() == catalogue.text(.soundFromMacWaiting))
    }

    /// Found in play, 22 Nov 2026: a Mac on a cable with its Wi-Fi also on breaks up the sound.
    @Test func macOnACableWithWifiOnTurnsTheMacsSoundYellow() throws {
        var answers = PersonAnswers(wants: [.ps5])
        answers.soundWay = .fromMac
        answers.chosenWays = ["ps5": "capture-direct"]
        var mac = sampleMac()
        mac.captureSound = true
        func soundRow(_ mac: MacFacts) -> ComponentRow? {
            let facts = SetupFacts(mac: mac, headset: sampleHeadset(), answers: answers)
            let focus = platformFocus(for: .ps5, facts: facts, findings: makeFindings(facts: facts, testedOn: nil, catalogue: catalogue), headsetApp: .connected, catalogue: catalogue)
            return focus.parts.first { $0.key == .sound }?.rows.first
        }
        mac.ethernet = [EthernetFact(name: "en9", linkSpeedMbps: 1000)]
        mac.wifi = WiFiFact(band: .ghz5, rateMbps: 866)
        #expect(soundRow(mac)?.id == "sound.macWifi")
        #expect(soundRow(mac)?.grade == .couldBeBetter)
        #expect(soundRow(mac)?.detail == catalogue.text(.soundFromMacWifiOn))
        // Wi-Fi off: nothing to say.
        mac.wifi = nil
        #expect(soundRow(mac)?.grade == .good)
        // On Wi-Fi alone there is nothing to switch off: it says a cable
        // would steady the sound (26 Nov 2026).
        mac.ethernet = []
        mac.wifi = WiFiFact(band: .ghz5, rateMbps: 866)
        #expect(soundRow(mac)?.id == "sound.macOnWifi")
        #expect(soundRow(mac)?.grade == .couldBeBetter)
        #expect(soundRow(mac)?.detail == catalogue.text(.soundFromMacOnWifi))
    }

    /// Measured 20 Nov 2026: Mac Virtual Display open put the sound about 70 ms behind.
    @Test func macVirtualDisplayOpenTurnsTheMacsSoundYellow() throws {
        var answers = PersonAnswers(wants: [.ps5])
        answers.soundWay = .fromMac
        answers.chosenWays = ["ps5": "capture-direct"]
        var mac = sampleMac(wifi: nil, ethernet: [EthernetFact(name: "en9", linkSpeedMbps: 1000)])
        mac.captureSound = true
        func soundRow(_ mac: MacFacts) -> ComponentRow? {
            let facts = SetupFacts(mac: mac, headset: sampleHeadset(), answers: answers)
            let focus = platformFocus(for: .ps5, facts: facts, findings: makeFindings(facts: facts, testedOn: nil, catalogue: catalogue), headsetApp: .connected, catalogue: catalogue)
            return focus.parts.first { $0.key == .sound }?.rows.first
        }
        mac.visionVirtualDisplayActive = true
        #expect(soundRow(mac)?.grade == .couldBeBetter)
        #expect(soundRow(mac)?.detail == catalogue.text(.soundFromMacDesktopOpen))
        #expect(soundRow(mac)?.id == "sound.desktop")
        mac.visionVirtualDisplayActive = false
        #expect(soundRow(mac)?.detail == catalogue.text(.soundFromMacReady))
        // No stick: the desktop isn't what's in the way.
        mac.visionVirtualDisplayActive = true
        mac.captureSound = false
        #expect(soundRow(mac)?.detail == catalogue.text(.soundFromMacWaiting))
    }

    /// Found in play, 21 Nov 2026: the Mac's app had quit, there was no sound, and the picture showed nothing wrong.
    @Test func theMacsAppNotOpenTurnsTheMacsSoundRed() throws {
        var answers = PersonAnswers(wants: [.ps5])
        answers.soundWay = .fromMac
        answers.chosenWays = ["ps5": "capture-direct"]
        var mac = sampleMac(wifi: nil, ethernet: [EthernetFact(name: "en9", linkSpeedMbps: 1000)])
        mac.captureSound = true
        func soundRow(macIsLive: Bool) -> ComponentRow? {
            let facts = SetupFacts(mac: mac, headset: sampleHeadset(), answers: answers)
            let focus = platformFocus(for: .ps5, facts: facts, findings: makeFindings(facts: facts, testedOn: nil, macIsLive: macIsLive, catalogue: catalogue), headsetApp: .connected, catalogue: catalogue)
            return focus.parts.first { $0.key == .sound }?.rows.first
        }
        #expect(soundRow(macIsLive: false)?.grade == .holdingBack)
        #expect(soundRow(macIsLive: false)?.detail == catalogue.text(.soundFromMacAway))
        #expect(soundRow(macIsLive: true)?.grade == .good)
    }

    /// Decided 21 Nov 2026: the capture card part says which cards have worked, so others know.
    @Test func theCapturePartListsTheCardsKnownToWork() throws {
        var answers = PersonAnswers(wants: [.ps5])
        answers.chosenWays = ["ps5": "capture-direct"]
        let facts = SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: answers)
        let focus = platformFocus(for: .ps5, facts: facts, findings: makeFindings(facts: facts, testedOn: nil, catalogue: catalogue), headsetApp: .connected, catalogue: catalogue)
        let part = try #require(focus.parts.first { $0.rows.contains { $0.id == "card.card" } })
        let card = try #require(part.rows.first { $0.id == "card.known.elgato-4k-x" })
        #expect(card.value == "Elgato 4K X")
        #expect(card.grade == .info)
        #expect(card.detail?.hasPrefix(catalogue.text(.cardTestedBy, value: "Chendoom")) == true)
        let stick = try #require(part.rows.first { $0.id == "card.sound.ugreen-25854" })
        #expect(stick.title == catalogue.text(.cardKnownSound))
        // They say what's known, and never change the part's light.
        #expect(part.grade == worstGrade([part.rows[0].grade]))
    }

    @Test func aCardThatWorkedAndIsntListedOffersAnEmailToSend() throws {
        let unlisted = CaptureDeviceFact(name: "Brand New Card", modelID: "UVC Camera VendorID_1 ProductID_2")
        let link = try #require(cardTellLink(unlisted, catalogue))
        #expect(link.title == catalogue.text(.cardTellButton))
        #expect(link.url.scheme == "mailto")
        #expect(link.url.absoluteString.contains("Brand%20New%20Card"))
        #expect(link.url.absoluteString.contains(catalogue.text(.cardTellAddress)))
        // One already tested needs no telling.
        #expect(cardTellLink(CaptureDeviceFact(name: "Elgato 4K X", modelID: ""), catalogue) == nil)
    }

    /// Found in play, 20 Nov 2026: with the stick in and the viewer closed, it said to plug a stick in.
    @Test func aStickThatIsInButNotPlayingIsReadyNotWaiting() throws {
        var answers = PersonAnswers(wants: [.ps5])
        answers.soundWay = .fromMac
        answers.chosenWays = ["ps5": "capture-direct"]
        func soundRow(_ mac: MacFacts, headset: HeadsetFacts) -> ComponentRow? {
            let facts = SetupFacts(mac: mac, headset: headset, answers: answers)
            let focus = platformFocus(for: .ps5, facts: facts, findings: makeFindings(facts: facts, testedOn: nil, catalogue: catalogue), headsetApp: .connected, catalogue: catalogue)
            return focus.parts.first { $0.key == .sound }?.rows.first
        }
        // On the Mac: its own inputs show the stick's sound.
        var onMac = sampleMac(wifi: nil, ethernet: [EthernetFact(name: "en9", linkSpeedMbps: 1000)], captureDevices: [CaptureDeviceFact(name: "UGREEN 25854", modelID: "UVC Camera VendorID_11145 ProductID_22612")])
        onMac.audioInputs = ["MacBook Pro Microphone", "UGREEN 25854"]
        #expect(soundRow(onMac, headset: sampleHeadset())?.detail == catalogue.text(.soundFromMacReady))
        #expect(soundRow(onMac, headset: sampleHeadset())?.grade == .good)
        // On the Vision Pro: the Mac said it has it.
        var told = sampleMac(wifi: nil, ethernet: [EthernetFact(name: "en9", linkSpeedMbps: 1000)])
        told.captureSound = true
        #expect(soundRow(told, headset: sampleHeadset())?.detail == catalogue.text(.soundFromMacReady))
        // No stick: still waiting for one.
        told.captureSound = false
        #expect(soundRow(told, headset: sampleHeadset())?.detail == catalogue.text(.soundFromMacWaiting))
        // Playing: the way's own words.
        var playing = sampleHeadset()
        playing.soundFromMac = true
        #expect(soundRow(told, headset: playing)?.detail == catalogue.text(.soundFromMacDetail))
    }

    @Test func theVisionProHearsWhetherTheMacHasCaptureSoundButNotItsNames() {
        let stick = CaptureDeviceFact(name: "UGREEN 25854", modelID: "UVC Camera VendorID_11145 ProductID_22612")
        var mac = sampleMac(captureDevices: [stick])
        mac.audioInputs = ["MacBook Pro Microphone", "UGREEN 25854"]
        #expect(mac.captureSoundInput(catalogue: catalogue) == "UGREEN 25854")
        let shared = mac.sharedWithHeadset(catalogue: catalogue)
        #expect(shared.captureSound == true)
        #expect(shared.audioInputs.isEmpty)
        // With the stick unplugged, only the Mac's own microphone is left.
        mac.captureDevices = []
        mac.audioInputs = ["MacBook Pro Microphone"]
        #expect(mac.captureSoundInput(catalogue: catalogue) == nil)
        #expect(mac.sharedWithHeadset(catalogue: catalogue).captureSound == false)
    }

    @Test func captureSoundComesOnlyFromACaptureDevicesOwnInput() {
        let inputs = ["MacBook Pro Microphone", "Elgato 4K X", "UGREEN 25854", ""]
        // The first card's own input wins.
        #expect(MacFacts.soundInput(among: inputs, cards: ["UGREEN 25854", "Elgato 4K X"]) == "UGREEN 25854")
        // A card's longer name still finds its input, and the other way round.
        #expect(MacFacts.soundInput(among: inputs, cards: ["Game Capture Elgato 4K X"]) == "Elgato 4K X")
        // No card, or a card with no name: never the Mac's microphone, nor an unnamed input.
        #expect(MacFacts.soundInput(among: inputs, cards: []) == nil)
        #expect(MacFacts.soundInput(among: inputs, cards: [""]) == nil)
        #expect(MacFacts.soundInput(among: ["MacBook Pro Microphone"], cards: ["USB Video"]) == nil)
    }

    @Test func aWebcamsMicrophoneIsNeverCaptureSound() {
        let webcam = CaptureDeviceFact(name: "Logitech BRIO", modelID: "UVC Camera VendorID_1133 ProductID_2142")
        var mac = sampleMac(captureDevices: [webcam])
        mac.audioInputs = ["Logitech BRIO"]
        #expect(mac.captureSoundInput(catalogue: catalogue) == nil)
    }

    @Test func theSameChangeSavedByAnOlderAppIsFilledInFromTheOther() {
        // The older app took our change, saved it without what it didn't know,
        // and was then updated: same date, less in it.
        let date = Date(timeIntervalSince1970: 100)
        var ours = PersonAnswers(wants: [.ps5], changedOn: date)
        ours.soundWay = .tv
        ours.saidSo = [SaidSo.hdmi: "ready"]
        ours.chosenWays = ["ps5": "ps5-vision-captain"]
        let theirs = PersonAnswers(wants: [.ps5], changedOn: date)
        // Both sides end with the same answers, whichever asks.
        #expect(theirs.newest(ours) == ours)
        #expect(ours.newest(theirs) == ours)

        var screen = ScreenState(platform: .ps5, openParts: ["ps5": [.sound]], changedOn: date)
        screen.simplePicture = true
        let stripped = ScreenState(platform: .ps5, openParts: [:], changedOn: date)
        #expect(stripped.newest(screen) == screen)
        #expect(screen.newest(stripped) == screen)
    }

    @Test func multiplayerStartsOffAndIsKept() throws {
        // Answers saved before this existed start as single player.
        let old = try JSONDecoder().decode(PersonAnswers.self, from: Data(#"{"strap": "gen2"}"#.utf8))
        #expect(!old.playsMultiplayer)
        var answers = PersonAnswers()
        answers.playsMultiplayer = true
        let back = try JSONDecoder().decode(PersonAnswers.self, from: JSONEncoder().encode(answers))
        #expect(back.playsMultiplayer)
    }

    @Test func multiplayerNeverDecidesTheVerdict() {
        var mac = strapped(20_000)
        mac.virtualDisplaySize = DisplaySizeFact(width: 3840, height: 2160)
        #expect(focus(mac: mac).verdict.grade == .good)
    }

    @Test func wiFiShortOfWhatItNeedsHoldsThePlatformBack() throws {
        let wifi = try #require(part(focus(.geforceNow, network: 1), .between(.router, .headset)))
        #expect(wifi.grade == .holdingBack)
        #expect(wifi.rows.first?.test?.test == .network)
        #expect(wifi.rows.first?.test?.hasRun == true)
    }

    @Test func aTestSaysWhatItFindsOutAndHowUntilItsRun() throws {
        let before = try #require(part(focus(mac: strapped(480)), .device(.headset))?.rows.first { $0.id == "headset.sharpness" }?.test)
        #expect(before.question == catalogue.text(.checkSharpnessTitle))
        #expect(before.about.hasPrefix(catalogue.text(.testSharpnessPurpose)))
        #expect(before.about.hasSuffix(catalogue.text(.checkSharpnessText)))
        #expect(!before.hasRun)

        var results = TestResults()
        results.sharpness = SharpnessResult(screenWidthDegrees: 60, lowestSameAs4K: .p1080)
        let row = try #require(part(focus(mac: strapped(480), results: results), .device(.headset))?.rows.first { $0.id == "headset.sharpness" })
        #expect(row.value == catalogue.text(.testSharpNeed1080))
        #expect(row.test?.about == catalogue.text(.testSharpnessPurpose))
        #expect(row.test?.hasRun == true)
    }

    @Test func testsAreOnTheirRowsNotListedAgain() throws {
        let focus = focus(mac: strapped(480))
        let headset = try #require(part(focus, .device(.headset)))
        #expect(headset.rows.contains { $0.test?.test == .sharpness })
        #expect(!focus.parts.flatMap(\.improvements).contains { if case .test = $0.kind { true } else { false } })
    }

    @Test func theWorstPartIsTheOneToOpen() {
        #expect(focus(.geforceNow, network: 1).worstPart?.key == .part(.between(.router, .headset)))
        // The Mac encodes up to 1080p, a compromise until the sharpness test says it's enough;
        // the cable has something to do, so it opens first.
        var both = TestResults()
        both.encode = EncodeTestResult(runs: [
            EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 4.9, p95Ms: 6.8, framesDropped: 0),
            EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 10.4, p95Ms: 20.8, framesDropped: 1),
        ])
        let focus = focus(mac: strapped(480), results: both)
        #expect(part(focus, .device(.mac))?.grade == .couldBeBetter)
        #expect(focus.worstPart?.key == .part(.between(.mac, .headset)))
    }

    @Test func clickingThePictureOpensItsPart() {
        let focus = focus(mac: strapped(480))
        #expect(focus.keys(opening: .device(.headset)) == [.part(.device(.headset))])
        // The router isn't a part: on Mac games it opens multiplayer, the link that reaches it.
        #expect(focus.keys(opening: .device(.router)) == [.part(.between(.mac, .router))])
    }

    @Test func goingFurtherIsLastAndOnlyBelowTheBest() {
        #expect(focus(mac: sampleMac(virtualDisplay: true)).goFurther?.title.hasPrefix("Go further: ") == true)
        #expect(focus(mac: strapped(20_000)).goFurther == nil)
    }

    @Test func aGradeIsItsWorstAndGreyOnlyWhenNothingIsKnown() {
        #expect(worstGrade([.good, .unknown]) == .good)
        #expect(worstGrade([.good, .couldBeBetter, .unknown]) == .couldBeBetter)
        #expect(worstGrade([.couldBeBetter, .holdingBack]) == .holdingBack)
        #expect(worstGrade([.unknown]) == .unknown)
    }
}
