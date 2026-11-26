// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct HomePictureTests {
    let catalogue = Catalogue.builtIn

    private var facts: SetupFacts {
        SetupFacts(mac: sampleMac(ethernet: [EthernetFact(name: "en5", linkSpeedMbps: 2500)]), headset: sampleHeadset(), answers: PersonAnswers(judgesByOwnHardware: true))
    }

    private func network(_ worst: Double) -> NetworkTestResult {
        NetworkTestResult(averageMbps: worst * 1.3, worstSecondMbps: worst, medianRoundTripMs: 12, jitterMs: 20, durationSeconds: 10)
    }

    private func path(_ id: String, _ target: PlayTarget, findings: TestFindings = TestFindings()) throws -> WayPath {
        let rung = try #require(catalogue.tiers(for: target).first { $0.id == id })
        let picture = try #require(makeTierDiagram(rung, facts: facts, findings: findings, catalogue: catalogue))
        return try #require(wayPath(picture))
    }

    @Test func everyTierFitsTheOnePicture() throws {
        for target in PlayTarget.allCases {
            for rung in catalogue.tiers(for: target) {
                let picture = try #require(makeTierDiagram(rung, facts: facts, findings: TestFindings(), catalogue: catalogue))
                let path = try #require(wayPath(picture), "\(rung.id)")
                #expect(path.legs.last?.to == .headset, "\(rung.id) ends at the headset")
                #expect(path.legs.map(\.number) == Array(1...path.legs.count))
            }
        }
    }

    @Test func geForceNowComesInThroughTheRouterAndLeavesTheMacOut() throws {
        let gfn = try path("gfn-4k90", .geforceNow, findings: TestFindings(network: network(195)))
        #expect(gfn.devices.map(\.spot) == [.source, .router, .headset])
        #expect(gfn.legs.map(\.from) == [.source, .router])
        #expect(gfn.legs.map(\.to) == [.router, .headset])
        #expect(gfn.joins(.headset, .router))
        #expect(!gfn.joins(.mac, .router))
        #expect(!gfn.joins(.mac, .headset))
        #expect(gfn.device(at: .mac) == nil)
        #expect(gfn.device(at: .headset)?.node.app == "Safari")
        #expect(gfn.legs[1].link.state == .good)
    }

    @Test func aCaptureCardSitsBetweenTheConsoleAndTheMac() throws {
        let capture = try path("capture-mac", .ps5)
        #expect(capture.devices.map(\.spot) == [.source, .captureCard, .mac, .headset])
        #expect(!capture.joins(.router, .headset))
        let direct = try path("capture-headset", .ps5)
        #expect(direct.joins(.captureCard, .headset))
        #expect(direct.device(at: .mac) == nil)
    }

    @Test func macGamesUseOnlyTheLineStraightAcross() throws {
        let cable = try path("mac-cable", .macGames)
        #expect(cable.devices.map(\.spot) == [.mac, .headset])
        #expect(cable.joins(.mac, .headset))
        #expect(cable.legs.count == 1)
    }

    @Test func twoDevicesForOneSpotCanNotBeDrawn() {
        let picture = DiagramPicture(
            nodes: [
                .init(id: 0, kind: .cloud, name: "NVIDIA", app: nil),
                .init(id: 1, kind: .ps5, name: "PS5", app: nil),
                .init(id: 2, kind: .headset, name: "Vision Pro", app: nil),
            ],
            links: [
                .init(id: 0, title: "A", detail: "", state: .unknown),
                .init(id: 1, title: "B", detail: "", state: .unknown),
            ]
        )
        #expect(wayPath(picture) == nil)
    }

    @Test func aWayIsDrawnForYourTierWhenItIsYours() {
        let fast = TestFindings(network: network(195))
        #expect(wayTier(route: "geforce-now", target: .geforceNow, facts: facts, findings: fast, catalogue: catalogue)?.id == "gfn-4k90")
        let medium = TestFindings(network: network(30))
        #expect(wayTier(route: "geforce-now", target: .geforceNow, facts: facts, findings: medium, catalogue: catalogue)?.id == "gfn-1080p")
        // Untested, it's the first tier that uses it.
        #expect(wayTier(route: "geforce-now", target: .geforceNow, facts: facts, findings: TestFindings(), catalogue: catalogue)?.id == "gfn-720p")
        #expect(wayTier(route: "ps5-vision-captain", target: .ps5, facts: facts, findings: TestFindings(), catalogue: catalogue)?.id == "remote-play-headset")
        #expect(wayTier(route: "no-such-way", target: .ps5, facts: facts, findings: TestFindings(), catalogue: catalogue) == nil)
    }

    // MARK: Only what's used

    @Test func everyWayMakesOneLineEndingAtTheVisionPro() throws {
        for target in PlayTarget.allCases {
            for rung in catalogue.tiers(for: target) {
                let picture = try #require(makeTierDiagram(rung, facts: facts, findings: TestFindings(), catalogue: catalogue))
                let path = try #require(wayPath(picture), "\(rung.id)")
                for multiplayer in [false, true] {
                    let simple = simplePicture(path, target: target, multiplayer: multiplayer, controller: .headset)
                    #expect(simple.row.last == .headset, "\(rung.id)")
                    // Every piece shows once: in the line, under it, or dimmed underneath.
                    let pieces = simple.row + simple.others + (simple.controllerUnder == nil ? [] : [.controller])
                    #expect(Set(pieces) == Set(PicturePiece.allCases), "\(rung.id)")
                    #expect(pieces.count == PicturePiece.allCases.count, "\(rung.id)")
                }
            }
        }
    }

    @Test func geForceNowsLineGoesThroughTheInternet() throws {
        let gfn = try path("gfn-4k90", .geforceNow, findings: TestFindings(network: network(195)))
        let simple = simplePicture(gfn, target: .geforceNow, multiplayer: false, controller: .headset)
        #expect(simple.row == [.geforceNow, .internet, .router, .headset])
        #expect(simple.controllerUnder == .headset)
        #expect(simple.others == [.ps5, .xbox, .multiplayer, .card, .mac])
    }

    @Test func aCaptureCardThroughTheMacLinesUpFromTheConsole() throws {
        let capture = try path("xbox-capture-mac", .xbox)
        let simple = simplePicture(capture, target: .xbox, multiplayer: false, controller: .console)
        #expect(simple.row == [.xbox, .card, .mac, .headset])
        #expect(simple.controllerUnder == .xbox)
        #expect(simple.others == [.ps5, .geforceNow, .multiplayer, .internet, .router])
    }

    @Test func multiplayerMacGamesStartFromTheOtherPlayers() throws {
        let mac = try path("mac-wifi", .macGames)
        #expect(simplePicture(mac, target: .macGames, multiplayer: false, controller: .mac).row == [.mac, .headset])
        let multiplayer = simplePicture(mac, target: .macGames, multiplayer: true, controller: .mac)
        #expect(multiplayer.row == [.multiplayer, .internet, .router, .mac, .headset])
        #expect(multiplayer.controllerUnder == .mac)
    }

    @Test func aControllerWithNowhereInTheLineIsDimmedWithTheRest() throws {
        let remote = try path("xbox-remote-play", .xbox)
        let simple = simplePicture(remote, target: .xbox, multiplayer: false, controller: nil)
        #expect(simple.controllerUnder == nil)
        #expect(simple.others.last == .controller)
    }

    /// Multiplayer on a console: the other players, the internet and the router
    /// come before the PS5, as before the Mac for Mac games (18 Nov 2026).
    @Test func multiplayerOnAPS5ComesBeforeTheConsole() throws {
        var answers = PersonAnswers(wants: [.ps5])
        answers.ownsPS5 = true
        answers.ownsMac = true
        answers.ownsHeadset = true
        var headset = sampleHeadset()
        headset.captureDevices = [sampleCard]
        var results = TestResults()
        results.network = networkResult(worst: 120)
        let facts = SetupFacts(mac: sampleMac(), headset: headset, answers: answers, testResults: results)
        let findings = TestFindings(network: results.network, virtualDisplayShowing: false)
        let catalogue = Catalogue.builtIn
        let focus = platformFocus(for: .ps5, facts: facts, findings: findings, headsetApp: .connected, catalogue: catalogue)
        let route = try #require(focus.routeID.flatMap(catalogue.route))
        let rung = try #require(wayTier(route: route.id, target: .ps5, facts: facts, findings: findings, catalogue: catalogue))
        let picture = try #require(makeWayDiagram(route, on: rung, facts: facts, findings: findings, catalogue: catalogue, testedOn: nil))
        let path = try #require(wayPath(picture))
        #expect(simplePicture(path, target: .ps5, multiplayer: true, controller: .console).row == [.multiplayer, .internet, .router, .ps5, .card, .headset])
        #expect(simplePicture(path, target: .ps5, multiplayer: false, controller: .console).row == [.ps5, .card, .headset])
        // Its part, under the multiplayer heading, is the PS5's.
        let online = try #require(focus.parts.first { $0.key == .part(.device(.router)) })
        #expect(online.isOptional)
        #expect(online.title == "PS5's internet connection")
    }
}
