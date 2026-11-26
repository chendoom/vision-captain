// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct GuidanceTests {
    let catalogue = Catalogue.builtIn

    private func guidance(_ facts: SetupFacts) -> Guidance {
        makeGuidance(facts: facts, catalogue: catalogue)
    }

    private func noteIDs(_ facts: SetupFacts) -> Set<String> {
        Set(guidance(facts).notes.map(\.id))
    }

    private func note(_ id: String, _ facts: SetupFacts) -> GuidanceNote? {
        guidance(facts).notes.first { $0.id == id }
    }

    private func allOwned(wants: Set<PlayTarget> = [.ps5, .xbox, .macGames], card: Bool = true, strap: StrapKind = .gen2) -> SetupFacts {
        SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: PersonAnswers(wants: wants, ownsPS5: true, ownsXbox: true, ownsCaptureCard: card, strap: strap))
    }

    // MARK: Defaults

    @Test func newPersonDefaults() {
        let answers = PersonAnswers()
        #expect(answers.wants == [.ps5, .macGames])
        #expect(answers.priority == .picture)
        #expect(!answers.ownsPS5)
        #expect(!answers.ownsXbox)
        #expect(!answers.ownsCaptureCard)
        #expect(answers.strap == .none)
    }

    @Test func savedAnswersSurviveNewFields() throws {
        let old = try JSONDecoder().decode(PersonAnswers.self, from: Data(#"{"ownsPS5":true}"#.utf8))
        #expect(old.ownsPS5)
        #expect(old.wants == [.ps5, .macGames])
    }

    @Test func detectionOverridesTheAnswer() {
        let facts = SetupFacts(mac: sampleMac(captureDevices: [sampleCard]), headset: sampleHeadset())
        #expect(!facts.answers.ownsCaptureCard)
        #expect(facts.ownsCaptureCard(catalogue: catalogue))
    }

    @Test func aPhoneIsNotACaptureCard() {
        let phone = CaptureDeviceFact(name: "An iPhone Camera", modelID: "iPhone15,2", isPersonalDevice: true)
        let facts = SetupFacts(mac: sampleMac(captureDevices: [phone]))
        #expect(!facts.ownsCaptureCard(catalogue: catalogue))
    }

    // MARK: Ready and needs-something

    @Test func readyNeedsEverythingMetAndAWantedSource() {
        let facts = SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: PersonAnswers(wants: [.ps5], ownsPS5: true))
        let result = guidance(facts)
        // Mac Virtual Display is met too, but nobody asked for Mac games.
        #expect(Set(result.readyNow.map(\.route.id)) == ["ps5-vision-captain"])
        #expect(result.readyNow.allSatisfy { $0.missing.isEmpty })
    }

    @Test func routesForThingsNotWantedAreLeftOut() {
        let facts = SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: PersonAnswers(wants: [.macGames]))
        let result = guidance(facts)
        #expect(result.readyNow.map(\.route.id) == ["mac-games-virtual-display"])
        #expect(result.needsSomething.map(\.route.id) == ["virtual-display-cable"])
    }

    @Test func missingThingsAreInPlainWords() throws {
        let facts = SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: PersonAnswers(wants: [.ps5]))
        let result = guidance(facts)
        let ours = try #require(result.needsSomething.first { $0.route.id == "ps5-vision-captain" })
        #expect(ours.missing == ["A PS5"])
        let direct = try #require(result.needsSomething.first { $0.route.id == "capture-direct" })
        #expect(direct.missing == ["A capture card", "A Developer Strap, Gen 2"])
    }

    @Test func headsetAloneStillGivesGuidance() throws {
        let facts = SetupFacts(headset: sampleHeadset(), answers: PersonAnswers(wants: [.ps5, .macGames], ownsPS5: true))
        let result = guidance(facts)
        #expect(Set(result.readyNow.map(\.route.id)) == ["ps5-vision-captain"])
        // No PS5 way needs only a Mac now, so a Mac game's way says what's missing.
        let display = try #require(result.needsSomething.first { $0.route.id == "mac-games-virtual-display" })
        #expect(display.missing == ["A Mac"])
        #expect(display.missingNeeds == [.mac])
    }

    @Test func macAloneAsksForTheHeadset() throws {
        let facts = SetupFacts(mac: sampleMac(), answers: PersonAnswers(wants: [.macGames]))
        let route = try #require(guidance(facts).needsSomething.first { $0.route.id == "mac-games-virtual-display" })
        #expect(route.missing == ["A Vision Pro"])
    }

    @Test func owningADeviceIsEnoughWithNoPairing() {
        // Mac Virtual Display doesn't use this app's pairing at all.
        let onMac = SetupFacts(mac: sampleMac(), answers: PersonAnswers(wants: [.macGames], ownsHeadset: true))
        #expect(guidance(onMac).readyNow.map(\.route.id) == ["mac-games-virtual-display"])
        let onHeadset = SetupFacts(headset: sampleHeadset(), answers: PersonAnswers(wants: [.macGames], ownsMac: true))
        #expect(guidance(onHeadset).readyNow.map(\.route.id) == ["mac-games-virtual-display"])
    }

    @Test func noRouteAsksToPairWithThisApp() {
        let result = guidance(SetupFacts())
        let missing = result.needsSomething.flatMap(\.missing)
        #expect(missing.allSatisfy { !$0.contains("Pair") }, "\(missing)")
    }

    @Test func detectedCardCountsWithoutAnAnswer() {
        let facts = SetupFacts(mac: sampleMac(captureDevices: [sampleCard]), headset: sampleHeadset(), answers: PersonAnswers(wants: [.ps5]))
        #expect(guidance(facts).readyNow.map(\.route.id).contains("capture-mac-display"))
    }

    @Test func gen1StrapDoesNotMeetTheStrapNeed() {
        let facts = allOwned(strap: .gen1)
        #expect(!guidance(facts).readyNow.map(\.route.id).contains("capture-direct"))
    }

    @Test func plannedIsNeverReady() throws {
        let result = guidance(allOwned())
        #expect(!result.readyNow.map(\.route.id).contains("capture-cable-stream"))
        let planned = try #require(result.needsSomething.first { $0.route.id == "capture-cable-stream" })
        #expect(planned.missing == ["This isn't built yet"])
    }

    @Test func builtInKindCanBeReady() throws {
        let data = try CatalogueFile.edited { object in
            var routes = object["routes"] as? [[String: Any]] ?? []
            routes[0]["kind"] = "builtIn"
            object["routes"] = routes
        }
        let edited = try Catalogue.decode(data)
        let facts = SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: PersonAnswers(wants: [.macGames]))
        #expect(makeGuidance(facts: facts, catalogue: edited).readyNow.map(\.route.id) == ["mac-games-virtual-display"])
    }

    @Test func routesComeInLevelOrder() {
        let levels = guidance(allOwned()).readyNow.map(\.route.level)
        #expect(levels == levels.sorted())
    }

    @Test func evidenceIsShownPlainly() throws {
        let result = guidance(allOwned())
        let ours = try #require(result.readyNow.first { $0.route.id == "ps5-vision-captain" })
        #expect(ours.evidenceLabel == "Tested by this project")
        // A way's own note, where it has one, says exactly what was tested.
        let card = try #require(result.readyNow.first { $0.route.id == "capture-mac-display" })
        #expect(card.evidenceLabel == "Tested with a PS5 and an Elgato 4K X, in QuickTime Player on Mac Virtual Display.")
    }

    // MARK: Step ticks

    @Test func stepChecks() throws {
        var facts = allOwned()
        facts.mac = sampleMac(captureDevices: [sampleCard], virtualDisplay: true)
        let route = try #require(guidance(facts).readyNow.first { $0.route.id == "capture-mac-display" })
        #expect(route.steps[0].state == .notYet, "askPerson waits for a tick")
        #expect(route.steps[1].state == .notYet, "the PS5's video settings wait for a tick")
        #expect(route.steps[2].state == .passed, "the card is plugged in")
        #expect(route.steps[4].state == .passed, "the virtual display is on")
        #expect(route.steps[5].state == .noCheck)

        facts.answers.confirmedSteps = [route.steps[0].key]
        let ticked = try #require(guidance(facts).readyNow.first { $0.route.id == "capture-mac-display" })
        #expect(ticked.steps[0].state == .passed)
    }

    @Test func captureCheckWantsARealCardNotJustAnAnswer() throws {
        let route = try #require(guidance(allOwned()).readyNow.first { $0.route.id == "capture-mac-display" })
        #expect(route.steps[1].state == .notYet)
    }

    // MARK: Notes

    @Test func macOn6GHz() throws {
        let found = try #require(note("mac-on-6ghz", SetupFacts(mac: sampleMac(wifi: WiFiFact(band: .ghz6, rateMbps: 1200)))))
        #expect(found.severity == .warning)
        #expect(found.explanation.contains("can't use 6 GHz"))
        #expect(found.explanation.contains("through your router"))
        #expect(found.explanation.contains("Ethernet is better"))
        #expect(found.detail == "Wi-Fi rate: 1200 Mbps")
    }

    @Test func macOn2GHz() throws {
        let found = try #require(note("mac-on-2ghz", SetupFacts(mac: sampleMac(wifi: WiFiFact(band: .ghz2_4)))))
        #expect(found.severity == .warning)
        #expect(found.explanation.contains("too slow"))
    }

    @Test func aMissingNumberLeavesOutItsDetailLine() throws {
        let found = try #require(note("mac-on-2ghz", SetupFacts(mac: sampleMac(wifi: WiFiFact(band: .ghz2_4, rateMbps: nil)))))
        #expect(found.detail == nil)
    }

    @Test func noPlaceholderEverReachesThePerson() {
        var setups: [SetupFacts] = []
        for band in [WiFiBand.ghz2_4, .ghz5, .ghz6, .unknown] {
            setups.append(SetupFacts(mac: sampleMac(wifi: WiFiFact(band: band, rateMbps: nil))))
        }
        for model in [HeadsetModel.m2, .m5, .simulator, .unknown] {
            let smoothness = SmoothnessResult(measuredRateBeforeHz: nil, measuredRateAfterHz: nil, reached120Hz: model == .m5, personRating: nil)
            setups.append(SetupFacts(headset: sampleHeadset(model: model, thermal: .critical, displayRate: 100), testResults: TestResults(smoothness: smoothness)))
        }
        var slowCard = sampleCard
        slowCard.usbSpeedMbps = 480
        setups.append(SetupFacts(mac: sampleMac(captureDevices: [slowCard])))
        for worst in [10.0, 40, 100] {
            setups.append(SetupFacts(testResults: TestResults(network: networkResult(worst: worst))))
        }
        for resolution in SharpnessResolution.allCases {
            setups.append(SetupFacts(testResults: TestResults(sharpness: SharpnessResult(screenWidthDegrees: 60, lowestSameAs4K: resolution))))
        }
        setups.append(allOwned())

        for facts in setups {
            let result = guidance(facts)
            let text = result.notes.flatMap { [$0.title, $0.explanation, $0.detail ?? ""] } + [result.nextStep.title, result.nextStep.explanation]
            #expect(text.allSatisfy { !$0.contains("{") }, "\(text)")
        }
    }

    @Test func macOn5GHzWithoutEthernet() throws {
        let found = try #require(note("mac-on-5ghz", SetupFacts(mac: sampleMac())))
        #expect(found.severity == .info)
        #expect(found.explanation.contains("Ethernet is better"))
        #expect(found.explanation.contains("should work"))
    }

    @Test func macOnEthernetBeatsAnyWiFiBand() throws {
        let wired = [EthernetFact(name: "en5", linkSpeedMbps: 1000)]
        let facts = SetupFacts(mac: sampleMac(wifi: WiFiFact(band: .ghz6), ethernet: wired))
        #expect(try #require(note("mac-on-ethernet", facts)).severity == .good)
        #expect(!noteIDs(facts).contains("mac-on-6ghz"))
    }

    @Test func anUnpluggedEthernetPortIsNotEthernet() {
        let facts = SetupFacts(mac: sampleMac(ethernet: [EthernetFact(name: "en5", linkSpeedMbps: nil)]))
        #expect(noteIDs(facts).contains("mac-on-5ghz"))
    }

    @Test func m2HasNo120Hz() throws {
        let found = try #require(note("headset-m2", SetupFacts(headset: sampleHeadset(model: .m2, identifier: "RealityDevice14,1"))))
        #expect(found.title.contains("no 120 Hz"))
        #expect(found.explanation.contains("can't be perfectly even"))
    }

    @Test func m5CanTry120Hz() throws {
        let found = try #require(note("headset-m5", SetupFacts(headset: sampleHeadset())))
        #expect(found.explanation.contains("smoothness test"))
    }

    @Test func unknownHeadsetDoesNotCrash() throws {
        let facts = SetupFacts(headset: sampleHeadset(model: .unknown, identifier: "RealityDevice99,9"))
        let found = try #require(note("headset-unknown", facts))
        #expect(found.title.contains("a Vision Pro this app doesn't know yet"))
    }

    @Test func simulatorIsSaidPlainly() {
        #expect(noteIDs(SetupFacts(headset: sampleHeadset(model: .simulator, identifier: "arm64"))).contains("headset-simulator"))
    }

    private func encodeFacts(height: Int, p95: Double, dropped: Int = 0) -> SetupFacts {
        let run = EncodeRun(width: height * 16 / 9, height: height, fps: 60, medianMs: p95 - 1, p95Ms: p95, framesDropped: dropped)
        return SetupFacts(mac: sampleMac(), testResults: TestResults(encode: EncodeTestResult(runs: [run])))
    }

    @Test func encodeGood() throws {
        let found = try #require(note("encode-good", encodeFacts(height: 2160, p95: 10.5)))
        #expect(found.severity == .good)
        #expect(found.title == "This Mac is fast enough to send 4K60")
        #expect(found.explanation == "You don't need a new Mac for this.")
        #expect(found.detail == "Slowest frames took 10.5 ms")
    }

    @Test func encodeExactlyOnTheFrameTimePasses() {
        #expect(noteIDs(encodeFacts(height: 2160, p95: 16.7)).contains("encode-good"))
    }

    @Test func encodeTooSlowSuggests1440p() throws {
        let found = try #require(note("encode-failing", encodeFacts(height: 2160, p95: 20)))
        #expect(found.severity == .warning)
        #expect(found.explanation.contains("1440p"))
    }

    @Test func droppedFramesFailTheEncodeTest() {
        #expect(noteIDs(encodeFacts(height: 2160, p95: 10, dropped: 3)).contains("encode-failing"))
    }

    @Test func aMacThatFails1080pIsNotToldToTry1440p() throws {
        let runs = [
            EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 18, p95Ms: 20, framesDropped: 0),
            EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 30, p95Ms: 40, framesDropped: 9),
        ]
        let facts = SetupFacts(testResults: TestResults(encode: EncodeTestResult(runs: runs)))
        #expect(noteIDs(facts).contains("encode-failing-1080"))
        #expect(!noteIDs(facts).contains("encode-failing"))
    }

    @Test func networkEnoughFor4K() throws {
        let facts = SetupFacts(testResults: TestResults(network: networkResult(worst: 80)))
        let found = try #require(note("network-4k", facts))
        #expect(found.severity == .good)
        #expect(found.title == "Your Wi-Fi can carry a 4K stream")
        #expect(found.detail == "Slowest second: 80 Mbps")
    }

    @Test func networkEnoughFor1080pOnly() {
        #expect(noteIDs(SetupFacts(testResults: TestResults(network: networkResult(worst: 30)))).contains("network-1080p"))
        #expect(noteIDs(SetupFacts(testResults: TestResults(network: networkResult(worst: 79.9)))).contains("network-1080p"))
    }

    @Test func networkTooSlow() {
        #expect(noteIDs(SetupFacts(testResults: TestResults(network: networkResult(worst: 29.9)))).contains("network-too-slow"))
    }

    @Test func networkVerdictUsesTheWorstSecondNotTheAverage() {
        let facts = SetupFacts(testResults: TestResults(network: networkResult(worst: 25, average: 400)))
        #expect(noteIDs(facts).contains("network-too-slow"))
    }

    @Test func slowCaptureConnection() throws {
        var card = sampleCard
        card.usbSpeedMbps = 480
        let found = try #require(note("capture-slow-usb", SetupFacts(mac: sampleMac(captureDevices: [card]))))
        #expect(found.title == "Your capture card is on a slower connection")
        #expect(found.explanation.contains("Uncompressed 4K60 needs 10 Gbps"))
        #expect(found.explanation.contains("Another port or the card's own cable may help"))
        #expect(found.detail == "Connected at 480 Mbps")
    }

    @Test func tenGigabitCaptureConnectionIsFine() {
        #expect(!noteIDs(SetupFacts(mac: sampleMac(captureDevices: [sampleCard]))).contains("capture-slow-usb"))
    }

    @Test func unknownCaptureSpeedSaysNothing() {
        var card = sampleCard
        card.usbSpeedMbps = nil
        #expect(!noteIDs(SetupFacts(mac: sampleMac(captureDevices: [card]))).contains("capture-slow-usb"))
    }

    @Test func aSlowPhoneIsNotReported() {
        let phone = CaptureDeviceFact(name: "An iPhone", modelID: "iPhone15,2", usbSpeedMbps: 480, isPersonalDevice: true)
        #expect(!noteIDs(SetupFacts(mac: sampleMac(captureDevices: [phone]))).contains("capture-slow-usb"))
    }

    @Test func knownCardQuirksAreShownWithTheirEvidence() throws {
        let facts = SetupFacts(mac: sampleMac(captureDevices: [sampleCard]))
        let quirks = guidance(facts).notes.filter { $0.id.hasPrefix("capture-card-elgato") }
        #expect(quirks.count == 3)
        #expect(quirks.allSatisfy { $0.evidenceLabel == "Apple or the maker documents this" })
    }

    @Test func aRouteCanSayMoreExactlyThanTheGeneralLabel() throws {
        let result = guidance(allOwned())
        let xbox = try #require(result.readyNow.first { $0.route.id == "xbox-portal" })
        #expect(xbox.evidenceLabel == "Portal's maker lists this. Not tested yet.")
    }

    @Test func displayRateNear100Hz() throws {
        let found = try #require(note("display-100hz", SetupFacts(headset: sampleHeadset(displayRate: 99.6))))
        #expect(found.title == "Your Vision Pro is running at 100 Hz")
        #expect(found.explanation == "Mains lighting can force this.")
        #expect(found.evidenceLabel == "Reported by other users, not tested yet")
    }

    @Test func otherDisplayRatesSayNothing() {
        #expect(!noteIDs(SetupFacts(headset: sampleHeadset(displayRate: 90))).contains("display-100hz"))
        #expect(!noteIDs(SetupFacts(headset: sampleHeadset(displayRate: 96))).contains("display-100hz"))
        #expect(!noteIDs(SetupFacts(headset: sampleHeadset(displayRate: nil))).contains("display-100hz"))
    }

    @Test func displayRateFromTheSmoothnessTestCounts() {
        let smooth = SmoothnessResult(measuredRateBeforeHz: 100, measuredRateAfterHz: 100, reached120Hz: false, personRating: .smooth)
        let facts = SetupFacts(headset: sampleHeadset(), testResults: TestResults(smoothness: smooth))
        #expect(noteIDs(facts).contains("display-100hz"))
    }

    @Test(arguments: [ThermalStateFact.serious, .critical]) func hotHeadsetIsAWarning(state: ThermalStateFact) throws {
        let found = try #require(note("thermal-hot", SetupFacts(headset: sampleHeadset(thermal: state))))
        #expect(found.severity == .warning)
    }

    @Test(arguments: [ThermalStateFact.nominal, .fair]) func coolHeadsetSaysNothing(state: ThermalStateFact) {
        #expect(!noteIDs(SetupFacts(headset: sampleHeadset(thermal: state))).contains("thermal-hot"))
    }

    @Test func sharpnessLowerLookedTheSame() throws {
        let result = SharpnessResult(screenWidthDegrees: 60, lowestSameAs4K: .p1440)
        let found = try #require(note("sharpness-lower-same", SetupFacts(testResults: TestResults(sharpness: result))))
        #expect(found.explanation.contains("1440p looked the same as 4K"))
        #expect(found.explanation.contains("rough guide"))
    }

    @Test func sharpness4KLookedBetter() {
        let result = SharpnessResult(screenWidthDegrees: 100, lowestSameAs4K: .p2160)
        #expect(noteIDs(SetupFacts(testResults: TestResults(sharpness: result))).contains("sharpness-4k-better"))
    }

    @Test func smoothnessResultReplacesTheInvitationToTryIt() {
        let reached = SmoothnessResult(measuredRateBeforeHz: 90, measuredRateAfterHz: 120, reached120Hz: true, personRating: .smooth)
        let facts = SetupFacts(headset: sampleHeadset(), testResults: TestResults(smoothness: reached))
        #expect(noteIDs(facts).contains("smoothness-120-worked"))
        #expect(!noteIDs(facts).contains("headset-m5"))

        let stayed = SmoothnessResult(measuredRateBeforeHz: 90, measuredRateAfterHz: 90, reached120Hz: false, personRating: .slightStutter)
        #expect(noteIDs(SetupFacts(headset: sampleHeadset(), testResults: TestResults(smoothness: stayed))).contains("smoothness-120-not-worked"))
    }

    @Test func aNoteRemovedFromTheCatalogueStaysSilent() throws {
        let data = try CatalogueFile.edited { object in
            let notes = object["notes"] as? [[String: Any]] ?? []
            object["notes"] = notes.filter { $0["id"] as? String != "mac-on-5ghz" }
        }
        let edited = try Catalogue.decode(data)
        let result = makeGuidance(facts: SetupFacts(mac: sampleMac()), catalogue: edited)
        #expect(result.notes.isEmpty)
    }

    @Test func noteWordingComesFromTheCatalogue() throws {
        let data = try CatalogueFile.edited { object in
            var notes = object["notes"] as? [[String: Any]] ?? []
            let index = notes.firstIndex { $0["id"] as? String == "mac-on-5ghz" } ?? 0
            notes[index]["title"] = "Changed with no release"
            object["notes"] = notes
        }
        let edited = try Catalogue.decode(data)
        #expect(makeGuidance(facts: SetupFacts(mac: sampleMac()), catalogue: edited).notes.first?.title == "Changed with no release")
    }

    @Test func thresholdsComeFromTheCatalogue() throws {
        let data = try CatalogueFile.edited { object in
            var thresholds = object["thresholds"] as? [String: Any] ?? [:]
            thresholds["mbpsFor4K"] = 200
            object["thresholds"] = thresholds
        }
        let edited = try Catalogue.decode(data)
        let facts = SetupFacts(testResults: TestResults(network: networkResult(worst: 100)))
        #expect(makeGuidance(facts: facts, catalogue: edited).notes.map(\.id) == ["network-1080p"])
    }

    // MARK: Ladder and next step

    private func statuses(_ facts: SetupFacts) -> [LadderStatus] {
        guidance(facts).ladder.map(\.status)
    }

    @Test func brandNewPerson() throws {
        let result = guidance(SetupFacts(mac: sampleMac(), headset: sampleHeadset()))
        // On the best free rung, Vision Captain's own Remote Play, the PS5's first.
        #expect(result.ladder.map(\.status) == [.youAreHere, .next, .later, .later])
        #expect(result.ladder[0].rung.routes == ["ps5-vision-captain"])
        #expect(result.nextStep.kind == .tryFree)
        #expect(result.nextStep.title == "Try these before buying anything")
        #expect(result.nextStep.routeIDs == ["ps5-vision-captain"])
        #expect(result.nextStep.purchase == nil)
        // With a free rung below it, the person still starts on the best one, the
        // lower one is not tried, and both are offered, best first.
        let below = makeGuidance(facts: SetupFacts(mac: sampleMac(), headset: sampleHeadset()), catalogue: try CatalogueFile.withAFreeWayBelowThePS5sBest())
        #expect(below.ladder.map(\.status) == [.done, .youAreHere, .next, .later, .later])
        #expect(below.ladder[1].rung.routes == ["ps5-vision-captain"])
        #expect(below.ladder[0].statusLabel == catalogue.wording.ladderStatus.notTried)
        #expect(below.nextStep.routeIDs == ["ps5-vision-captain", CatalogueFile.wayBelowID])
    }

    @Test func brandNewPersonOnEitherDeviceAlone() {
        for facts in [SetupFacts(mac: sampleMac()), SetupFacts(headset: sampleHeadset()), SetupFacts()] {
            #expect(guidance(facts).nextStep.title == "Try these before buying anything")
        }
    }

    @Test func someoneWithCardAndStrap() {
        let result = guidance(allOwned())
        // The route with sound comes before the direct one, and it needs no strap.
        #expect(result.ladder.map(\.status) == [.done, .youAreHere, .next, .later])
        #expect(result.ladder[1].rung.id == "capture-mac")
        #expect(result.ladder[1].statusLabel == "You are here")
        // Owning hardware doesn't mean the free paths were tried, and they may be enough.
        #expect(result.ladder[0].statusLabel == "Not tried")
        #expect(!result.ladder[0].wasTried)
        #expect(result.nextStep.kind == .tryFree)
        #expect(result.nextStep.routeIDs == ["ps5-vision-captain"])
    }

    @Test func someoneWithOnlyACard() {
        let result = guidance(allOwned(strap: .none))
        #expect(result.ladder.map(\.status) == [.done, .youAreHere, .next, .later])
        #expect(result.nextStep.routeIDs == ["ps5-vision-captain"])
    }

    @Test func aCardOwnerReachesTheCaptureRouteOnceTheFreeOnesAreTried() {
        var facts = allOwned(wants: [.ps5], strap: .none)
        facts.answers.pathTrials = ["ps5-vision-captain": PathTrial(tried: true, goodEnough: false)]
        let result = guidance(facts)
        #expect(result.nextStep.routeIDs == ["capture-mac-display"])
        #expect(result.ladder[0].statusLabel == "Below yours")
        #expect(result.ladder[0].wasTried)
    }

    @Test func theRouteWithSoundComesBeforeTheDirectOne() {
        var facts = allOwned(wants: [.ps5])
        facts.answers.pathTrials = ["capture-mac-display": PathTrial(tried: true, goodEnough: false)]
        // Once that rung is used up, the person moves to the direct rung.
        #expect(guidance(facts).ladder.map(\.rung.id)[2] == "capture-headset")
        #expect(guidance(facts).ladder[2].status == .youAreHere)
    }

    @Test func aStrapAloneDoesNotMoveThePS5Ladder() {
        let result = guidance(allOwned(card: false, strap: .gen2))
        #expect(result.ladder.map(\.status) == [.youAreHere, .next, .later, .later])
    }

    private func tried(_ trials: [String: Bool], card: Bool = false, wants: Set<PlayTarget> = [.ps5]) -> SetupFacts {
        var facts = allOwned(wants: wants, card: card, strap: .none)
        facts.answers.pathTrials = trials.mapValues { PathTrial(tried: true, goodEnough: $0) }
        return facts
    }

    @Test func triedOneFreeRouteMovesToTheNext() throws {
        // No PS5 rung has a second free way now, so this is a catalogue with one
        // below the best free rung. Trying the best offers the free way below, and
        // the person stays on the best free rung: a lower one is never the step up.
        let result = makeGuidance(facts: tried(["ps5-vision-captain": false]), catalogue: try CatalogueFile.withAFreeWayBelowThePS5sBest())
        #expect(result.nextStep.kind == .tryFree)
        #expect(result.nextStep.routeIDs == [CatalogueFile.wayBelowID])
        #expect(result.nextStep.title == "Try Other app on your Mac next")
        #expect(result.ladder[0].status == .done)
        #expect(result.ladder[1].status == .youAreHere)
        #expect(result.ladder[2].status == .next)
        // A rung with two ways offers its second before moving up.
        let two = makeGuidance(facts: tried(["ps5-vision-captain": false]), catalogue: try CatalogueFile.withTwoWaysOnThePS5sFirstRung())
        #expect(two.nextStep.kind == .tryFree)
        #expect(two.nextStep.routeIDs == [CatalogueFile.otherWayID])
        #expect(two.nextStep.title == "Try Other app next")
        #expect(two.ladder[0].status == .youAreHere)
    }

    @Test func theBestFreeRungUsedUpStillOffersTheFreeWayBelow() throws {
        let result = makeGuidance(facts: tried(["ps5-vision-captain": false]), catalogue: try CatalogueFile.withAFreeWayBelowThePS5sBest())
        #expect(result.ladder.map(\.status) == [.done, .youAreHere, .next, .later, .later])
        #expect(result.nextStep.routeIDs == [CatalogueFile.wayBelowID])
    }

    @Test func noFreeRouteLeftMeansTheNextPurchase() throws {
        // Vision Captain's own Remote Play is the PS5's only free way now.
        let result = guidance(tried(["ps5-vision-captain": false]))
        #expect(result.ladder.map(\.status) == [.youAreHere, .next, .later, .later])
        #expect(result.nextStep.kind == .buy)
        let purchase = try #require(result.nextStep.purchase)
        #expect(purchase.id == "capture-card")
        #expect(result.nextStep.title == "Next to buy: Elgato 4K X capture card")
        #expect(result.nextStep.explanation == purchase.reason)
    }

    @Test func aGoodEnoughPathEndsTheClimb() throws {
        let result = guidance(tried(["ps5-vision-captain": true]))
        #expect(result.ladder.map(\.status) == [.youAreHere, .later, .later, .later])
        #expect(result.nextStep.kind == .allSet)
        #expect(result.nextStep.title == "You're all set")
        // A free way on a lower rung found good enough ends it too, on its own rung.
        let below = makeGuidance(facts: tried([CatalogueFile.wayBelowID: true]), catalogue: try CatalogueFile.withAFreeWayBelowThePS5sBest())
        #expect(below.ladder.map(\.status) == [.youAreHere, .later, .later, .later, .later])
        #expect(below.nextStep.kind == .allSet)
    }

    @Test func afterTheCardComesTheStrap() throws {
        let result = guidance(tried(["ps5-vision-captain": false, "capture-mac-display": false], card: true))
        #expect(result.nextStep.kind == .buy)
        #expect(try #require(result.nextStep.purchase).id == "developer-strap")
    }

    @Test func nothingLeftAtAllIsAllSet() {
        var facts = allOwned(wants: [.ps5])
        let ids = ["ps5-vision-captain", "capture-mac-display", "capture-direct"]
        facts.answers.pathTrials = Dictionary(uniqueKeysWithValues: ids.map { ($0, PathTrial(tried: true, goodEnough: false)) })
        #expect(guidance(facts).nextStep.kind == .allSet)
    }

    private func everythingTried(wants: Set<PlayTarget> = [.ps5]) -> SetupFacts {
        var facts = allOwned(wants: wants)
        let ids = ["ps5-vision-captain", "capture-mac-display", "capture-direct", "capture-cable-stream"]
        facts.answers.pathTrials = Dictionary(uniqueKeysWithValues: ids.map { ($0, PathTrial(tried: true, goodEnough: false)) })
        return facts
    }

    private let passing4K = EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 10, p95Ms: 11, framesDropped: 0)
    private let failing4K = EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 30, p95Ms: 40, framesDropped: 20)
    private let passing1080 = EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 5, p95Ms: 6, framesDropped: 0)
    private let failing1080 = EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 18, p95Ms: 20, framesDropped: 9)

    /// The same file, with the cable stream built, so the new Mac would really help.
    private func catalogueWithCableStreamBuilt() throws -> Catalogue {
        try Catalogue.decode(CatalogueFile.edited { object in
            var routes = object["routes"] as? [[String: Any]] ?? []
            let index = routes.firstIndex { $0["id"] as? String == "capture-cable-stream" } ?? 0
            routes[index]["kind"] = "builtIn"
            object["routes"] = routes
        })
    }

    @Test func aNewMacNeedsTwoFailuresAndARouteItHelps() throws {
        var facts = everythingTried()
        let built = try catalogueWithCableStreamBuilt()

        facts.testResults.encode = EncodeTestResult(runs: [passing4K])
        #expect(makeGuidance(facts: facts, catalogue: built).nextStep.kind == .allSet)

        // One bad pass could be a background task.
        facts.testResults.encode = EncodeTestResult(runs: [passing1080, failing4K], previousRuns: [passing1080, passing4K])
        #expect(makeGuidance(facts: facts, catalogue: built).nextStep.kind == .allSet)

        facts.testResults.encode = EncodeTestResult(runs: [passing1080, failing4K], previousRuns: [passing1080, failing4K])
        #expect(try #require(makeGuidance(facts: facts, catalogue: built).nextStep.purchase).id == "new-mac")
    }

    @Test func aNewMacIsNotOfferedWhenNoBuiltRouteUsesTheEncoder() {
        // Mac Virtual Display is Apple's own stream, and the cable stream isn't built.
        var facts = everythingTried(wants: [.ps5, .macGames])
        facts.answers.pathTrials["mac-games-virtual-display"] = PathTrial(tried: true, goodEnough: false)
        facts.answers.pathTrials["virtual-display-cable"] = PathTrial(tried: true, goodEnough: false)
        facts.testResults.encode = EncodeTestResult(runs: [passing1080, failing4K], previousRuns: [passing1080, failing4K])
        #expect(guidance(facts).nextStep.purchase == nil)
    }

    @Test func aNewMacIsNotOfferedWhen1080pFailedToo() throws {
        var facts = everythingTried()
        facts.testResults.encode = EncodeTestResult(runs: [failing1080, failing4K], previousRuns: [failing1080, failing4K])
        let built = try catalogueWithCableStreamBuilt()
        #expect(makeGuidance(facts: facts, catalogue: built).nextStep.purchase == nil)
    }

    // MARK: People with no console

    @Test func someoneNewCanSayTheyHaveNoPS5() {
        let result = guidance(SetupFacts(mac: sampleMac(), headset: sampleHeadset()))
        #expect(result.nextStep.title == "Try these before buying anything")
        #expect(result.nextStep.explanation.hasPrefix("If you have a PS5"))
        #expect(result.nextStep.unconfirmed == [.ps5])
        #expect(result.nextStep.alsoRouteIDs == ["mac-games-virtual-display"])
        #expect(result.nextStep.alsoExplanation != nil)

        var answers = PersonAnswers()
        answers.stopWanting(.ps5)
        let without = guidance(SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: answers))
        #expect(without.nextStep.routeIDs == ["mac-games-virtual-display"])
        #expect(without.nextStep.unconfirmed.isEmpty)
    }

    @Test func aPS5OwnerIsNotAskedAboutIt() {
        let result = guidance(SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: PersonAnswers(ownsPS5: true)))
        #expect(result.nextStep.title == "Try these before buying anything")
        #expect(result.nextStep.unconfirmed.isEmpty)
        #expect(result.nextStep.alsoRouteIDs.isEmpty)
    }

    @Test func afterMacGamesSomeoneWithNoPS5IsAskedNotSold() throws {
        var answers = PersonAnswers()
        answers.pathTrials["mac-games-virtual-display"] = PathTrial(tried: true, goodEnough: true)
        let result = guidance(SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: answers))
        #expect(result.nextStep.kind == .confirmOwnership)
        #expect(result.nextStep.title == "Do you have a PS5?")
        #expect(result.nextStep.unconfirmed == [.ps5])
        #expect(result.nextStep.purchase == nil)
    }

    @Test func aRouteForAConsoleTheyDoNotOwnIsNeverOffered() {
        var facts = SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: PersonAnswers(wants: [.xbox]))
        #expect(!guidance(facts).nextStep.routeIDs.contains("xbox-portal"))
        #expect(guidance(facts).nextStep.kind == .confirmOwnership)
        facts.answers.markOwned(.xbox)
        #expect(guidance(facts).nextStep.routeIDs == ["xbox-portal"])
    }

    @Test func tryingARouteNamesItsRealCost() throws {
        // No second PS5 way is free now, so a Mac game's way shows it.
        let display = guidance(tried([:], wants: [.macGames])).nextStep
        #expect(display.routeIDs == ["mac-games-virtual-display"])
        #expect(display.explanation.contains("Cost: Free. It's part of your Mac and Vision Pro."))
        // A way whose price isn't known says so.
        let other = makeGuidance(facts: tried(["ps5-vision-captain": false]), catalogue: try CatalogueFile.withTwoWaysOnThePS5sFirstRung()).nextStep
        #expect(other.routeIDs == [CatalogueFile.otherWayID])
        #expect(other.explanation.contains("The price isn't published on its site."))
        #expect(!other.explanation.contains("costs you nothing"))
    }

    // MARK: Capture devices

    private let webcam = CaptureDeviceFact(name: "Some New Camera", modelID: "UVC Camera VendorID_1133 ProductID_2144")

    @Test(arguments: ["Logitech BRIO", "OBS Virtual Camera", "Insta360 Link", "Some New Camera"])
    func anUnknownCameraIsNeverTakenForACaptureCard(name: String) {
        let device = CaptureDeviceFact(name: name, modelID: "UVC Camera")
        let facts = SetupFacts(mac: sampleMac(captureDevices: [device]), headset: sampleHeadset(), answers: PersonAnswers(ownsPS5: true))
        #expect(!facts.ownsCaptureCard(catalogue: catalogue))
        #expect(guidance(facts).ladder[0].status == .youAreHere)
        #expect(guidance(facts).ladder[0].rung.id == "remote-play-headset")
        #expect(!guidance(facts).readyNow.map(\.route.id).contains("capture-mac-display"))
    }

    @Test func anUnknownDeviceWaitsForThePersonToSay() throws {
        var facts = SetupFacts(mac: sampleMac(captureDevices: [webcam]), headset: sampleHeadset(), answers: PersonAnswers(wants: [.ps5], ownsPS5: true))
        #expect(facts.possibleCaptureCards(catalogue: catalogue) == [webcam])
        #expect(facts.detectedCaptureCards(catalogue: catalogue).isEmpty)

        // Once they say they own a card, that device counts, so the step can tick.
        facts.answers.ownsCaptureCard = true
        #expect(facts.detectedCaptureCards(catalogue: catalogue) == [webcam])
        let route = try #require(guidance(facts).readyNow.first { $0.route.id == "capture-mac-display" })
        #expect(route.steps[2].state == .passed)
    }

    @Test func aCardOnTheMacDoesNotTickAStepAboutTheHeadset() throws {
        var facts = allOwned()
        facts.mac = sampleMac(captureDevices: [sampleCard])
        let onMac = try #require(guidance(facts).readyNow.first { $0.route.id == "capture-direct" })
        #expect(onMac.steps[2].state == .notYet)

        facts.mac = sampleMac()
        facts.headset = sampleHeadset(captureDevices: [sampleCard])
        let onHeadset = try #require(guidance(facts).readyNow.first { $0.route.id == "capture-direct" })
        #expect(onHeadset.steps[2].state == .passed)
    }

    // MARK: Step notes

    @Test func theDisplayCheckSaysItIsAGuess() throws {
        var facts = allOwned(wants: [.macGames])
        facts.mac = sampleMac(virtualDisplay: true)
        let route = try #require(guidance(facts).readyNow.first { $0.route.id == "mac-games-virtual-display" })
        let step = try #require(route.steps.first { $0.step.check == .macVirtualDisplayActive })
        #expect(step.checkNote == "Looks connected. That's a best guess from the display's name.")
    }

    @Test func aDisplayThatNeverTicksStillHasAWayOut() throws {
        let route = try #require(guidance(allOwned(wants: [.macGames])).readyNow.first { $0.route.id == "mac-games-virtual-display" })
        let step = try #require(route.steps.first { $0.step.check == .macVirtualDisplayActive })
        #expect(step.checkNote?.contains("even if this doesn't move on") == true)

        let alone = SetupFacts(headset: sampleHeadset(), answers: PersonAnswers(wants: [.macGames], ownsMac: true))
        let unpaired = try #require(guidance(alone).readyNow.first { $0.route.id == "mac-games-virtual-display" })
        #expect(unpaired.steps.first { $0.step.check == .macVirtualDisplayActive }?.checkNote?.contains("Pair your Mac") == true)
    }

    @Test func macVirtualDisplayStepsReachAGame() throws {
        let route = try #require(catalogue.route("mac-games-virtual-display"))
        let text = route.steps.map(\.text).joined(separator: " ")
        #expect(text.contains("Open your game"))
        #expect(text.contains("say if it was good enough"))
        #expect(text.contains("tap Connect"))
    }

    // MARK: Old readings and odd numbers

    @Test func aSavedHeadsetSaysNothingAboutHowItIsNow() {
        var old = sampleHeadset(thermal: .critical, displayRate: 100)
        old.isFromEarlier = true
        let ids = noteIDs(SetupFacts(headset: old))
        #expect(!ids.contains("thermal-hot"))
        #expect(!ids.contains("display-100hz"))
        #expect(ids.contains("headset-m5"), "The model is still known")
    }

    @Test func aHugeNumberCanNotCrashTheNotes() {
        let facts = SetupFacts(testResults: TestResults(network: networkResult(worst: 1e300)))
        #expect(noteIDs(facts).contains("network-4k"))
    }

    @Test func aSlowResultOnEthernetDoesNotAskForEthernet() throws {
        let wired = [EthernetFact(name: "en5", linkSpeedMbps: 1000)]
        let facts = SetupFacts(mac: sampleMac(ethernet: wired), testResults: TestResults(network: networkResult(worst: 10)))
        let found = try #require(note("network-too-slow-wired", facts))
        #expect(found.explanation.contains("already on Ethernet"))
        #expect(!noteIDs(facts).contains("network-too-slow"))
    }

    @Test func theSixGigahertzNoteOffersAWayForAMacBook() throws {
        let found = try #require(note("mac-on-6ghz", SetupFacts(mac: sampleMac(wifi: WiFiFact(band: .ghz6)))))
        #expect(found.explanation.contains("adapter"))
        #expect(found.explanation.contains("5 GHz"))
    }

    @Test func macGamesOnlyNeverSuggestsACaptureCard() throws {
        let facts = tried(["mac-games-virtual-display": false], wants: [.macGames])
        #expect(try #require(guidance(facts).nextStep.purchase).id == "developer-strap")
    }

    @Test func otherWantsAreStillOfferedAfterPS5IsSorted() {
        let result = guidance(tried(["ps5-vision-captain": true], wants: [.ps5, .macGames]))
        #expect(result.nextStep.kind == .tryFree)
        #expect(result.nextStep.routeIDs == ["mac-games-virtual-display"])
    }

    @Test func xboxOnlyGetsTheXboxRoute() {
        let result = guidance(SetupFacts(mac: sampleMac(), headset: sampleHeadset(), answers: PersonAnswers(wants: [.xbox], ownsXbox: true)))
        #expect(result.nextStep.routeIDs == ["xbox-portal"])
    }

    @Test func wantingNothingAsksThemToChoose() {
        let result = guidance(SetupFacts(answers: PersonAnswers(wants: [])))
        #expect(result.nextStep.kind == .chooseWhatToPlay)
    }

    @Test func aLadderThatNamesAMissingRouteDoesNotCrash() throws {
        let data = try CatalogueFile.edited { object in
            var routes = object["routes"] as? [[String: Any]] ?? []
            routes.removeAll { $0["id"] as? String == "ps5-vision-captain" }
            object["routes"] = routes
        }
        let edited = try Catalogue.decode(data)
        let result = makeGuidance(facts: SetupFacts(), catalogue: edited)
        // Its rung is left out. No free rung is left, so the person stands on the lowest.
        #expect(result.ladder.map(\.rung.id) == ["capture-mac", "capture-headset", "cable-stream"])
        #expect(result.ladder.first?.status == .youAreHere)
    }

    @Test func anEmptyLadderDoesNotCrash() throws {
        let data = try CatalogueFile.edited { $0["ladder"] = [[String: Any]]() }
        let edited = try Catalogue.decode(data)
        let result = makeGuidance(facts: SetupFacts(), catalogue: edited)
        #expect(result.ladder.isEmpty)
    }

    @Test func guidanceCarriesTheCatalogueVersion() {
        #expect(guidance(SetupFacts()).catalogueVersion == catalogue.catalogueVersion)
    }

    // MARK: Merging facts

    @Test func aRatingOnOneDeviceChangesTheAdviceOnTheOther() {
        var onHeadset = PersonAnswers(wants: [.ps5], ownsPS5: true)
        onHeadset.pathTrials["ps5-vision-captain"] = PathTrial(tried: true, goodEnough: true)
        onHeadset.changedOn = Date(timeIntervalSince1970: 200)
        var onMac = PersonAnswers(wants: [.ps5], ownsPS5: true)
        onMac.changedOn = Date(timeIntervalSince1970: 100)

        let mac = SetupFacts(mac: sampleMac(), answers: onMac)
        let headset = SetupFacts(headset: sampleHeadset(), answers: onHeadset)
        #expect(guidance(mac).nextStep.kind == .tryFree)
        #expect(guidance(mac.merging(peer: headset)).nextStep.kind == .allSet)
        #expect(guidance(headset.merging(peer: mac)).nextStep.kind == .allSet, "The older answers change nothing")
    }

    @Test func answersWithNoDateNeverReplaceAnything() {
        var changed = PersonAnswers(ownsPS5: true)
        changed.changedOn = Date(timeIntervalSince1970: 100)
        let untouched = PersonAnswers()
        #expect(changed.newest(untouched) == changed)
        #expect(untouched.newest(changed) == changed)
        #expect(untouched.newest(PersonAnswers(ownsXbox: true)) == untouched)
    }

    @Test func mergingKeepsOwnFactsAndAddsThePeers() {
        let mac = SetupFacts(mac: sampleMac(), answers: PersonAnswers(ownsPS5: true))
        let headset = SetupFacts(headset: sampleHeadset(), answers: PersonAnswers(ownsPS5: false))
        let merged = mac.merging(peer: headset)
        #expect(merged.mac == sampleMac())
        #expect(merged.headset == sampleHeadset())
        #expect(merged.answers.ownsPS5)
    }

    @Test func mergingKeepsTheNewestResult() {
        let old = SharpnessResult(screenWidthDegrees: 50, lowestSameAs4K: .p1080, measuredOn: Date(timeIntervalSince1970: 100))
        let new = SharpnessResult(screenWidthDegrees: 90, lowestSameAs4K: .p2160, measuredOn: Date(timeIntervalSince1970: 200))
        let merged = TestResults(sharpness: old).merging(TestResults(sharpness: new))
        #expect(merged.sharpness == new)
        #expect(TestResults(sharpness: new).merging(TestResults(sharpness: old)).sharpness == new)
    }
}
