// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

/// One at a time, because they share the fake web server.
@MainActor
@Suite(.serialized) struct CatalogueStoreTests {
    let folder: URL
    let clock = TestClock()

    init() throws {
        folder = try temporaryFolder()
        StubURLProtocol.reply(with: .status(404))
    }

    private func makeStore(timeout: TimeInterval = 1) -> CatalogueStore {
        let clock = self.clock
        return CatalogueStore(directory: folder, session: StubURLProtocol.session(), timeout: timeout, now: { clock.now })
    }

    private var builtInVersion: Int { Catalogue.builtIn.catalogueVersion }

    // MARK: Launch

    @Test func worksStraightAwayWithNothingCached() {
        let store = makeStore()
        #expect(store.origin == .builtIn)
        #expect(store.catalogue == Catalogue.builtIn)
        #expect(store.statusLine == "Using built-in guidance")
        #expect(StubURLProtocol.requests.isEmpty, "Launch must not wait on the network")
    }

    @Test func cachedCopyNewerThanBuiltInIsUsedAtLaunch() async throws {
        StubURLProtocol.reply(with: .status(200, body: try CatalogueFile.newer(by: 5)))
        let outcome = await makeStore().refresh()
        #expect(outcome == .updated(catalogueVersion: builtInVersion + 5))

        let reopened = makeStore()
        #expect(reopened.origin == .downloaded)
        #expect(reopened.catalogue.catalogueVersion == builtInVersion + 5)
    }

    // MARK: Read in the Vision Pro

    @Test func theVisionProReadsThisMacAsYourMac() async throws {
        let clock = self.clock
        let headset = CatalogueStore(directory: folder, session: StubURLProtocol.session(), timeout: 1, reader: .headset, now: { clock.now })
        #expect(headset.catalogue.text(.controllerStepMac) == "On your Mac, open Bluetooth settings and choose DualSense Wireless Controller.")
        #expect(headset.catalogue.text(.controllerPairMac) == "Pair your PS5 controller with your Mac")
        #expect(makeStore().catalogue.text(.controllerStepMac).hasPrefix("On this Mac"), "The Mac keeps its own words")

        StubURLProtocol.reply(with: .status(200, body: try CatalogueFile.newer(by: 5)))
        #expect(await headset.refresh() == .updated(catalogueVersion: builtInVersion + 5))
        #expect(headset.catalogue.text(.controllerStepCable) == "Or plug it into your Mac with a USB-C cable.")
        let steps = headset.catalogue.routes.flatMap { ($0.play?.steps ?? []) + $0.steps.map(\.text) }
        #expect(!steps.isEmpty && steps.allSatisfy { !$0.contains("this Mac") })
    }

    @Test func cachedCopyOlderThanBuiltInIsIgnored() throws {
        let older = try CatalogueFile.edited { $0["catalogueVersion"] = 0 }
        try older.write(to: folder.appending(path: "catalogue.json"))
        let store = makeStore()
        #expect(store.origin == .builtIn)
        #expect(store.catalogue.catalogueVersion == builtInVersion)
    }

    @Test func corruptCachedCopyFallsBackToBuiltIn() throws {
        try Data("{ not json".utf8).write(to: folder.appending(path: "catalogue.json"))
        let store = makeStore()
        #expect(store.origin == .builtIn)
        #expect(store.catalogue == Catalogue.builtIn)
    }

    @Test func statusLineNamesTheDateOfTheGuidance() async throws {
        let data = try CatalogueFile.edited {
            $0["catalogueVersion"] = Catalogue.builtIn.catalogueVersion + 1
            $0["updatedOn"] = "2026-12-03"
        }
        StubURLProtocol.reply(with: .status(200, body: data))
        let store = makeStore()
        await store.refresh()
        #expect(store.statusLine == "Guidance updated 3 Dec")
    }

    // MARK: Failures stay quiet

    @Test func missingRepositoryIsHandledQuietly() async {
        StubURLProtocol.reply(with: .status(404))
        let store = makeStore()
        #expect(await store.refresh() == .unavailable)
        #expect(store.catalogue == Catalogue.builtIn)
        #expect(store.origin == .builtIn)
    }

    @Test func serverThatNeverRepliesTimesOut() async {
        StubURLProtocol.reply(with: .hang)
        let store = makeStore(timeout: 0.2)
        let started = ContinuousClock.now
        #expect(await store.refresh() == .unavailable)
        #expect(ContinuousClock.now - started < .seconds(3))
        #expect(store.catalogue == Catalogue.builtIn)
        #expect(!store.isRefreshing)
    }

    @Test func requestAsksForAFiveSecondTimeout() async {
        let clock = self.clock
        let store = CatalogueStore(directory: folder, session: StubURLProtocol.session(), now: { clock.now })
        await store.refresh()
        #expect(StubURLProtocol.requests.first?.timeoutInterval == 5)
    }

    @Test func networkErrorIsHandledQuietly() async {
        StubURLProtocol.reply(with: .failure(.notConnectedToInternet))
        #expect(await makeStore().refresh() == .unavailable)
    }

    @Test func badJSONIsRejected() async {
        StubURLProtocol.reply(with: .status(200, body: Data("{ nope".utf8)))
        let store = makeStore()
        #expect(await store.refresh() == .rejected(.undecodable))
        #expect(store.catalogue == Catalogue.builtIn)
    }

    @Test func missingRequiredSectionIsRejected() async throws {
        let data = try CatalogueFile.edited {
            $0["catalogueVersion"] = Catalogue.builtIn.catalogueVersion + 1
            $0["wording"] = nil
        }
        StubURLProtocol.reply(with: .status(200, body: data))
        #expect(await makeStore().refresh() == .rejected(.undecodable))
    }

    @Test func olderVersionIsRejected() async throws {
        let data = try CatalogueFile.edited { $0["catalogueVersion"] = Catalogue.builtIn.catalogueVersion - 1 }
        StubURLProtocol.reply(with: .status(200, body: data))
        let store = makeStore()
        #expect(await store.refresh() == .rejected(.notNewer))
        #expect(store.origin == .builtIn)
    }

    @Test func sameVersionIsRejected() async throws {
        StubURLProtocol.reply(with: .status(200, body: try CatalogueFile.data()))
        #expect(await makeStore().refresh() == .rejected(.notNewer))
    }

    @Test func newerSchemaIsRejected() async throws {
        let data = try CatalogueFile.edited {
            $0["catalogueVersion"] = Catalogue.builtIn.catalogueVersion + 1
            $0["schemaVersion"] = Catalogue.supportedSchemaVersion + 1
        }
        StubURLProtocol.reply(with: .status(200, body: data))
        let store = makeStore()
        #expect(await store.refresh() == .rejected(.unsupportedSchema))
        #expect(store.catalogue == Catalogue.builtIn)
    }

    private func editingFirstRoute(_ change: @escaping (inout [String: Any]) -> Void) throws -> Data {
        try CatalogueFile.edited { object in
            object["catalogueVersion"] = Catalogue.builtIn.catalogueVersion + 1
            var routes = object["routes"] as? [[String: Any]] ?? []
            change(&routes[0])
            object["routes"] = routes
        }
    }

    @Test func nonHttpsStepLinkIsRejected() async throws {
        let data = try editingFirstRoute { route in
            var steps = route["steps"] as? [[String: Any]] ?? []
            steps[0]["link"] = "http://example.com/setup"
            route["steps"] = steps
        }
        StubURLProtocol.reply(with: .status(200, body: data))
        let store = makeStore()
        #expect(await store.refresh() == .rejected(.insecureLink))
        #expect(store.catalogue == Catalogue.builtIn)
    }

    @Test func nonHttpsClaimSourceIsRejected() async throws {
        let data = try editingFirstRoute { $0["sourcesOfClaim"] = ["http://example.com"] }
        StubURLProtocol.reply(with: .status(200, body: data))
        #expect(await makeStore().refresh() == .rejected(.insecureLink))
    }

    @Test func fileOverOneMegabyteIsRejected() async throws {
        let padding = String(repeating: "x", count: 1_100_000)
        let data = try CatalogueFile.edited {
            $0["catalogueVersion"] = Catalogue.builtIn.catalogueVersion + 1
            $0["padding"] = padding
        }
        StubURLProtocol.reply(with: .status(200, body: data))
        let store = makeStore()
        #expect(await store.refresh() == .rejected(.tooLarge))
        #expect(store.catalogue == Catalogue.builtIn)
    }

    @Test func statedLengthOverOneMegabyteIsRejectedEarly() async {
        StubURLProtocol.reply(with: .status(200, body: Data("{}".utf8), headers: ["Content-Length": "5000000"]))
        #expect(await makeStore().refresh() == .rejected(.tooLarge))
    }

    // MARK: Tolerating the future

    @Test func unknownRouteKindSkipsOnlyThatRoute() async throws {
        let data = try editingFirstRoute { $0["kind"] = "teleport" }
        StubURLProtocol.reply(with: .status(200, body: data))
        let store = makeStore()
        #expect(await store.refresh() == .updated(catalogueVersion: builtInVersion + 1))
        #expect(store.catalogue.routes.count == Catalogue.builtIn.routes.count - 1)
        #expect(store.catalogue.route("mac-games-virtual-display") == nil)
    }

    @Test func unknownNeedSkipsOnlyThatRoute() async throws {
        let data = try editingFirstRoute { $0["needs"] = ["mac", "nintendoSwitch"] }
        StubURLProtocol.reply(with: .status(200, body: data))
        let store = makeStore()
        #expect(await store.refresh() == .updated(catalogueVersion: builtInVersion + 1))
        #expect(store.catalogue.routes.count == Catalogue.builtIn.routes.count - 1)
    }

    @Test func unknownCheckSkipsOnlyThatRoute() async throws {
        let data = try editingFirstRoute { route in
            var steps = route["steps"] as? [[String: Any]] ?? []
            steps[0]["check"] = "hdmiSignalPresent"
            route["steps"] = steps
        }
        StubURLProtocol.reply(with: .status(200, body: data))
        let store = makeStore()
        #expect(await store.refresh() == .updated(catalogueVersion: builtInVersion + 1))
        #expect(store.catalogue.routes.count == Catalogue.builtIn.routes.count - 1)
    }

    @Test func unknownKeysAreIgnored() async throws {
        let data = try CatalogueFile.edited { object in
            object["catalogueVersion"] = Catalogue.builtIn.catalogueVersion + 1
            object["somethingNew"] = ["a": 1]
            var routes = object["routes"] as? [[String: Any]] ?? []
            routes[0]["somethingNewToo"] = true
            object["routes"] = routes
        }
        StubURLProtocol.reply(with: .status(200, body: data))
        let store = makeStore()
        #expect(await store.refresh() == .updated(catalogueVersion: builtInVersion + 1))
        #expect(store.catalogue.routes.count == Catalogue.builtIn.routes.count)
    }

    @Test func unknownPurchaseConditionSkipsOnlyThatPurchase() throws {
        let data = try CatalogueFile.edited { object in
            var purchases = object["purchases"] as? [[String: Any]] ?? []
            purchases[2]["when"] = "somethingNew"
            object["purchases"] = purchases
        }
        #expect(try Catalogue.decode(data).purchases.count == 2)
    }

    // MARK: Content that decodes but can't be used

    private func expectRejected(_ change: @escaping (inout [String: Any]) -> Void, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let data = try CatalogueFile.edited { object in
            object["catalogueVersion"] = Catalogue.builtIn.catalogueVersion + 1
            change(&object)
        }
        StubURLProtocol.reply(with: .status(200, body: data))
        let store = makeStore()
        #expect(await store.refresh() == .rejected(.unusableContent), sourceLocation: sourceLocation)
        #expect(store.catalogue == Catalogue.builtIn, sourceLocation: sourceLocation)
        #expect(store.origin == .builtIn, sourceLocation: sourceLocation)
    }

    @Test func emptySectionsAreRejected() async throws {
        for key in ["routes", "notes", "ladder", "purchases", "headsets", "macVirtualDisplayNames"] {
            try await expectRejected { $0[key] = [Any]() }
        }
    }

    @Test func everyRouteOfAnUnknownKindIsRejected() async throws {
        try await expectRejected { object in
            let routes = object["routes"] as? [[String: Any]] ?? []
            object["routes"] = routes.map { route in
                var route = route
                route["kind"] = "teleport"
                return route
            }
        }
    }

    @Test func aPlayTargetWithNoRouteIsRejected() async throws {
        try await expectRejected { object in
            let routes = object["routes"] as? [[String: Any]] ?? []
            object["routes"] = routes.filter { !(($0["sources"] as? [String]) ?? []).contains("macGames") }
        }
    }

    @Test func aMissingNoteIsRejected() async throws {
        try await expectRejected { object in
            let notes = object["notes"] as? [[String: Any]] ?? []
            object["notes"] = notes.filter { $0["id"] as? String != "mac-on-5ghz" }
        }
    }

    @Test func aNoteRetiredOnPurposeIsAccepted() async throws {
        let data = try CatalogueFile.edited { object in
            object["catalogueVersion"] = Catalogue.builtIn.catalogueVersion + 1
            let notes = object["notes"] as? [[String: Any]] ?? []
            object["notes"] = notes.filter { $0["id"] as? String != "mac-on-5ghz" }
            object["retiredNotes"] = ["mac-on-5ghz"]
        }
        StubURLProtocol.reply(with: .status(200, body: data))
        #expect(await makeStore().refresh() == .updated(catalogueVersion: builtInVersion + 1))
    }

    @Test func aLadderTypoIsRejected() async throws {
        try await expectRejected { object in
            var ladder = object["ladder"] as? [[String: Any]] ?? []
            ladder[0]["routes"] = ["ps5-vision-captainn"]
            object["ladder"] = ladder
        }
    }

    @Test func aLadderNamingASkippedRouteIsNotATypo() async throws {
        let data = try editingFirstRoute { $0["kind"] = "teleport" }
        let edited = try CatalogueFile.editedData(data) { object in
            var ladder = object["ladder"] as? [[String: Any]] ?? []
            ladder[0]["routes"] = ["ps5-vision-captain", "mac-games-virtual-display"]
            object["ladder"] = ladder
        }
        StubURLProtocol.reply(with: .status(200, body: edited))
        #expect(await makeStore().refresh() == .updated(catalogueVersion: builtInVersion + 1))
    }

    @Test func thresholdsMustMakeSense() async throws {
        let bad: [[String: Any]] = [
            ["mbpsFor4K": 0], ["mbpsFor1080p": 0], ["mbpsFor1080p": 1e300], ["mbpsFor4K": 20],
            ["frameTimeMs": -1], ["forcedDisplayRateHz": 0], ["captureUsbMbpsFor4K60": 0], ["encodeDroppedFramesAllowed": -1],
        ]
        for values in bad {
            try await expectRejected { object in
                var thresholds = object["thresholds"] as? [String: Any] ?? [:]
                thresholds.merge(values) { _, new in new }
                object["thresholds"] = thresholds
            }
        }
    }

    @Test func aNetworkTestOutOfRangeIsRejected() async throws {
        let bad: [[String: Any]] = [
            ["sampleIntervalSeconds": 0], ["sampleIntervalSeconds": -1], ["durationSeconds": 1e300], ["durationSeconds": -5],
            ["chunkBytes": 1e12], ["pingsPerSecond": 0],
        ]
        for values in bad {
            try await expectRejected { object in
                var plan = object["networkTest"] as? [String: Any] ?? [:]
                plan.merge(values) { _, new in new }
                object["networkTest"] = plan
            }
        }
    }

    @Test func otherTestSettingsOutOfRangeAreRejected() async throws {
        try await expectRejected { $0["testSettings"] = ["smoothness": ["measureSeconds": 1]] }
        try await expectRejected { $0["testSettings"] = ["encode": ["measuredSeconds": 1000]] }
    }

    @Test func theFilterForPhonesCanNotBeRemoved() async throws {
        for prefixes in [[], ["iPhone"], ["iPad"]] as [[String]] {
            try await expectRejected { object in
                var cards = object["captureCards"] as? [String: Any] ?? [:]
                cards["personalModelPrefixes"] = prefixes
                object["captureCards"] = cards
            }
        }
    }

    @Test func anEmptyNameThatMatchesEverythingIsRejected() async throws {
        try await expectRejected { $0["macVirtualDisplayNames"] = ["Vision", ""] }
        try await expectRejected { object in
            var cards = object["captureCards"] as? [String: Any] ?? [:]
            cards["notCaptureCards"] = [""]
            object["captureCards"] = cards
        }
    }

    @Test func aBadCachedCopyIsNotUsedAtLaunch() throws {
        let bad = try CatalogueFile.edited {
            $0["catalogueVersion"] = Catalogue.builtIn.catalogueVersion + 1
            $0["notes"] = [Any]()
        }
        try bad.write(to: folder.appending(path: "catalogue.json"))
        let store = makeStore()
        #expect(store.origin == .builtIn)
        #expect(store.catalogue == Catalogue.builtIn)
    }

    @Test func aMalformedRouteStillRejectsTheFile() async throws {
        let data = try editingFirstRoute { $0["title"] = nil }
        StubURLProtocol.reply(with: .status(200, body: data))
        #expect(await makeStore().refresh() == .rejected(.undecodable))
    }

    // MARK: Refreshing

    @Test func acceptedDownloadIsSavedInTheFolder() async throws {
        let body = try CatalogueFile.newer()
        StubURLProtocol.reply(with: .status(200, body: body))
        await makeStore().refresh()
        #expect(try Data(contentsOf: folder.appending(path: "catalogue.json")) == body)
    }

    @Test func sendsTheETagBackAndAccepts304() async throws {
        StubURLProtocol.reply(with: .status(200, body: try CatalogueFile.newer(), headers: ["ETag": "\"abc\""]))
        let store = makeStore()
        await store.refresh()

        StubURLProtocol.reply(with: .status(304))
        #expect(await store.refresh() == .notModified)
        #expect(StubURLProtocol.requests.first?.value(forHTTPHeaderField: "If-None-Match") == "\"abc\"")
        #expect(store.origin == .downloaded)

        // The tag survives a relaunch.
        StubURLProtocol.reply(with: .status(304))
        #expect(await makeStore().refresh() == .notModified)
        #expect(StubURLProtocol.requests.first?.value(forHTTPHeaderField: "If-None-Match") == "\"abc\"")
    }

    @Test func aTagWithNoFileIsNotSent() async throws {
        StubURLProtocol.reply(with: .status(200, body: try CatalogueFile.newer(), headers: ["ETag": "\"abc\""]))
        await makeStore().refresh()
        try FileManager.default.removeItem(at: folder.appending(path: "catalogue.json"))

        StubURLProtocol.reply(with: .status(404))
        await makeStore().refresh()
        #expect(StubURLProtocol.requests.first?.value(forHTTPHeaderField: "If-None-Match") == nil)
    }

    @Test func aFileThatCouldNotBeSavedLeavesNoTag() async throws {
        // A folder where the file should go makes the write fail.
        try FileManager.default.createDirectory(at: folder.appending(path: "catalogue.json"), withIntermediateDirectories: true)
        StubURLProtocol.reply(with: .status(200, body: try CatalogueFile.newer(), headers: ["ETag": "\"abc\""]))
        let store = makeStore()
        #expect(await store.refresh() == .updated(catalogueVersion: builtInVersion + 1))

        StubURLProtocol.reply(with: .status(404))
        await store.refresh()
        #expect(StubURLProtocol.requests.first?.value(forHTTPHeaderField: "If-None-Match") == nil)
    }

    @Test func theSourceCountsAsLiveOnceGitHubHasAnswered() async throws {
        let store = makeStore()
        #expect(!store.sourceIsLive)
        StubURLProtocol.reply(with: .status(404))
        await store.refresh()
        #expect(!store.sourceIsLive, "A 404 proves nothing")

        StubURLProtocol.reply(with: .status(200, body: try CatalogueFile.data()))
        #expect(await store.refresh() == .rejected(.notNewer))
        #expect(store.sourceIsLive, "The file exists, even though it isn't newer")
        #expect(makeStore().sourceIsLive, "This survives a relaunch")
    }

    @Test func checksAtMostOnceADay() async {
        let store = makeStore()
        #expect(await store.refreshIfDue() == .unavailable)
        #expect(await store.refreshIfDue() == .skippedNotDue)
        clock.advance(hours: 23)
        #expect(await store.refreshIfDue() == .skippedNotDue)
        clock.advance(hours: 2)
        #expect(await store.refreshIfDue() == .unavailable)
    }

    @Test func aCheckWithNoAnswerIsNotTheDays() async {
        let store = makeStore()
        StubURLProtocol.reply(with: .failure(.notConnectedToInternet))
        #expect(await store.refreshIfDue() == .unavailable)
        #expect(store.lastCheck == nil)
        // Back online, the next launch checks rather than waiting a day.
        StubURLProtocol.reply(with: .status(404))
        #expect(await makeStore().refreshIfDue() == .unavailable)
        #expect(StubURLProtocol.requests.count == 1)
        #expect(await makeStore().refreshIfDue() == .skippedNotDue)
    }

    @Test func theDailyLimitSurvivesARelaunch() async {
        await makeStore().refreshIfDue()
        #expect(await makeStore().refreshIfDue() == .skippedNotDue)
    }

    @Test func refreshButtonIgnoresTheDailyLimit() async {
        let store = makeStore()
        await store.refreshIfDue()
        StubURLProtocol.reply(with: .status(404))
        #expect(await store.refresh() == .unavailable)
        #expect(StubURLProtocol.requests.count == 1)
    }

    @Test func updateChecksCanBeTurnedOffAndStayOff() async {
        let store = makeStore()
        #expect(store.updateChecksEnabled, "On by default")
        store.updateChecksEnabled = false
        #expect(await store.refreshIfDue() == .skippedTurnedOff)
        #expect(StubURLProtocol.requests.isEmpty)

        let reopened = makeStore()
        #expect(!reopened.updateChecksEnabled)
        #expect(await reopened.refreshIfDue() == .skippedTurnedOff)
    }

    @Test func requestCarriesNoIdentifiers() async {
        await makeStore().refresh()
        let request = StubURLProtocol.requests.first
        #expect(request?.url == CatalogueSource.remoteURL)
        #expect(request?.httpMethod == "GET")
        #expect(request?.httpShouldHandleCookies == false)
        #expect(request?.value(forHTTPHeaderField: "User-Agent") == "VisionHDMI")
        let headers = Set((request?.allHTTPHeaderFields ?? [:]).keys.map { $0.lowercased() })
        #expect(headers.isSubset(of: ["user-agent", "if-none-match", "accept", "accept-encoding", "accept-language"]))
        #expect(request?.value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test func theRealRequestCarriesNoLanguageOrIdentifiers() async throws {
        // The stub can't see headers the system adds, so this reads a real socket.
        let server = try await HeaderServer.start()
        defer { server.stop() }
        let clock = self.clock
        let store = CatalogueStore(directory: folder, remoteURL: server.url, now: { clock.now })
        await store.refresh()
        let head = await server.requestHead()
        let names = Set(head.split(separator: "\r\n").dropFirst().compactMap { $0.split(separator: ":").first?.lowercased() })
        #expect(head.lowercased().contains("accept-language: en\r\n"), "\(head)")
        #expect(names.isSubset(of: ["host", "user-agent", "accept", "accept-language", "accept-encoding", "connection", "if-none-match"]), "\(names)")
    }

    @Test func remoteAddressIsTheOneInTheSpec() {
        #expect(CatalogueSource.remoteURL.absoluteString == "https://raw.githubusercontent.com/chendoom/vision-hdmi-data/main/v2.json")
    }
}
