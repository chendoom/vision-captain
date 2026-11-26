// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

/// A believable setup for App Store screenshots and the review video, which
/// debug launches show (`--sample-headset` on the Mac, `--sample-mac` in the
/// Vision Pro). It's the test setup: a MacBook Air (15-inch, M4) and a Vision Pro
/// (M5) with a DualSense Edge, every test run.
public enum ScreenshotSample {
    public static let controller = ControllerFact(name: "DualSense Edge Wireless Controller", category: "DualSense")

    public static func headset(onEthernet: Bool) -> HeadsetFacts {
        var sample = HeadsetFacts(
            model: .m5,
            modelIdentifier: "RealityDevice17,1",
            visionOSVersion: "27.0.1",
            hardwareAV1Decode: true,
            networkInterfaceTypes: onEthernet ? ["wired", "wifi"] : ["wifi"],
            thermalState: .nominal,
            measuredDisplayRateHz: 100,
            controllers: [controller]
        )
        // The same version as the app showing it, so nothing asks for an update.
        sample.appVersion = Catalogue.appVersion
        return sample
    }

    /// The Mac on 6 GHz Wi-Fi, showing in the Vision Pro with Mac Virtual Display.
    public static func mac() -> MacFacts {
        var sample = MacFacts(
            modelIdentifier: "Mac16,13",
            friendlyName: "MacBook Air (15-inch, M4)",
            chipName: "Apple M4",
            macOSVersion: "27.0.1",
            memoryGB: 24,
            hardwareH264Encode: true,
            hardwareHEVCEncode: true,
            wifi: WiFiFact(band: .ghz6, rateMbps: 2401),
            displayNames: ["Built-in Retina Display", "Vision"],
            visionVirtualDisplayActive: true,
            virtualDisplaySize: DisplaySizeFact(width: 2560, height: 1440),
            controllers: [controller]
        )
        sample.appVersion = Catalogue.appVersion
        return sample
    }

    /// Every test's result, as if run on `facts`: each internet result tied to
    /// the connection it would have been measured on, so it counts.
    /// A stream test as the first runs went on 18 Nov 2026: a stall of about
    /// 150 ms every half second, and the last rate ended part-way.
    public static func streamWithStalls() -> StreamTestResult {
        let plan = StreamTestPlan.standard
        var arrivals: [ThroughputSample] = []
        var total: Int64 = 0
        for index in 0..<(plan.totalFrames - 70) {
            total += Int64(plan.bytesPerFrame(step: index / plan.framesPerStep))
            let turn = Double(index) / plan.framesPerSecond
            // Held for the rest of each stall, then caught up.
            let intoStall = turn.truncatingRemainder(dividingBy: 0.52)
            let held = intoStall < 0.15 ? 0.15 - intoStall : 0
            arrivals.append(ThroughputSample(elapsedSeconds: turn + held, totalBytes: total))
        }
        return StreamTestMath.result(plan: plan, arrivals: arrivals) ?? StreamTestResult(steps: [], stalls: 0)
    }

    public static func results(for facts: SetupFacts, catalogue: Catalogue) -> TestResults {
        TestResults(
            network: NetworkTestResult(averageMbps: 156, worstSecondMbps: 120, medianRoundTripMs: 9, jitterMs: 6, durationSeconds: 10),
            encode: EncodeTestResult(runs: [
                EncodeRun(width: 1920, height: 1080, fps: 60, medianMs: 4.9, p95Ms: 6.8, framesDropped: 0),
                EncodeRun(width: 2560, height: 1440, fps: 60, medianMs: 7.6, p95Ms: 11.2, framesDropped: 0),
                EncodeRun(width: 3840, height: 2160, fps: 60, medianMs: 10.4, p95Ms: 14.8, framesDropped: 0),
            ]),
            sharpness: SharpnessResult(screenWidthDegrees: 60, lowestSameAs4K: .p1080),
            smoothness: SmoothnessResult(measuredRateBeforeHz: 90, measuredRateAfterHz: 100, reached120Hz: false, personRating: .smooth),
            internet: InternetTestResult(downloadMbps: 451, uploadMbps: 81, idleDelayMs: 16, busyDelayMs: 43, macConnection: macConnectionKey(facts.mac)),
            headsetInternet: InternetTestResult(downloadMbps: 438, uploadMbps: 79, idleDelayMs: 15, busyDelayMs: 38, headsetConnection: facts.headsetConnectionKey(catalogue: catalogue))
        )
    }
}
