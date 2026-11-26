// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import GameController
import VisionHDMICore

extension AppModel {
    // MARK: Detection

    /// Waits a moment, because one plug-in sets off a burst of notices.
    /// After a change, looks again soon, then twice more as things settle: a
    /// strap's Thunderbolt link and its power records come up seconds after the
    /// Vision Pro first appears on USB, often with no notice of their own.
    func somethingChanged() {
        detectTask?.cancel()
        detectTask = Task { [weak self] in
            for wait in [Duration.milliseconds(400), .seconds(3), .seconds(5)] {
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled else { return }
                await self?.detect()
            }
        }
    }

    func detect() async {
        isDetecting = true
        defer { isDetecting = false }
        let catalogue = store.catalogue
        let displays = MacDetector.displayNames()
        let virtualSize = MacDetector.virtualDisplaySize(catalogue: catalogue)
        var detected = await Task.detached(priority: .userInitiated) {
            MacDetector.detect(catalogue: catalogue, displayNames: displays, virtualDisplaySize: virtualSize)
        }.value
        #if DEBUG
        if debug.sampleStrap {
            detected.usbDevices.append(UsbDeviceFact(productName: "Vision Pro", vendorID: 1452, productID: 4785, speedMbps: 480))
            let cable = CableFact(vendorID: 10522, productID: 32864, highestSpeedMbps: 480, maxAmps: 5, carries240W: true)
            detected.strapPort = StrapPortFact(portNumber: 2, portTransports: ["CC", "USB2", "USB3", "CIO", "DisplayPort"], cable: cable, strapVendorID: 1452, strapProductID: 30727, strapMakerName: "DevBand")
            detected.visionVirtualDisplayActive = true
            detected.virtualDisplayOverCable = true
            detected.virtualDisplaySize = detected.virtualDisplaySize ?? DisplaySizeFact(width: 2560, height: 1440)
        }
        #endif
        // Game controllers connected to this Mac, by their own names: those the
        // GameController framework has, and the Bluetooth ones the Mac's own list
        // shows, which it has even when this app is in the background. Paired
        // ones not connected, such as a controller that's off, are known too:
        // from that list, which the App Sandbox leaves empty, and from every
        // controller this app has seen connected before, as the Vision Pro does.
        let bluetooth = await Task.detached(priority: .utility) { MacDetector.bluetoothGamepads() }.value
        var controllers = GCController.controllers().map { ControllerFact(name: $0.vendorName ?? $0.productCategory, category: $0.productCategory) }
        for pad in bluetooth.connected where !controllers.contains(where: { $0.name == pad.name }) { controllers.append(pad) }
        detected.controllers = controllers
        let newlySeen = controllers.filter { pad in !rememberedControllers.contains { $0.name == pad.name } }
        rememberedControllers += newlySeen
        var known = bluetooth.paired
        for pad in rememberedControllers where !known.contains(where: { $0.name == pad.name }) { known.append(pad) }
        detected.knownControllers = known.filter { pad in !controllers.contains { $0.name == pad.name } }
        #if DEBUG
        if debug.sampleTip { TipJar.shared.samplePrice = "£4.99" }
        if debug.soundLine != nil { soundSending = .sending }
        if debug.sampleController {
            detected.controllers = [ControllerFact(name: "DualSense Wireless Controller", category: "DualSense")]
        }
        #endif
        detected.appVersion = Catalogue.appVersion
        detected.streamTest = true
        // Only with the strap plugged in and Mac Virtual Display on is there a link to measure.
        if detected.visionVirtualDisplayActive, detected.hasStrapCable(catalogue: catalogue), detected.virtualDisplayOverCable == nil {
            detected.virtualDisplayOverCable = await MacDetector.virtualDisplayOverCable(strap: catalogue.strap)
        }
        // A look that found nothing new, as most of the settling ones do,
        // needs no new entry in the change log worked out.
        let foundAChange = detected != mac
        mac = detected
        if let live = connectedPeers.last.flatMap({ peerHeadsets[$0.id] }) { keepForLater(live) }
        #if DEBUG
        if debug.sampleHeadset != nil {
            testResults = ScreenshotSample.results(for: SetupFacts(mac: mac, headset: headset, answers: answers), catalogue: catalogue)
            if debug.sampleStream { testResults.stream = ScreenshotSample.streamWithStalls() }
            networkResultConnection = nil
        }
        #endif
        if !newlySeen.isEmpty { save() }
        shareFacts()
        if foundAChange || !newlySeen.isEmpty { scheduleChangeLog() }
        #if DEBUG
        if debug.sampleHistory, testHistory.runs.isEmpty { fillSampleHistory() }
        if debug.sampleChanges, changeLog.entries.isEmpty { fillSampleChanges() }
        #endif
    }

    /// For the Refresh button. Reading this Mac stays on this Mac, so it only
    /// goes online if update checks are on.
    func refresh() async {
        await detect()
        if store.updateChecksEnabled {
            await refreshGuidance(always: true)
        }
    }

    /// With `always`, it checks even when checks are off, because the person asked.
    func refreshGuidance(always: Bool) async {
        let outcome = always ? await store.refresh() : await store.refreshIfDue()
        if case .updated = outcome {
            await detect()
        }
        scheduleChangeLog()
    }
}
