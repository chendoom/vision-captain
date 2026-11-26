// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CryptoKit
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct FramingTests {
    private func header(_ length: UInt32) -> Data {
        withUnsafeBytes(of: length.bigEndian) { Data($0) }
    }

    @Test func protocolVersionIsSet() {
        #expect(protocolVersion == 1)
    }

    @Test func lengthIsBigEndian() throws {
        let frame = try LinkFraming.frame(Data([1, 2, 3]))
        #expect(frame == Data([0, 0, 0, 3, 1, 2, 3]))
    }

    @Test func wholeFrameComesBack() throws {
        var decoder = FrameDecoder()
        #expect(try decoder.feed(LinkFraming.frame(Data("hello".utf8))) == [Data("hello".utf8)])
    }

    @Test func splitFramesAreReassembled() throws {
        let frame = try LinkFraming.frame(Data("hello".utf8))
        var decoder = FrameDecoder()
        var frames: [Data] = []
        for byte in frame {
            frames += try decoder.feed(Data([byte]))
        }
        #expect(frames == [Data("hello".utf8)])
    }

    @Test func severalFramesInOneRead() throws {
        var joined = try LinkFraming.frame(Data("one".utf8))
        joined += try LinkFraming.frame(Data("two".utf8))
        joined += try LinkFraming.frame(Data("th".utf8)).prefix(5)
        var decoder = FrameDecoder()
        #expect(try decoder.feed(joined) == [Data("one".utf8), Data("two".utf8)])
        #expect(try decoder.feed(Data("h".utf8)) == [Data("th".utf8)])
    }

    @Test func emptyFrameIsAllowed() throws {
        var decoder = FrameDecoder()
        #expect(try decoder.feed(header(0)) == [Data()])
    }

    @Test func exactlyTheLimitIsAccepted() throws {
        let payload = Data(count: LinkFraming.maximumMessageBytes)
        var decoder = FrameDecoder()
        #expect(try decoder.feed(LinkFraming.frame(payload)) == [payload])
    }

    @Test func limitIsEightMegabytes() {
        #expect(LinkFraming.maximumMessageBytes == 8 * 1024 * 1024)
    }

    @Test func oneByteOverTheLimitIsRejectedOnSend() {
        let oversized = Data(count: LinkFraming.maximumMessageBytes + 1)
        #expect(throws: LinkFraming.FrameError.tooLarge) {
            _ = try LinkFraming.frame(oversized)
        }
    }

    @Test func oversizedHeaderIsRejectedBeforeAnyBodyArrives() {
        var decoder = FrameDecoder()
        #expect(throws: LinkFraming.FrameError.tooLarge) {
            _ = try decoder.feed(header(UInt32(LinkFraming.maximumMessageBytes) + 1))
        }
    }

    @Test func largestPossibleHeaderIsRejected() {
        var decoder = FrameDecoder()
        #expect(throws: LinkFraming.FrameError.tooLarge) {
            _ = try decoder.feed(header(.max))
        }
    }

    @Test func everyMessageSurvivesARoundTrip() throws {
        let facts = SetupFacts(mac: sampleMac(captureDevices: [sampleCard]), headset: sampleHeadset())
        let result = networkResult(worst: 90)
        let messages: [LinkMessage] = [
            .hello(protocolVersion: 1, role: .headset, facts: facts),
            .pairingKey(Data(repeating: 7, count: 32)),
            .factsUpdate(facts),
            .ping(9),
            .pong(9),
            .runNetworkTest(NetworkTestRequest(plan: .standard)),
            .networkTestResult(result),
            .testResult(TestResults(network: result)),
        ]
        for message in messages {
            var decoder = FrameDecoder()
            let frames = try decoder.feed(LinkFraming.frame(message))
            #expect(frames.count == 1)
            #expect(LinkFraming.message(from: frames[0]) == message)
        }
    }

    @Test func aHelloWithFactsThisBuildCanNotReadStillGivesItsVersion() throws {
        let payload = Data(#"{"hello":{"protocolVersion":2,"role":"headset","facts":{"answers":{"wants":["ps5"]},"testResults":{"somethingNew":1},"unknownShape":true,"mac":{"bad":true}}}}"#.utf8)
        #expect(LinkFraming.message(from: payload) == .hello(protocolVersion: 2, role: .headset, facts: SetupFacts()))
    }

    @Test func unknownValuesInAnswersAreLeftOut() throws {
        let json = #"{"wants":["ps5","nintendoSwitch"],"priority":"vibes","strap":"gen3","ownsPS5":true}"#
        let answers = try JSONDecoder().decode(PersonAnswers.self, from: Data(json.utf8))
        #expect(answers.wants == [.ps5])
        #expect(answers.priority == .picture)
        #expect(answers.strap == .none)
        #expect(answers.ownsPS5)
    }

    @Test func aHelloWithAnUnknownWantDecodesInFull() throws {
        let facts = SetupFacts(answers: PersonAnswers(ownsPS5: true))
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(LinkMessage.hello(protocolVersion: 1, role: .headset, facts: facts))) as? [String: Any])
        var hello = try #require(object["hello"] as? [String: Any])
        var encodedFacts = try #require(hello["facts"] as? [String: Any])
        var answers = try #require(encodedFacts["answers"] as? [String: Any])
        answers["wants"] = ["ps5", "nintendoSwitch"]
        encodedFacts["answers"] = answers
        hello["facts"] = encodedFacts
        object["hello"] = hello

        guard case .hello(_, _, let decoded) = LinkFraming.message(from: try JSONSerialization.data(withJSONObject: object)) else {
            Issue.record("Not a hello")
            return
        }
        #expect(decoded.answers.ownsPS5, "The real facts come through")
        #expect(decoded.answers.wants == [.ps5])
    }

    @Test func oneUnreadableResultLeavesTheOthers() throws {
        let good = #"{"screenWidthDegrees":60,"lowestSameAs4K":1440,"measuredOn":1000}"#
        let unknown = #"{"screenWidthDegrees":60,"lowestSameAs4K":4320,"measuredOn":1000}"#
        let results = try JSONDecoder().decode(TestResults.self, from: Data(#"{"sharpness":\#(unknown)}"#.utf8))
        #expect(results.sharpness == nil)
        #expect(try JSONDecoder().decode(TestResults.self, from: Data(#"{"sharpness":\#(good)}"#.utf8)).sharpness != nil)
    }

    @Test func absurdResultsAreDropped() throws {
        let network = #"{"averageMbps":1e300,"worstSecondMbps":1e300,"medianRoundTripMs":1,"jitterMs":1,"durationSeconds":10,"measuredOn":1000}"#
        let sharpness = #"{"screenWidthDegrees":1e300,"lowestSameAs4K":1440,"measuredOn":1000}"#
        let smoothness = #"{"measuredRateBeforeHz":1e300,"reached120Hz":false,"measuredOn":1000}"#
        let encode = #"{"runs":[{"width":3840,"height":2160,"fps":60,"medianMs":1e300,"p95Ms":1,"framesDropped":0}],"measuredOn":1000}"#
        for json in [#"{"network":\#(network)}"#, #"{"sharpness":\#(sharpness)}"#, #"{"smoothness":\#(smoothness)}"#, #"{"encode":\#(encode)}"#] {
            #expect(try JSONDecoder().decode(TestResults.self, from: Data(json.utf8)) == TestResults(), "\(json)")
        }
        #expect(LinkFraming.message(from: Data(#"{"networkTestResult":{"_0":\#(network)}}"#.utf8)) == nil)
    }

    @Test func anUnknownSmoothnessRatingKeepsTheRates() throws {
        let json = #"{"measuredRateBeforeHz":90,"reached120Hz":false,"personRating":"amazing","measuredOn":1000}"#
        let result = try JSONDecoder().decode(SmoothnessResult.self, from: Data(json.utf8))
        #expect(result.measuredRateBeforeHz == 90)
        #expect(result.personRating == nil)
    }

    @Test func aHugeCaptureFormatIsHeldInRange() throws {
        let json = #"{"width":9000000000000,"height":-4,"maxFPS":1e300,"fourCC":"420v"}"#
        let format = try JSONDecoder().decode(CaptureFormatFact.self, from: Data(json.utf8))
        #expect(format.width == 100_000)
        #expect(format.height == 0)
        #expect(format.maxFPS == 10_000)
    }

    @Test func aMessageFromANewerAppIsSkipped() {
        #expect(LinkFraming.message(from: Data(#"{"somethingNew":{}}"#.utf8)) == nil)
        #expect(LinkFraming.message(from: Data("not json".utf8)) == nil)
    }
}

@Suite struct PairingSecretsTests {
    @Test func theCodeIsSixDigitsFromAllFourValues() {
        let headset = PairingExchange.Share()
        let mac = PairingExchange.Share()
        func code(_ headsetKey: Data, _ headsetNonce: Data, _ macKey: Data, _ macNonce: Data) -> String {
            PairingExchange.code(headsetKey: headsetKey, headsetNonce: headsetNonce, macKey: macKey, macNonce: macNonce)
        }
        let first = code(headset.publicKey, headset.nonce, mac.publicKey, mac.nonce)
        #expect(first.count == 6)
        #expect(first.allSatisfy { $0.isASCII && $0.isNumber })
        #expect(first == code(headset.publicKey, headset.nonce, mac.publicKey, mac.nonce))

        // Changing any one value changes the code, in all but a few of many tries.
        var same = 0
        for _ in 0..<200 {
            let other = PairingExchange.Share()
            if code(other.publicKey, headset.nonce, mac.publicKey, mac.nonce) == first { same += 1 }
            if code(headset.publicKey, other.nonce, mac.publicKey, mac.nonce) == first { same += 1 }
            if code(headset.publicKey, headset.nonce, other.publicKey, mac.nonce) == first { same += 1 }
            if code(headset.publicKey, headset.nonce, mac.publicKey, other.nonce) == first { same += 1 }
        }
        #expect(same <= 1)
    }

    @Test func aKnownCodeStaysTheSame() {
        // Fixed inputs, so a change to how the code is made can't slip in unnoticed:
        // two builds that made it differently would never show the same code.
        let code = PairingExchange.code(
            headsetKey: Data(repeating: 1, count: 32), headsetNonce: Data(repeating: 2, count: 32),
            macKey: Data(repeating: 3, count: 32), macNonce: Data(repeating: 4, count: 32)
        )
        // Worked out separately with Python's hashlib.
        #expect(code == "532496")
    }

    @Test func aCommitmentFitsOnlyWhatWasCommitted() {
        let share = PairingExchange.Share()
        let other = PairingExchange.Share()
        #expect(share.commitment.count == 32)
        #expect(share.commitment == PairingExchange.commitment(publicKey: share.publicKey, nonce: share.nonce))
        #expect(share.commitment != PairingExchange.commitment(publicKey: other.publicKey, nonce: share.nonce))
        #expect(share.commitment != PairingExchange.commitment(publicKey: share.publicKey, nonce: other.nonce))
        #expect(share.nonce != other.nonce)
        #expect(PairingExchange.isWellFormed(publicKey: share.publicKey, nonce: share.nonce))
        #expect(!PairingExchange.isWellFormed(publicKey: share.publicKey.dropLast(), nonce: share.nonce))
    }

    @Test func onlyTheTwoDevicesOfOneExchangeCanOpenTheSealedKey() throws {
        let headset = PairingExchange.Share()
        let mac = PairingExchange.Share()
        let stranger = PairingExchange.Share()
        func key(_ mine: PairingExchange.Share, _ theirs: Data, macKey: Data? = nil) -> SymmetricKey? {
            PairingExchange.sealingKey(
                mine: mine.privateKey, theirs: theirs,
                headsetKey: headset.publicKey, headsetNonce: headset.nonce, macKey: macKey ?? mac.publicKey, macNonce: mac.nonce
            )
        }
        let longTerm = PairingSecrets.generateLongTermKey()
        let macsKey = try #require(key(mac, headset.publicKey))
        let headsetsKey = try #require(key(headset, mac.publicKey))
        let strangersKey = try #require(key(stranger, mac.publicKey))
        let otherExchange = try #require(key(headset, mac.publicKey, macKey: stranger.publicKey))
        let sealed = try #require(PairingExchange.seal(longTerm, with: macsKey))
        #expect(sealed != longTerm)
        #expect(PairingExchange.open(sealed, with: headsetsKey) == longTerm)
        // Someone who saw every message, with a key of their own.
        #expect(PairingExchange.open(sealed, with: strangersKey) == nil)
        // The right two keys, in an exchange that showed a different code.
        #expect(PairingExchange.open(sealed, with: otherExchange) == nil)
        #expect(PairingExchange.open(Data(sealed.dropLast()), with: headsetsKey) == nil)
        // A public key that gives a known secret is refused.
        #expect(key(headset, Data(repeating: 0, count: 32)) == nil)
    }

    @Test func thePairingConnectionsKeyIsTheSameEverywhere() {
        #expect(PairingSecrets.pairingTransportKey.count == 32)
        #expect(PairingSecrets.pairingTransportKey == PairingSecrets.pairingTransportKey)
    }

    @Test func longTermKeysAreRandomAnd32Bytes() {
        let first = PairingSecrets.generateLongTermKey()
        #expect(first.count == 32)
        #expect(first != PairingSecrets.generateLongTermKey())
    }

    @Test func keyIDRevealsNothingObvious() {
        let key = Data(repeating: 1, count: 32)
        let id = PairingSecrets.keyID(for: key)
        #expect(id.count == 16)
        #expect(id == PairingSecrets.keyID(for: key))
        #expect(id != PairingSecrets.keyID(for: Data(repeating: 2, count: 32)))
    }

    @Test func secretsAreLeftOutOfPrintedValues() {
        let window = PairingWindow(code: "123456", expiresAt: Date())
        #expect(!String(describing: window).contains("123456"))
        let key = StoredPairingKey(id: "abc", key: Data(repeating: 0x41, count: 32))
        #expect(!String(describing: key).contains("41"))
    }

    @Test func inMemoryStoreRoundTrips() throws {
        let store = InMemoryKeyStore()
        #expect(try store.allKeys().isEmpty)
        try store.save(StoredPairingKey(id: "a", key: Data([1])))
        try store.save(StoredPairingKey(id: "a", key: Data([2])))
        #expect(try store.allKeys() == [StoredPairingKey(id: "a", key: Data([2]))])
        try store.deleteKey(id: "a")
        #expect(try store.allKeys().isEmpty)
    }
}
