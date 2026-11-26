// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct ChangeLogTests {
    let catalogue = Catalogue.builtIn
    let start = Date(timeIntervalSince1970: 1_793_000_000)

    private func facts(wants: Set<PlayTarget> = [.ps5, .macGames], strapMbps: Int? = nil, virtualDisplay: Bool = true, network: NetworkTestResult? = nil, cards: [CaptureDeviceFact] = [], ethernet: Bool = false) -> SetupFacts {
        var mac = sampleMac(ethernet: ethernet ? [EthernetFact(name: "en7", linkSpeedMbps: 2500)] : [], captureDevices: cards, virtualDisplay: virtualDisplay)
        if let strapMbps {
            mac.usbDevices = [UsbDeviceFact(productName: "Vision Pro", vendorID: 1452, productID: 4785, speedMbps: strapMbps)]
        }
        return SetupFacts(mac: mac, headset: sampleHeadset(), answers: PersonAnswers(wants: wants), testResults: TestResults(network: network))
    }

    private func snapshot(_ facts: SetupFacts) -> SetupSnapshot {
        let findings = TestFindings(network: facts.testResults.network, virtualDisplayShowing: facts.mac?.visionVirtualDisplayActive ?? false)
        return makeSnapshot(facts: facts, findings: findings, catalogue: catalogue, testedOn: nil)
    }

    private func change(_ old: SetupFacts, _ new: SetupFacts) -> SetupChange? {
        describeChange(from: snapshot(old), to: snapshot(new), date: start, catalogue: catalogue)
    }

    // MARK: Words and parts

    @Test func pluggingInTheStrapSaysSoAndMovesMacGamesUp() throws {
        let change = try #require(change(facts(), facts(strapMbps: 480)))
        #expect(change.words.hasPrefix(catalogue.text(.chgStrapIn)))
        #expect(change.parts.contains(.macHeadset))
        let move = try #require(change.moves.first { $0.target == .macGames })
        #expect(move.tierChanged)
        #expect(move.isBetter)
        #expect(moveWords(move, catalogue: catalogue) == "Mac got better")
    }

    @Test func unpluggingItMovesMacGamesDown() throws {
        let change = try #require(change(facts(strapMbps: 480), facts()))
        #expect(change.words.hasPrefix(catalogue.text(.chgStrapOut)))
        let move = try #require(change.moves.first { $0.target == .macGames })
        #expect(!move.isBetter)
    }

    @Test func aFasterCableOnTheStrapIsItsOwnChange() throws {
        let change = try #require(change(facts(strapMbps: 480), facts(strapMbps: 20_000)))
        #expect(change.words.hasPrefix(catalogue.text(.chgStrapLink, value: "").trimmingCharacters(in: .whitespaces)))
        #expect(change.parts == [.macHeadset])
    }

    @Test func aCaptureCardIsNamed() throws {
        let change = try #require(change(facts(), facts(cards: [sampleCard])))
        #expect(change.words.contains(sampleCard.name))
        #expect(change.parts.contains(.captureCard))
    }

    @Test func aNetworkTestSaysItsSlowestSecond() throws {
        let change = try #require(change(facts(), facts(network: networkResult(worst: 46))))
        #expect(change.words.contains(catalogue.text(.chgNetworkTest, value: "46")))
        #expect(change.parts.contains(.routerHeadset))
    }

    @Test func movingTheMacToEthernetNamesTheNewLink() throws {
        let change = try #require(change(facts(), facts(ethernet: true)))
        #expect(change.words.hasPrefix("This Mac is now on "))
        #expect(change.parts.contains(.macRouter))
    }

    @Test func goingGreyIsNeitherBetterNorWorse() throws {
        // A result that no longer counts leaves a platform not known, in the same tier.
        let known = PlatformState(tier: 1, count: 3, mark: .good)
        let grey = PlatformState(tier: 1, count: 3, mark: nil)
        var old = snapshot(facts(network: networkResult(worst: 120)))
        var new = old
        old.platforms["ps5"] = known
        new.platforms["ps5"] = grey
        new.virtualDisplay.toggle()
        let change = try #require(describeChange(from: old, to: new, date: start, catalogue: catalogue))
        #expect(!change.moves.contains { $0.target == .ps5 })
        let back = try #require(describeChange(from: new, to: old, date: start, catalogue: catalogue))
        #expect(!back.moves.contains { $0.target == .ps5 })
    }

    @Test func addingAPlatformIsSaidInWordsWithoutAMove() throws {
        let change = try #require(change(facts(), facts(wants: [.ps5, .xbox, .macGames])))
        #expect(change.words == catalogue.text(.chgAdded, value: "Xbox"))
        #expect(change.parts == [.sources])
        #expect(!change.moves.contains { $0.target == .xbox })
    }

    @Test func macVirtualDisplayMovesOnlyMacGamesMark() throws {
        let change = try #require(change(facts(virtualDisplay: false), facts(virtualDisplay: true)))
        #expect(change.words == catalogue.text(.chgVirtualDisplayOn))
        let move = try #require(change.moves.first { $0.target == .macGames })
        #expect(!move.tierChanged)
        #expect(move.isBetter)
        #expect(moveWords(move, catalogue: catalogue) == "Mac got better")
    }

    @Test func nothingShownChangingIsNoChange() {
        #expect(change(facts(), facts()) == nil)
    }

    @Test func aMoveWithNoCauseSeenSaysTheTiersChanged() throws {
        var old = snapshot(facts())
        old.platforms[PlayTarget.ps5.rawValue] = PlatformState(tier: 2, count: 5, mark: .good)
        let change = try #require(describeChange(from: old, to: snapshot(facts()), date: start, catalogue: catalogue))
        #expect(change.words == catalogue.text(.chgTiers))
        #expect(change.moves.map(\.target) == [.ps5])
    }

    // MARK: The log

    @Test func theFirstSnapshotIsOnlyRemembered() {
        var log = ChangeLog()
        let kept = log.update(with: snapshot(facts()), date: start, catalogue: catalogue)
        #expect(kept)
        #expect(log.entries.isEmpty)
        #expect(log.last == snapshot(facts()))
    }

    @Test func changesAreKeptNewestFirst() throws {
        var log = ChangeLog()
        log.update(with: snapshot(facts()), date: start, catalogue: catalogue)
        let sameAgain = log.update(with: snapshot(facts()), date: start, catalogue: catalogue)
        #expect(!sameAgain)
        log.update(with: snapshot(facts(strapMbps: 480)), date: start.addingTimeInterval(60), catalogue: catalogue)
        log.update(with: snapshot(facts(strapMbps: 480, cards: [sampleCard])), date: start.addingTimeInterval(120), catalogue: catalogue)
        #expect(log.entries.count == 2)
        #expect(try #require(log.latest).parts.contains(.captureCard))
        #expect(log.entries.last?.parts.contains(.macHeadset) == true)
    }

    @Test func theLogKeepsTheNewestThirty() {
        var log = ChangeLog()
        log.update(with: snapshot(facts()), date: start, catalogue: catalogue)
        for index in 0..<40 {
            log.update(with: snapshot(facts(strapMbps: index.isMultiple(of: 2) ? 480 : nil)), date: start.addingTimeInterval(Double(index)), catalogue: catalogue)
        }
        #expect(log.entries.count == ChangeLog.limit)
        #expect(log.latest?.date == start.addingTimeInterval(39))
    }

    @Test func theLogSurvivesSavingAndLoading() throws {
        var log = ChangeLog()
        log.update(with: snapshot(facts()), date: start, catalogue: catalogue)
        log.update(with: snapshot(facts(strapMbps: 480)), date: start.addingTimeInterval(60), catalogue: catalogue)
        let decoded = try JSONDecoder().decode(ChangeLog.self, from: JSONEncoder().encode(log))
        #expect(decoded == log)
    }
}
