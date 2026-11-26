// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import VisionHDMICore

#if DEBUG
extension AppModel {
    /// `--settings`: one headset connected and one paired the old way, for a screenshot.
    func showSamplePairedHeadsets() {
        pairedHeadsets = [
            PairedHeadset(id: "sample-1", sharesOldKey: false, isConnected: true),
            PairedHeadset(id: "sample-2", sharesOldKey: true, isConnected: false),
        ]
        pairedHeadsetNames = ["sample-1": "Apple Vision Pro (M5)", "sample-2": "Apple Vision Pro"]
    }

    /// `--sample-changes`: three changes leading to this Mac's setup now: a Wi-Fi
    /// test, then the strap plugged in. Built on this Mac's own facts.
    func fillSampleChanges() {
        let catalogue = store.catalogue
        func snapshot(_ facts: SetupFacts) -> SetupSnapshot {
            let findings = TestFindings(network: facts.testResults.network, encode: facts.testResults.encode, virtualDisplayShowing: facts.mac?.visionVirtualDisplayActive ?? false, strapSlow: facts.strapWarningWords(catalogue: catalogue) != nil, virtualDisplayOverCable: facts.mac?.virtualDisplayOverCable, strapOnMac: facts.strapLink(catalogue: catalogue) != nil)
            return makeSnapshot(facts: facts, findings: findings, catalogue: catalogue, testedOn: nil)
        }
        var noStrap = facts
        noStrap.mac?.usbDevices.removeAll(where: catalogue.isStrapLink)
        noStrap.mac?.strapPort = nil
        noStrap.mac?.virtualDisplayOverCable = nil
        var untested = noStrap
        untested.testResults.network = nil
        var noDisplay = untested
        noDisplay.mac?.visionVirtualDisplayActive = false
        let now = Date()
        var log = ChangeLog()
        log.update(with: snapshot(noDisplay), date: now.addingTimeInterval(-3_900), catalogue: catalogue)
        log.update(with: snapshot(untested), date: now.addingTimeInterval(-3_600), catalogue: catalogue)
        log.update(with: snapshot(noStrap), date: now.addingTimeInterval(-1_800), catalogue: catalogue)
        log.update(with: snapshot(facts), date: now.addingTimeInterval(-120), catalogue: catalogue)
        changeLog = log
    }

    private func fillSampleResults(worstMbps: Double) {
        let result = NetworkTestResult(averageMbps: worstMbps * 1.3, worstSecondMbps: worstMbps, medianRoundTripMs: 11, jitterMs: 20, durationSeconds: 10)
        testResults.network = result
        networkResultConnection = nil
        testResults.encode = EncodeTestResult(runs: [
            EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 4.9, p95Ms: 6.8, framesDropped: 0),
            EncodeRun(width: 2560, height: 1440, fps: 60, medianMs: 7.6, p95Ms: 11.2, framesDropped: 0),
            EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 10.4, p95Ms: 20.8, framesDropped: 1),
        ])
        // 1080p looked the same as 4K, so the encoding above is enough.
        testResults.sharpness = SharpnessResult(screenWidthDegrees: 60, lowestSameAs4K: .p1080)
    }

    /// `--sample-history`, built on this Mac's own facts.
    func fillSampleHistory() {
        let catalogue = store.catalogue
        let now = Date()
        func run(minutesAgo: Double, worst: Double, interface: String, change: (inout RunSetup) -> Void) -> TestRun {
            let measured = now.addingTimeInterval(-minutesAgo * 60)
            var setup = RunSetup(facts: facts, testInterface: interface, catalogue: catalogue)
            change(&setup)
            let result = NetworkTestResult(averageMbps: worst * 1.3, worstSecondMbps: worst, medianRoundTripMs: 9, jitterMs: 12, durationSeconds: 10, measuredOn: measured, macInterface: interface)
            return TestRun(kind: .network, measuredOn: measured, results: TestResults(network: result), setup: setup)
        }
        let slowCable = CableFact(vendorID: 10522, productID: 33506, highestSpeedMbps: 480, maxAmps: 5, carries240W: true)
        let fastCable = CableFact(vendorID: 1452, productID: 1, isActive: true, highestSpeedMbps: 40_000, maxAmps: 5)
        func strap(_ setup: inout RunSetup, port: Int, cable: CableFact, speed: Int) {
            setup.hasStrap = true
            setup.strapSpeedMbps = speed
            setup.strapKind = .gen2
            setup.strapPort = StrapPortFact(portNumber: port, portTransports: ["CC", "USB2", "USB3", "CIO"], cable: cable, strapVendorID: 1452, strapProductID: 30727)
        }
        testHistory = TestHistory(runs: [
            run(minutesAgo: 5, worst: 250, interface: "en0") { setup in
                setup.ethernet = nil
                setup.wifi = WiFiFact(band: .ghz6, rateMbps: 2401)
                strap(&setup, port: 2, cable: fastCable, speed: 10_000)
            },
            run(minutesAgo: 55, worst: 200, interface: "en5") { setup in
                setup.ethernet = EthernetFact(name: "en5", linkSpeedMbps: 2_500, usbSpeedMbps: 480)
                strap(&setup, port: 1, cable: slowCable, speed: 480)
            },
            run(minutesAgo: 152, worst: 46, interface: "en0") { setup in
                setup.ethernet = nil
                setup.wifi = WiFiFact(band: .ghz6, rateMbps: 2401)
                setup.hasStrap = false
                setup.strapPort = nil
                setup.strapKind = nil
                setup.strapSpeedMbps = nil
            },
        ])
    }

    /// `--guide`, for screenshots of the guided screens. Nothing here is saved.
    func openForDebug(_ guide: String) {
        if let mbps = debug.sampleMbps { fillSampleResults(worstMbps: mbps) }
        for id in debug.ratedNotGood {
            answers.pathTrials[id] = PathTrial(tried: true, goodEnough: false)
        }
        let parts = guide.split(separator: ":").map(String.init)
        switch parts.first {
        case "fresh":
            // The first open: no Vision Pro seen yet.
            break
        case "code":
            let seen = [SeenHeadset(name: "Vision Pro", hasKey: false)]
            debugSeen = seen
            seenHeadsets = seen
        case "connected", "home", "done":
            hasFinishedSetup = true
            debugConnected = true
        case "platform" where parts.count > 1:
            // `platform:ps5` opens that platform's card, its path on the picture.
            // `platform:macGames:0` also keeps its first way to improve lit.
            hasFinishedSetup = true
            debugConnected = true
            screenState.platform = PlayTarget(rawValue: parts[1])
            if let target = screenState.platform {
                answers.wants.insert(target)
                if let console = target.console { answers.markOwned(console) }
                // `--choose-controller` opens the controller's card on the picture.
                if debug.chooseController { screenState.setOpen([.controller], on: target) }
            }
            if debug.simplePicture { screenState.simplePicture = true }
        default:
            break
        }
    }

    /// `--run-network-test` starts once the headset's facts have arrived.
    /// `--auto-test`: waits for the Vision Pro, runs the network test as its
    /// button does, and prints that result and the stream test's that follows.
    func runAutoTest() async {
        func wait(upTo seconds: Double, until done: () -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while !done() {
                guard Date() < end else { return false }
                try? await Task.sleep(for: .milliseconds(200))
            }
            return true
        }
        DebugLaunch.log("AUTO waiting for the Vision Pro")
        guard await wait(upTo: 60, until: { self.isConnected }) else { DebugLaunch.fail("AUTO FAILED the Vision Pro didn't connect in 60 s") }
        // A moment for the two to swap facts, as a person takes before clicking.
        try? await Task.sleep(for: .seconds(3))
        if let mac { DebugLaunch.log("AUTO mac", ["interface": mac.wifi.map { "Wi-Fi \($0.band.rawValue) at \($0.rateMbps ?? 0) Mbps" } ?? "no Wi-Fi", "virtualDisplay": mac.visionVirtualDisplayActive ? "showing" : "not showing"]) }
        let before = testResults
        DebugLaunch.log("AUTO network test started")
        runNetworkTest()
        let finished = await wait(upTo: 60) {
            if case .failed = self.networkTest { return true }
            return self.testResults.network?.measuredOn != before.network?.measuredOn
        }
        guard finished, let network = testResults.network, network.measuredOn != before.network?.measuredOn else {
            DebugLaunch.fail("AUTO FAILED the network test gave no result: \(networkTest)")
        }
        DebugLaunch.log("AUTO network", network)
        guard await wait(upTo: 40, until: { self.testResults.stream?.measuredOn != before.stream?.measuredOn }), let stream = testResults.stream else {
            DebugLaunch.fail("AUTO FAILED no stream result within 40 s of the network result")
        }
        DebugLaunch.log("AUTO stream", stream)
        DebugLaunch.log("AUTO done")
        exit(0)
    }

    func runDebugNetworkTestIfAsked() {
        guard debug.runNetworkTest, !debugTestStarted, let link else { return }
        debugTestStarted = true
        let plan = store.catalogue.networkTest
        networkTestBegan()
        Task {
            do {
                _ = try await link.runNetworkTest(plan: plan, peerID: nil)
            } catch {
                DebugLaunch.fail("network test failed: \(error)")
            }
        }
    }
}
#endif
