// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct InternetSpeedTestTests {
    @Test func appleConfigGivesTheProbeTheDownloadAndTheUpload() throws {
        // As mensura.cdn-apple.com served it on 15 Nov 2026.
        let json = #"""
        { "version": 1,
          "test_endpoint": "gbmnc1-edge-bx-012.aaplimg.com",
          "urls": {
              "small_https_download_url": "https://mensura.cdn-apple.com/api/v1/gm/small",
              "large_https_download_url": "https://mensura.cdn-apple.com/api/v1/gm/large",
              "https_upload_url": "https://mensura.cdn-apple.com/api/v1/gm/slurp",
              "small_download_url": "https://mensura.cdn-apple.com/api/v1/gm/small",
              "large_download_url": "https://mensura.cdn-apple.com/api/v1/gm/large",
              "upload_url": "https://mensura.cdn-apple.com/api/v1/gm/slurp"
           }
        }
        """#
        let urls = try InternetSpeedTest.urls(fromJSON: Data(json.utf8))
        #expect(urls.small.absoluteString.hasSuffix("/small"))
        #expect(urls.large.absoluteString.hasSuffix("/large"))
        #expect(urls.upload.absoluteString.hasSuffix("/slurp"))
        #expect(throws: InternetSpeedTest.Failure.noConfig) { try InternetSpeedTest.urls(fromJSON: Data("{}".utf8)) }
    }

    @Test func eachDeviceKeepsItsNewestInternetResult() {
        let old = InternetTestResult(downloadMbps: 100, uploadMbps: 10, idleDelayMs: 20, busyDelayMs: 80, measuredOn: Date(timeIntervalSince1970: 1), headsetConnection: "wifi")
        let new = InternetTestResult(downloadMbps: 300, uploadMbps: 30, idleDelayMs: 10, busyDelayMs: 40, measuredOn: Date(timeIntervalSince1970: 2), headsetConnection: "ethernet")
        let merged = TestResults(headsetInternet: old).merging(TestResults(headsetInternet: new))
        #expect(merged.headsetInternet == new)
        #expect(merged.internet == nil)
        // A message from an older build without it still reads.
        let decoded = try? JSONDecoder().decode(TestResults.self, from: Data(#"{"internet": null}"#.utf8))
        #expect(decoded?.headsetInternet == nil)
    }

    /// Against Apple's real servers, so only when asked:
    /// `VISION_LIVE_INTERNET=1 swift test --filter liveRun`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VISION_LIVE_INTERNET"] != nil))
    func liveRun() async throws {
        let result = try await InternetSpeedTest().run(headsetConnection: "ethernet")
        print("live internet: \(result.downloadMbps) down, \(result.uploadMbps) up, idle \(result.idleDelayMs) ms, busy \(result.busyDelayMs) ms")
        #expect(result.downloadMbps > 1)
        #expect(result.uploadMbps > 0.1)
        #expect(result.busyDelayMs >= result.idleDelayMs)
        #expect(result.headsetConnection == "ethernet")
    }
}
