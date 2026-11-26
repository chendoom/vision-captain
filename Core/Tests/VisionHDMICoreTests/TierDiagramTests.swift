// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct TierDiagramTests {
    let catalogue = Catalogue.builtIn

    private func network(_ worst: Double) -> NetworkTestResult {
        NetworkTestResult(averageMbps: worst * 1.3, worstSecondMbps: worst, medianRoundTripMs: 12, jitterMs: 20, durationSeconds: 10)
    }

    private func rung(_ id: String, _ target: PlayTarget) throws -> LadderRung {
        try #require(catalogue.tiers(for: target).first { $0.id == id })
    }

    private var facts: SetupFacts {
        facts()
    }

    /// Judged by your own hardware with no strap, Wi-Fi is judged by its speed alone.
    private func facts(strap: StrapKind = .none, byOwnHardware: Bool = true) -> SetupFacts {
        SetupFacts(mac: sampleMac(ethernet: [EthernetFact(name: "en5", linkSpeedMbps: 2500)]), headset: sampleHeadset(), answers: PersonAnswers(strap: strap, judgesByOwnHardware: byOwnHardware))
    }

    @Test func everyTierHasADiagram() {
        for target in PlayTarget.allCases {
            for rung in catalogue.tiers(for: target) {
                #expect(rung.diagram != nil, "\(rung.id)")
                #expect(rung.diagram?.nodes.last?.kind == .headset, "\(rung.id) ends at the headset")
            }
        }
    }

    @Test func remotePlayWiFiIsJudgedAgainstWhatItNeeds() throws {
        let picture = try #require(makeTierDiagram(rung("remote-play-headset", .ps5), facts: facts, findings: TestFindings(network: network(36.3)), catalogue: catalogue))
        #expect(picture.nodes.map(\.kind) == [.ps5, .router, .headset])
        #expect(picture.links.map(\.state) == [.unknown, .good])
        #expect(picture.links[1].detail.contains("36.3"))
        #expect(picture.links[1].detail.contains("15"))
    }

    @Test func theSameWiFiFallsShortOfAHigherTier() throws {
        let fourK = try #require(makeTierDiagram(rung("gfn-4k90", .geforceNow), facts: facts, findings: TestFindings(network: network(36.3)), catalogue: catalogue))
        #expect(fourK.links.last?.state == .couldBeBetter)
        #expect(fourK.links.last?.detail.contains("55") == true)
        let tenEighty = try #require(makeTierDiagram(rung("gfn-1080p", .geforceNow), facts: facts, findings: TestFindings(network: network(36.3)), catalogue: catalogue))
        #expect(tenEighty.links.last?.state == .good)
    }

    @Test func withAStrapFastWiFiIsACompromiseWithTheCableAsItsFix() throws {
        // A cable beats Wi-Fi even when Wi-Fi is fast enough, and a strap can take one.
        let picture = try #require(makeTierDiagram(rung("gfn-1080p", .geforceNow), facts: facts(strap: .gen2), findings: TestFindings(network: network(36.3)), catalogue: catalogue))
        let wifi = try #require(picture.links.last)
        #expect(wifi.state == .couldBeBetter)
        #expect(wifi.fix == catalogue.text(.fixHeadsetCable))
        #expect(wifi.warning == catalogue.text(.linkWifiCable))
        #expect(wifi.detail.contains("36.3"))
    }

    @Test func withAStrapSlowWiFiHasTheCableAsItsFix() throws {
        let picture = try #require(makeTierDiagram(rung("gfn-4k90", .geforceNow), facts: facts(strap: .gen2), findings: TestFindings(network: network(36.3)), catalogue: catalogue))
        #expect(picture.links.last?.state == .couldBeBetter)
        #expect(picture.links.last?.fix == catalogue.text(.fixHeadsetCable))
    }

    @Test func withoutAStrapFastWiFiIsYellowUnlessJudgedByYourOwnHardware() throws {
        // Green is as good as it gets for anyone: a cable would be, but it takes a strap.
        let anyone = try #require(makeTierDiagram(rung("gfn-1080p", .geforceNow), facts: facts(byOwnHardware: false), findings: TestFindings(network: network(36.3)), catalogue: catalogue))
        #expect(anyone.links.last?.state == .couldBeBetter)
        #expect(anyone.links.last?.fix == nil)
        #expect(anyone.links.last?.detail.contains(catalogue.text(.linkWifiCableNeedsStrap)) == true)
        // With your own hardware, fast enough Wi-Fi is the best you can do.
        let yours = try #require(makeTierDiagram(rung("gfn-1080p", .geforceNow), facts: facts(byOwnHardware: true), findings: TestFindings(network: network(36.3)), catalogue: catalogue))
        #expect(yours.links.last?.state == .good)
        #expect(yours.links.last?.fix == nil)
    }

    @Test func untestedWiFiIsGrey() throws {
        let picture = try #require(makeTierDiagram(rung("remote-play-headset", .ps5), facts: facts, findings: TestFindings(), catalogue: catalogue))
        #expect(picture.links.last?.state == .unknown)
    }

    @Test func captureTiersSayWhatsStillNeeded() throws {
        let picture = try #require(makeTierDiagram(rung("capture-mac", .ps5), facts: facts, findings: TestFindings(), catalogue: catalogue))
        #expect(picture.nodes.map(\.kind) == [.ps5, .captureCard, .mac, .headset])
        #expect(picture.links[0].detail.contains("capture card"))
        #expect(picture.links[0].state == .needsBuying)
        #expect(picture.links[1].state == .needsBuying)
        #expect(picture.links[2].state == .couldBeBetter, "Mac Virtual Display isn't showing")
    }

    @Test func aDetectedCardShowsItsUSBSpeed() throws {
        var withCard = facts
        var card = sampleCard
        card.usbSpeedMbps = 480
        withCard.mac?.captureDevices = [card]
        let picture = try #require(makeTierDiagram(rung("capture-mac", .ps5), facts: withCard, findings: TestFindings(virtualDisplayShowing: true), catalogue: catalogue))
        #expect(picture.links[1].state == .couldBeBetter)
        #expect(picture.links[1].detail.contains("480 Mbps"))
        #expect(picture.links[2].state == .good)
        #expect(picture.nodes[1].name == "Elgato 4K X")
    }

    @Test func anOwnedStrapMustBePluggedIntoThisMac() throws {
        var owned = facts
        owned.answers.strap = .gen2
        let picture = try #require(makeTierDiagram(rung("mac-cable", .macGames), facts: owned, findings: TestFindings(), catalogue: catalogue))
        #expect(picture.links == [picture.links[0]])
        // Said to be owned isn't on the cable: it says to plug it in.
        #expect(picture.links[0].state == .couldBeBetter)
        #expect(picture.links[0].fix == catalogue.text(.fixStrapPlugIn))
        var plugged = owned
        plugged.mac?.usbDevices = [UsbDeviceFact(productName: "Vision Pro", vendorID: 1452, productID: 4785, speedMbps: 20_000)]
        let pluggedIn = try #require(makeTierDiagram(rung("mac-cable", .macGames), facts: plugged, findings: TestFindings(), catalogue: catalogue))
        #expect(pluggedIn.links[0].state == .good)
        let without = try #require(makeTierDiagram(rung("mac-cable", .macGames), facts: facts, findings: TestFindings(), catalogue: catalogue))
        #expect(without.links[0].state == .needsBuying)
    }

    @Test func noLinkLeavesAPlaceholder() throws {
        for target in PlayTarget.allCases {
            for rung in catalogue.tiers(for: target) {
                for findings in [TestFindings(), TestFindings(network: network(36.3), virtualDisplayShowing: true)] {
                    let picture = try #require(makeTierDiagram(rung, facts: facts, findings: findings, catalogue: catalogue))
                    for link in picture.links {
                        #expect(!link.title.contains("{") && !link.detail.contains("{"), "\(rung.id): \(link.detail)")
                    }
                }
            }
        }
    }

    @Test func aDiagramFromTheFutureOnlyLosesTheDiagram() throws {
        let edited = try Catalogue.decode(CatalogueFile.edited { object in
            var tiers = object["tiers"] as? [String: Any] ?? [:]
            var xbox = tiers["xbox"] as? [[String: Any]] ?? []
            xbox[0]["diagram"] = ["nodes": [["kind": "teleporter"], ["kind": "headset"]], "links": ["beam"]]
            tiers["xbox"] = xbox
            object["tiers"] = tiers
        })
        let tiers = edited.tiers(for: .xbox)
        #expect(tiers.count == catalogue.tiers(for: .xbox).count)
        #expect(tiers[0].diagram == nil)
    }
}
