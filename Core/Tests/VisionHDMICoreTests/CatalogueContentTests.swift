// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct CatalogueContentTests {
    let catalogue = Catalogue.builtIn

    @Test func bundledCopyIsIdenticalToTheLiveFile() throws {
        let source = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/VisionHDMICore/Resources/catalogue.json")
        #expect(try Data(contentsOf: source) == CatalogueFile.data())
    }

    @Test func catalogueInTheBuiltBundleMatchesTheLiveFile() throws {
        // `Catalogue.builtIn` reads the file that really ships in the resource bundle.
        #expect(try Catalogue.decode(CatalogueFile.data()) == catalogue)
    }

    @Test func topLevelFields() {
        #expect(catalogue.schemaVersion == Catalogue.supportedSchemaVersion)
        #expect(catalogue.catalogueVersion >= 1)
        #expect(catalogue.updatedOn.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil)
    }

    @Test func everyNeedInTheFileIsKnown() throws {
        // Read the raw file, because decoding would quietly skip a route with an unknown need.
        let object = try #require(JSONSerialization.jsonObject(with: CatalogueFile.data()) as? [String: Any])
        let routes = try #require(object["routes"] as? [[String: Any]])
        #expect(routes.count == catalogue.routes.count, "A route was skipped when decoding")
        let known = Set(Route.Need.allCases.map(\.rawValue))
        for route in routes {
            let needs = try #require(route["needs"] as? [String])
            #expect(Set(needs).isSubset(of: known), "\(route["id"] ?? "?")")
        }
    }

    @Test func requiredRoutesHaveTheRightShape() throws {
        let expected: [(id: String, level: Int, needs: Set<Route.Need>, evidence: Evidence)] = [
            ("mac-games-virtual-display", 0, [.mac, .headset], .documented),
            ("ps5-vision-captain", 1, [.headset, .ps5], .tested),
            ("xbox-portal", 1, [.headset, .xbox], .reported),
            ("geforce-now", 1, [.headset], .documented),
            ("geforce-now-wired", 3, [.headset, .strapGen2], .reported),
            ("capture-mac-display", 2, [.mac, .headset, .captureCard], .tested),
            ("virtual-display-cable", 3, [.mac, .headset, .strapGen2], .reported),
            ("capture-direct", 3, [.headset, .captureCard, .strapGen2], .tested),
            ("capture-cable-stream", 3, [.mac, .headset, .captureCard, .strapGen2], .untested),
        ]
        #expect(catalogue.routes.map(\.id).sorted() == expected.map(\.id).sorted())
        for item in expected {
            let route = try #require(catalogue.route(item.id))
            #expect(route.level == item.level, "\(item.id)")
            #expect(Set(route.needs) == item.needs, "\(item.id)")
            #expect(route.evidence == item.evidence, "\(item.id)")
        }
        #expect(catalogue.route("capture-cable-stream")?.kind == .planned)
    }

    @Test func routeTextCarriesTheFactsTheSpecRequires() throws {
        func all(_ id: String) throws -> String {
            let route = try #require(catalogue.route(id))
            return ([route.summary, route.picture, route.sound, route.lag, route.cost] + route.warnings + route.steps.map(\.text)).joined(separator: " ")
        }
        // What Mac Virtual Display needs is in the setup steps, which every person
        // goes through first. `JourneyTests` checks those.
        let display = try all("mac-games-virtual-display")
        for phrase in ["Connect", "5K", "Mac sound plays in your Vision Pro"] {
            #expect(display.contains(phrase), "\(phrase)")
        }

        let ours = try all("ps5-vision-captain")
        for phrase in ["Nothing to buy", "isn't a Sony product", "at most 1080p at 60 frames a second", "Settings > System > Remote Play", "Enable Remote Play", "sign in to PlayStation", "pair with your PS5"] {
            #expect(ours.contains(phrase), "\(phrase)")
        }

        let capture = try all("capture-mac-display")
        #expect(capture.contains("Settings > System > HDMI"))
        #expect(capture.contains("Enable HDCP"))
        #expect(capture.contains("straight into a TV"))
        #expect(capture.contains("Netflix"))

        let direct = try all("capture-direct")
        #expect(direct.contains("No sound in your Vision Pro"))
        #expect(direct.contains("headphones on the controller"))
        // Tested 18 Nov 2026, in place of the app makers' "4K at 120 Hz" claim.
        #expect(direct.contains("4K through a Gen 2 strap"))
        #expect(direct.contains("1080p"))

        let links = catalogue.routes.flatMap { $0.steps.compactMap(\.link?.url.absoluteString) }
        // Installing Portal for Xbox opens its App Store page, so it works when pressed in the headset.
        #expect(links.contains("https://apps.apple.com/app/id6737148404"))
        // Vision Captain's own Remote Play has nothing to install, and names the core it's built on.
        #expect(catalogue.route("ps5-vision-captain")?.steps.allSatisfy { $0.link == nil } == true)
        #expect(catalogue.route("ps5-vision-captain")?.sourcesOfClaim.map(\.url.absoluteString) == ["https://github.com/chiaki-ng/chiaki-ng-core"])
    }

    @Test func purchasesAreInOrderAndQuoteOnlyOnePrice() throws {
        #expect(catalogue.purchases.map(\.id) == ["capture-card", "developer-strap", "new-mac"])
        #expect(catalogue.purchases[0].title.contains("Elgato 4K X"))
        #expect(catalogue.purchases[1].title.contains("Gen 2"))
        #expect(catalogue.purchases[1].price?.contains("$299") == true)
        #expect(catalogue.purchases[1].warnings.joined().contains("developers"))
        #expect(catalogue.purchases[1].warnings.joined().contains("region"))
        #expect(catalogue.purchases[2].when == .encodeTestFailed)

        let text = String(decoding: try CatalogueFile.data(), as: UTF8.self)
        // The strap's price can appear more than once, such as on the spending
        // advice, but no other price may be quoted.
        let prices = text.matches(of: /[$£€]\s?\d[\d,.]*/).map { String($0.output) }
        #expect(!prices.isEmpty)
        #expect(Set(prices) == ["$299"], "Only the strap's $299 may be quoted")
    }

    @Test func thresholdsMatchTheSpec() {
        #expect(catalogue.thresholds.mbpsFor1080p == 30)
        #expect(catalogue.thresholds.mbpsFor4K == 80)
        #expect(catalogue.thresholds.frameTimeMs == 16.7)
        #expect(catalogue.thresholds.forcedDisplayRateHz == 100)
        #expect(catalogue.thresholds.captureUsbMbpsFor4K60 == 10000)
    }

    @Test func networkTestShapeMatchesTheSpec() {
        #expect(catalogue.networkTest == .standard)
    }

    /// The PS5 offers only Vision Captain's own ways and the capture card through
    /// the Mac: Sony's PS Remote Play on the Mac is gone, so Vision Captain's own
    /// Remote Play is the PS5's first rung (decided 26 Nov 2026).
    @Test func sonysAppIsGoneAndVisionCaptainsOwnRemotePlayIsThePS5sFirstRung() throws {
        #expect(catalogue.route("ps5-sony-mac") == nil)
        #expect(!catalogue.ladder.contains { $0.id == "remote-play-mac" || $0.routes.contains("ps5-sony-mac") })
        // Nothing sends anyone to Sony's download any more.
        let links = catalogue.routes.flatMap { route in
            route.steps.compactMap(\.link?.url.absoluteString) + [route.play?.link, route.play?.macDownload].compactMap { $0?.url.url.absoluteString }
        }
        #expect(!links.contains { $0.contains("playstation.net") })
        #expect(!catalogue.routes.contains { $0.play?.macApps.contains("com.playstation.RemotePlay") == true })
        #expect(!catalogue.wording.nextStep.tryFirstExplanation.contains("Sony"))
        // Vision Captain's own Remote Play is the only way that needs a PS5.
        #expect(catalogue.routes.filter { $0.needs.contains(.ps5) }.map(\.id) == ["ps5-vision-captain"])
        let first = try #require(catalogue.ladder.first)
        #expect(first.id == "remote-play-headset")
        #expect(first.routes == ["ps5-vision-captain"])
        #expect(first.title == "Remote Play in Vision Captain")
        #expect(first.shortTitle == "Remote Play")
        #expect(catalogue.route("ps5-vision-captain")?.title == "Remote Play in Vision Captain")
        // The capture card tiers are above it.
        let ours = try #require(catalogue.ladder.firstIndex { $0.routes.contains("ps5-vision-captain") })
        let card = try #require(catalogue.ladder.firstIndex { $0.routes.contains("capture-mac-display") })
        #expect(card > ours)
        // What was measured in the Vision Pro is said on the way itself.
        let lag = try #require(catalogue.route("ps5-vision-captain")?.lag)
        #expect(lag.contains("20 ms"))
        #expect(lag.contains("judder"))
        #expect(lag.contains("network cable"))
        #expect(catalogue.route("ps5-vision-captain")?.evidence == .tested)
    }

    @Test func ladderFollowsThePlanAndPointsAtRealRoutes() throws {
        #expect(catalogue.ladder.map(\.id) == ["remote-play-headset", "capture-mac", "capture-headset", "cable-stream"])
        for rung in catalogue.ladder {
            #expect(!rung.routes.isEmpty)
            for id in rung.routes {
                #expect(catalogue.route(id) != nil, "\(id)")
            }
        }
    }

    @Test func everyNoteTheRulesUseExists() {
        #expect(Set(catalogue.notes.map(\.id)) == Catalogue.notesTheRulesUse)
        #expect(catalogue.notes.count == Catalogue.notesTheRulesUse.count, "Duplicate note id")
    }

    @Test func theListOfNotesMatchesTheRules() throws {
        // The list is what stops a bad file wiping advice, so it must not drift from the rules.
        let source = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/VisionHDMICore/Guidance.swift")
        let rules = try String(contentsOf: source, encoding: .utf8)
        let named = Set(rules.matches(of: /"([a-z0-9]+(?:-[a-z0-9]+)+)"/).map { String($0.output.1) })
        #expect(named.subtracting(["capture-card"]) == Catalogue.notesTheRulesUse)
    }

    @Test func theLiveFilePassesItsOwnChecks() throws {
        // `scripts/verify.sh` runs this, so run it before publishing any edit.
        let data = try CatalogueFile.data()
        #expect(CatalogueValidator.contentProblems(in: catalogue, from: data) == [])
    }

    @Test func everyScreenTextIsInTheFile() {
        for key in ScreenText.allCases {
            #expect(catalogue.wording.screens[key.rawValue]?.isEmpty == false, "\(key)")
        }
        let known = Set(ScreenText.allCases.map(\.rawValue))
        #expect(Set(catalogue.wording.screens.keys) == known, "An entry nothing reads")
    }

    @Test func noScreenTextSaysTheAppIsOnlyForTesters() {
        for (key, text) in catalogue.wording.screens {
            for word in ["Xcode", "TestFlight", "testers"] {
                #expect(!text.localizedCaseInsensitiveContains(word), "\(key): \(word)")
            }
        }
    }

    @Test func aMissingScreenTextFallsBackToTheBuiltInWords() throws {
        let edited = try Catalogue.decode(CatalogueFile.edited { object in
            var wording = object["wording"] as? [String: Any] ?? [:]
            wording["screens"] = [String: String]()
            object["wording"] = wording
        })
        #expect(edited.text(.yourMac) == "Mac")
    }

    @Test func aScreenTextChangesWithNoRelease() throws {
        let edited = try Catalogue.decode(CatalogueFile.edited { object in
            var wording = object["wording"] as? [String: Any] ?? [:]
            var screens = wording["screens"] as? [String: String] ?? [:]
            screens["pairingCodeHelp"] = "Changed with no release"
            wording["screens"] = screens
            object["wording"] = wording
        })
        #expect(edited.text(.pairingCodeHelp) == "Changed with no release")
    }

    @Test func testSettingsMatchTheSpec() {
        let sharpness = catalogue.testSettings.sharpness
        #expect(sharpness.minimumWidthDegrees == 40)
        #expect(sharpness.maximumWidthDegrees == 110)
        #expect(sharpness.distanceMeters == 3)
        #expect(catalogue.testSettings.smoothness.measureSeconds >= 3)
        #expect(catalogue.testSettings.smoothness.requestedRateHz == 120)
        #expect(catalogue.testSettings.encode.measuredSeconds == 4)
        #expect(catalogue.testSettings == TestSettings())
    }

    @Test func testSettingsAreHeldInRangeAndOptional() throws {
        let bad = try Catalogue.decode(CatalogueFile.edited { object in
            object["testSettings"] = [
                "smoothness": ["measureSeconds": -5, "requestedRateHz": 1e300],
                "encode": ["frameCount": 1e12],
                "sharpness": ["minimumWidthDegrees": 150, "maximumWidthDegrees": 20, "startingWidthDegrees": 170],
            ]
        })
        #expect(bad.testSettings.smoothness.measureSeconds == 3)
        #expect(bad.testSettings.smoothness.requestedRateHz == 240)
        #expect(bad.testSettings.encode.frameCount == 60)
        #expect(bad.testSettings.sharpness.widthRange == 20...150)
        #expect(bad.testSettings.sharpness.startingWidthDegrees == 150)

        let absent = try Catalogue.decode(CatalogueFile.edited { $0["testSettings"] = nil })
        #expect(absent.testSettings == TestSettings())
    }

    @Test func idsAreUnique() {
        #expect(Set(catalogue.routes.map(\.id)).count == catalogue.routes.count)
        #expect(Set(catalogue.purchases.map(\.id)).count == catalogue.purchases.count)
        #expect(Set(catalogue.ladder.map(\.id)).count == catalogue.ladder.count)
    }

    @Test func everyLinkFailureHasPlainWords() {
        for failure in LinkFailure.allCases {
            #expect(catalogue.wording.linkFailures[failure.rawValue] != nil, "\(failure)")
        }
    }

    @Test func unknownLinkFailureFallsBackToPlainWords() throws {
        let data = try CatalogueFile.edited { object in
            var wording = object["wording"] as? [String: Any] ?? [:]
            wording["linkFailures"] = [String: String]()
            object["wording"] = wording
        }
        let catalogue = try Catalogue.decode(data)
        #expect(LinkFailure.wrongCode.message(in: catalogue) == catalogue.wording.linkFailureFallback)
    }

    @Test func noMainMessageUsesJargon() {
        // HEVC, Mbps figures and the like belong in details, never in a title.
        let titles = catalogue.notes.map(\.title) + catalogue.routes.map(\.title) + catalogue.ladder.map(\.title)
        for title in titles {
            #expect(title.range(of: #"HEVC|H\.264|Mbps|Throughput|fidelity"#, options: .regularExpression) == nil, "\(title)")
        }
    }

    @Test func notesOnlyUseOnePlaceholder() {
        for note in catalogue.notes {
            let text = [note.title, note.explanation, note.detail ?? ""].joined(separator: " ")
            let placeholders = text.matches(of: /\{[^}]*\}/).map { String($0.output) }
            #expect(placeholders.allSatisfy { $0 == "{value}" }, "\(note.id)")
        }
    }

    // MARK: Identifier tables

    @Test func headsetIdentifiersMapToModels() {
        #expect(catalogue.headsetModel(forIdentifier: "RealityDevice14,1") == .m2)
        #expect(catalogue.headsetModel(forIdentifier: "RealityDevice17,1") == .m5)
        #expect(catalogue.headsetModel(forIdentifier: "RealityDevice99,9") == .unknown)
        #expect(catalogue.headsetModel(forIdentifier: "") == .unknown)
    }

    @Test func unknownHeadsetGetsAPlainName() {
        let unknown = sampleHeadset(model: .unknown, identifier: "RealityDevice99,9")
        #expect(catalogue.headsetName(for: unknown) == "a Vision Pro this app doesn't know yet")
        #expect(catalogue.headsetName(for: sampleHeadset()) == "Vision Pro (M5)")
        #expect(catalogue.headsetTitle(for: unknown) == "A Vision Pro this app doesn't know yet")
        #expect(catalogue.headsetTitle(for: sampleHeadset()) == "Vision Pro (M5)")
    }

    @Test func simulatorIsNamedAsOne() throws {
        // The simulator reports its processor as its model, so that can't be looked up.
        let simulator = sampleHeadset(model: .simulator, identifier: "arm64")
        #expect(catalogue.headsetName(for: simulator) == "Vision Pro simulator")

        let older = try Catalogue.decode(CatalogueFile.edited { object in
            var wording = object["wording"] as? [String: Any] ?? [:]
            wording["simulatorHeadset"] = nil
            object["wording"] = wording
        })
        #expect(older.headsetName(for: simulator) == "Vision Pro simulator")
    }

    @Test func aNewHeadsetNeedsOnlyACatalogueChange() throws {
        let data = try CatalogueFile.edited { object in
            var headsets = object["headsets"] as? [[String: Any]] ?? []
            headsets.append(["identifier": "RealityDevice20,1", "model": "m5", "name": "Vision Pro (new)"])
            headsets.append(["identifier": "RealityDevice21,1", "model": "m9", "name": "Vision Pro (future)"])
            object["headsets"] = headsets
        }
        let edited = try Catalogue.decode(data)
        #expect(edited.headsetModel(forIdentifier: "RealityDevice20,1") == .m5)
        #expect(edited.headsetModel(forIdentifier: "RealityDevice21,1") == .unknown)
    }

    @Test func macNames() {
        #expect(catalogue.macName(forIdentifier: "Mac16,13") == "MacBook Air (15-inch, M4)")
        #expect(catalogue.macName(forIdentifier: "Mac99,1") == "Mac99,1")
    }

    /// Plainly "Mac" on the picture, not "Your Mac" (decided 19 Nov 2026).
    @Test func aMacWithNoNameIsPlainlyMac() {
        #expect(catalogue.macTitle(forIdentifier: "Mac16,13") == "MacBook Air (15-inch, M4)")
        #expect(catalogue.macTitle(forIdentifier: "Mac99,1") == "Mac")
    }

    @Test func purchasesShowTheirEvidence() throws {
        #expect(catalogue.purchases.first { $0.id == "capture-card" }?.evidence == .reported)
        #expect(catalogue.purchases.first { $0.id == "developer-strap" }?.evidence == .reported)
        let card = try #require(catalogue.purchases.first { $0.id == "capture-card" })
        #expect(card.reason.contains("Xbox"))
        #expect(card.unlocks.allSatisfy { $0.contains("Not tested yet") })
    }

    @Test func evidenceSourcesAreFilledIn() {
        for route in catalogue.routes where route.kind != .planned {
            #expect(!route.sourcesOfClaim.isEmpty, "\(route.id)")
        }
    }

    @Test func macVirtualDisplayIsGuessedFromTheDisplayName() throws {
        #expect(catalogue.isMacVirtualDisplay("Apple Vision Pro"))
        // How a 6720×2880 virtual display, AirPlay and virtual, named itself on macOS 27.0.1.
        #expect(catalogue.isMacVirtualDisplay("Sidecar Display (AirPlay)"))
        #expect(!catalogue.isMacVirtualDisplay("Built-in Retina Display"))
        #expect(!catalogue.isMacVirtualDisplay("LG Television"))

        // A file with no list keeps the first guess, and a new list needs no release.
        let withoutList = try Catalogue.decode(CatalogueFile.edited { $0["macVirtualDisplayNames"] = nil })
        #expect(withoutList.isMacVirtualDisplay("Apple Vision Pro"))
        let changed = try Catalogue.decode(CatalogueFile.edited { $0["macVirtualDisplayNames"] = ["Headset"] })
        #expect(changed.isMacVirtualDisplay("Headset Display"))
        #expect(!changed.isMacVirtualDisplay("Apple Vision Pro"))
    }

    @Test func personalDevicesAndWebcamsAreNotCaptureCards() {
        #expect(catalogue.isCaptureCard(sampleCard))
        #expect(!catalogue.isCaptureCard(CaptureDeviceFact(name: "An iPhone", modelID: "iPhone15,2")))
        #expect(!catalogue.isCaptureCard(CaptureDeviceFact(name: "Flagged", modelID: "x", isPersonalDevice: true)))
        #expect(!catalogue.isCaptureCard(CaptureDeviceFact(name: "Studio Display Camera", modelID: "x")))
        #expect(!catalogue.isPossibleCaptureCard(CaptureDeviceFact(name: "Studio Display Camera", modelID: "x")))
        #expect(!catalogue.isPossibleCaptureCard(CaptureDeviceFact(name: "An iPhone", modelID: "iPhone15,2")))
        #expect(!catalogue.isCaptureCard(CaptureDeviceFact(name: "Unknown Box", modelID: "x")), "Only a known card counts")
        #expect(catalogue.isPossibleCaptureCard(CaptureDeviceFact(name: "Unknown Box", modelID: "x")))
        #expect(catalogue.isPersonalModelID("iPad14,3"))
        #expect(!catalogue.isPersonalModelID("UVC Camera"))
    }

    @Test func knownCardIsFoundByName() {
        #expect(catalogue.knownCard(for: sampleCard)?.id == "elgato-4k-x")
        #expect(catalogue.knownCard(for: CaptureDeviceFact(name: "Some Other Card", modelID: "x")) == nil)
    }
}
