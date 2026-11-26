// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import VisionHDMICore

extension AppModel {
    // MARK: Tests from their rows

    /// Runs a test from its row: the Wi-Fi and the Mac's here, the Vision Pro's in the Vision Pro.
    func runTest(_ test: SetupTest) {
        switch test {
        case .network: runNetworkTest()
        case .encode: runEncodeTest()
        case .internet: runInternetTest()
        case .sharpness, .smoothness:
            resultsAtHeadsetTest = testResults
            headsetTest = test
        case .headsetInternet:
            resultsAtHeadsetTest = testResults
            headsetInternetTestFailed = false
            headsetTest = test
            headsetInternetRun += 1
            let run = headsetInternetRun
            // It takes about 20 seconds there. Without a result by a minute, it didn't
            // finish. Only this run's minute counts: an earlier run's can't end a later one.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(60))
                guard let self, self.headsetInternetRun == run, self.headsetTest == .headsetInternet else { return }
                self.headsetTest = nil
                self.headsetInternetTestFailed = true
            }
        }
    }

    /// Stops a test running in the Vision Pro.
    func stopHeadsetTest() {
        headsetInternetRun += 1
        headsetTest = nil
    }

    // MARK: The internet test

    /// macOS's own network test, against Apple's servers. Its result is tied to
    /// this Mac's connection, so it goes out of date when that changes.
    func runInternetTest() {
        guard internetTest != .running else { return }
        internetTest = .running
        let connection = macConnectionKey(mac)
        Task {
            let output = await Self.runNetworkQuality()
            guard let output, let result = InternetTestResult(networkQualityJSON: output, macConnection: connection) else {
                internetTest = .failed
                return
            }
            testResults.internet = result
            internetTest = .idle
            save()
            shareFacts()
            scheduleChangeLog()
        }
    }

    /// `networkQuality -c`, given at most 25 seconds. Its exit status isn't
    /// relied on: its output says whether it measured anything.
    nonisolated private static func runNetworkQuality() async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
                process.arguments = ["-c", "-M", "25"]
                let output = Pipe()
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: data.isEmpty ? nil : data)
            }
        }
    }

    /// Ends the Vision Pro's test once its new result is in.
    func endHeadsetTestIfDone() {
        switch headsetTest {
        case .sharpness where testResults.sharpness != nil && testResults.sharpness != resultsAtHeadsetTest.sharpness,
             .smoothness where testResults.smoothness != nil && testResults.smoothness != resultsAtHeadsetTest.smoothness,
             .headsetInternet where testResults.headsetInternet != nil && testResults.headsetInternet != resultsAtHeadsetTest.headsetInternet:
            headsetTest = nil
            headsetInternetRun += 1
        default:
            break
        }
    }

    // MARK: Tests

    func runNetworkTest(peerID: UUID? = nil) {
        guard let link, !isNetworkTestRunning else { return }
        let plan = store.catalogue.networkTest
        networkTestBegan()
        Task {
            do {
                _ = try await link.runNetworkTest(plan: plan, peerID: peerID)
            } catch {
                networkTestEnded(.failed(error as? LinkFailure ?? .testFailed))
            }
        }
    }

    var isNetworkTestRunning: Bool {
        if case .running = networkTest { true } else { false }
    }

    func networkTestBegan() {
        guard !isNetworkTestRunning else { return }
        let startedAt = Date()
        networkTest = .running(startedAt: startedAt)
        networkActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Running the network test")

        // A test the headset started can stop with no word to this Mac.
        let limit = store.catalogue.networkTest.durationSeconds + 20
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(limit))
            guard let self, self.networkTest == .running(startedAt: startedAt) else { return }
            self.networkTestEnded(.failed(.testFailed))
        }
    }

    func networkTestEnded(_ status: NetworkTestStatus) {
        networkTest = status
        if let networkActivity {
            ProcessInfo.processInfo.endActivity(networkActivity)
            self.networkActivity = nil
        }
    }

    var isEncodeTestRunning: Bool {
        if case .running = encodeTest { true } else { false }
    }

    func runEncodeTest() {
        guard !isEncodeTestRunning else { return }
        let thresholds = store.catalogue.thresholds
        let settings = store.catalogue.testSettings.encode
        let previousRuns = testResults.encode?.runs
        encodeTest = .running(EncodeProgress(fraction: 0, label: "Getting ready"))
        Task {
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Running the encode test")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                var result = try await EncodeTest.run(thresholds: thresholds, settings: settings) { progress in
                    Task { @MainActor in
                        if self.isEncodeTestRunning { self.encodeTest = .running(progress) }
                    }
                }
                result.previousRuns = previousRuns
                testResults.encode = result
                encodeTest = .idle
                save()
                shareFacts()
                scheduleChangeLog()
            } catch {
                encodeTest = .failed
            }
        }
    }
}
