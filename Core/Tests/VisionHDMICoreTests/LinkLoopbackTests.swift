// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import os
import Network
import Synchronization
import Testing
@testable import VisionHDMICore

/// Real TLS over loopback, with no Bonjour. Every test uses a key from a pairing
/// and keeps its keys in memory, so the person's Keychain is never touched.
@Suite(.timeLimit(.minutes(1))) struct LinkLoopbackTests {
    private let macFacts = SetupFacts(mac: sampleMac())
    private let headsetFacts = SetupFacts(headset: sampleHeadset())

    private func makeHost(keys: InMemoryKeyStore = InMemoryKeyStore(), options: LinkOptions = LinkOptions(discovery: .fixedPort(0))) -> HostLink {
        HostLink(keyStore: keys, facts: macFacts, options: options)
    }

    private func isConnected(_ state: LinkState) -> Bool {
        if case .connected = state { return true }
        return false
    }

    /// Pairs a new headset, then connects it with the stored key.
    private func pairAndConnect(_ host: HostLink, keys: InMemoryKeyStore = InMemoryKeyStore()) async throws -> HeadsetLink {
        try await host.openPairingWindow()
        let pairingPort = try #require(await host.pairingPort)
        let headset = HeadsetLink(keyStore: keys, facts: headsetFacts)
        try await headset.pair(host: "127.0.0.1", port: pairingPort, codesMatch: bothAgree(host))
        // Each headset has its own key, and the Mac a port for each.
        let keyID = try #require(try keys.allKeys().first?.id)
        #expect(await eventually { await host.pairedPort(forKey: keyID) != nil })
        let port = try #require(await host.pairedPort(forKey: keyID))
        await headset.connect(host: "127.0.0.1", port: port)
        #expect(await eventually { await isConnected(headset.state) })
        return headset
    }

    @Test func startsNotPaired() async {
        let host = makeHost()
        await host.start()
        #expect(await host.state == .notPaired)
        let headset = HeadsetLink(keyStore: InMemoryKeyStore(), facts: headsetFacts)
        await headset.start()
        #expect(await headset.state == .notPaired)
    }

    @Test func pairsThenReconnectsWithTheStoredKey() async throws {
        let macKeys = InMemoryKeyStore()
        let headsetKeys = InMemoryKeyStore()
        let host = makeHost(keys: macKeys)
        await host.start()

        let headset = try await pairAndConnect(host, keys: headsetKeys)

        // Both ended up with the same 32-byte key, and it isn't the pairing connection's public one.
        let macKey = try #require(try macKeys.allKeys().first)
        let headsetKey = try #require(try headsetKeys.allKeys().first)
        #expect(macKey.key == headsetKey.key)
        #expect(macKey.key.count == 32)
        #expect(macKey.key != PairingSecrets.pairingTransportKey)
        #expect(headsetKey.id == PairingSecrets.keyID(for: headsetKey.key))
        #expect(await isConnected(host.state))
        #expect(await host.pairingWindow == nil, "The window closes after one pairing")

        // A drop reconnects by itself, using the stored key.
        await host.dropConnections()
        #expect(await eventually { await !isConnected(headset.state) })
        #expect(await eventually { await isConnected(headset.state) })
        #expect(await eventually { await isConnected(host.state) })

        // So does a new launch, with no code at all.
        await headset.stop()
        #expect(await eventually { await !isConnected(host.state) })
        let port = try #require(await host.pairedPort)
        let relaunched = HeadsetLink(keyStore: headsetKeys, facts: headsetFacts)
        await relaunched.connect(host: "127.0.0.1", port: port)
        #expect(await eventually { await isConnected(relaunched.state) })
        await relaunched.stop()
        await host.stop()
    }

    @Test func aRelaunchedMacStillAcceptsThePairedHeadset() async throws {
        let macKeys = InMemoryKeyStore()
        let headsetKeys = InMemoryKeyStore()
        let first = makeHost(keys: macKeys)
        await first.start()
        let headset = try await pairAndConnect(first, keys: headsetKeys)
        await headset.stop()
        await first.stop()

        let second = makeHost(keys: macKeys)
        await second.start()
        #expect(await second.state == .searching)
        let port = try #require(await second.pairedPort)
        let again = HeadsetLink(keyStore: headsetKeys, facts: headsetFacts)
        await again.connect(host: "127.0.0.1", port: port)
        #expect(await eventually { await isConnected(again.state) })
        await again.stop()
        await second.stop()
    }

    @Test func factsAreExchangedInHello() async throws {
        let host = makeHost()
        await host.start()
        let received = Task { () -> SetupFacts? in
            for await event in host.events {
                if case .peerFactsChanged(_, let facts) = event { return facts }
            }
            return nil
        }
        let headset = try await pairAndConnect(host)
        let facts = await received.value
        #expect(facts?.headset == sampleHeadset())

        let peer = try #require(await host.connectedPeers.first)
        #expect(peer.role == .headset)
        #expect(peer.name == "RealityDevice17,1")
        if case .connected(let macPeer) = await headset.state {
            #expect(macPeer.role == .mac)
            #expect(macPeer.name == "MacBook Air (15-inch, M4)")
        }
        await headset.stop()
        await host.stop()
    }

    @Test func factsUpdatesAndResultsReachThePeer() async throws {
        let host = makeHost()
        await host.start()
        let headset = try await pairAndConnect(host)

        let seen = Task { () -> (SetupFacts?, TestResults?) in
            var facts: SetupFacts?
            var results: TestResults?
            for await event in host.events {
                switch event {
                case .peerFactsChanged(_, let update) where update.answers.ownsPS5: facts = update
                case .testResultsReceived(let update): results = update
                default: break
                }
                if facts != nil, results != nil { break }
            }
            return (facts, results)
        }

        var update = headsetFacts
        update.answers.ownsPS5 = true
        await headset.updateFacts(update)
        let sharpness = SharpnessResult(screenWidthDegrees: 70, lowestSameAs4K: .p1440)
        await headset.sendTestResults(TestResults(sharpness: sharpness))

        let (facts, results) = await seen.value
        #expect(facts?.answers.ownsPS5 == true)
        #expect(results?.sharpness == sharpness)
        await headset.stop()
        await host.stop()
    }

    @Test func theMacCanAskTheHeadsetToShowATest() async throws {
        let host = makeHost()
        await host.start()
        let headset = try await pairAndConnect(host)

        let seen = Task { () -> [HeadsetRequest] in
            var requests: [HeadsetRequest] = []
            for await event in headset.events {
                if case .headsetRequestChanged(let request) = event { requests.append(request) }
                if requests.count == 2 { break }
            }
            return requests
        }
        await host.setHeadsetRequest(.sharpnessTest)
        // The same request twice sends nothing more.
        await host.setHeadsetRequest(.sharpnessTest)
        await host.setHeadsetRequest(.none)

        #expect(await seen.value == [.sharpnessTest, .none])
        await headset.stop()
        await host.stop()
    }

    /// The capture card's sound, relayed by the Mac because visionOS gives apps
    /// none from a card on the strap (18 Nov 2026).
    @Test func theHeadsetHearsTheSoundTheMacSends() async throws {
        let host = makeHost()
        await host.start()
        let chunk = Data((0..<1920).map { UInt8(truncatingIfNeeded: $0) })
        let ended = AsyncStream<Void>.makeStream()
        await host.setSoundStreamHandler { sender in
            sender.onEnd { ended.continuation.yield() }
            for _ in 0..<3 { sender.send(chunk) }
        }
        let headset = try await pairAndConnect(host)

        let received = AsyncStream<Data>.makeStream()
        let stream = try await headset.openSoundStream(onBytes: { received.continuation.yield($0) }, onEnd: {})
        var bytes = Data()
        for await data in received.stream {
            bytes.append(data)
            if bytes.count >= chunk.count * 3 { break }
        }
        #expect(bytes == chunk + chunk + chunk)

        // Closing it here ends it on the Mac, which stops capturing.
        stream.close()
        var iterator = ended.stream.makeAsyncIterator()
        _ = await iterator.next()
        #expect(isConnected(await host.state), "The sound ending leaves the link up")
        await headset.stop()
        await host.stop()
    }

    /// The sound in datagrams, each sent once (20 Nov 2026): asked for on the
    /// paired connection, sent to the port the headset opened.
    @Test func theHeadsetHearsTheSoundSentInDatagrams() async throws {
        let host = makeHost()
        await host.start()
        // Two pieces' worth each.
        let chunks = (0..<3).map { n in Data((0..<2_048).map { UInt8(truncatingIfNeeded: $0 + n) }) }
        let senders = AsyncStream<SoundStreamSender>.makeStream()
        let ended = OSAllocatedUnfairLock(initialState: false)
        await host.setSoundStreamHandler { sender in
            sender.onEnd { ended.withLock { $0 = true } }
            senders.continuation.yield(sender)
        }
        let headset = try await pairAndConnect(host)
        // The Mac says it can in its facts, a moment after connecting.
        for _ in 0..<200 where !(await headset.macSendsSoundDatagrams) {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(await headset.macSendsSoundDatagrams)

        let received = AsyncStream<Data>.makeStream()
        let stream = try await headset.openSoundDatagrams(onBytes: { received.continuation.yield($0) }, onEnd: { received.continuation.finish() })
        #expect(stream.isInDatagrams)
        var sendersIterator = senders.stream.makeAsyncIterator()
        let sender = try #require(await sendersIterator.next())
        #expect(sender.isInDatagrams)
        for chunk in chunks { sender.send(chunk) }

        var bytes = Data()
        for await data in received.stream {
            bytes.append(data)
            if bytes.count >= 2_048 * 3 { break }
        }
        #expect(bytes == chunks[0] + chunks[1] + chunks[2])
        #expect(stream.takeDatagramCounts()?.lostFrames == 0)

        #expect(!sender.hasClosed)

        // Closing it here tells the Mac, which stops capturing.
        stream.close()
        for _ in 0..<200 where !ended.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(ended.withLock { $0 })
        // A start that waited, as for macOS to ask about the microphone, leaves it alone.
        #expect(sender.hasClosed)
        #expect(isConnected(await host.state), "The sound ending leaves the link up")
        await headset.stop()
        await host.stop()
    }

    /// While macOS asks on the Mac whether it may use the microphone, the
    /// headset waits rather than open streams that bring nothing (28 Nov 2026).
    @Test func aMacWaitingForTheMicrophoneSaysSoAndAnOlderOneSaysNothing() throws {
        var mac = sampleMac()
        mac.soundNeedsMicrophone = true
        let decoded = try JSONDecoder().decode(SetupFacts.self, from: JSONEncoder().encode(SetupFacts(mac: mac)))
        #expect(decoded.mac?.soundNeedsMicrophone == true)

        mac.soundNeedsMicrophone = nil
        let older = try JSONDecoder().decode(SetupFacts.self, from: JSONEncoder().encode(SetupFacts(mac: mac)))
        #expect(older.mac?.soundNeedsMicrophone == nil)
    }

    /// The Vision Pro keeps its Wi-Fi awake by sending on the sound connection
    /// (20 Nov 2026). The Mac has to let that pass and keep sending.
    @Test func keepingTheLinkAwakeLeavesTheSoundAsItWas() async throws {
        let host = makeHost()
        await host.start()
        let chunk = Data((0..<1920).map { UInt8(truncatingIfNeeded: $0) })
        let senders = AsyncStream<SoundStreamSender>.makeStream()
        let ended = OSAllocatedUnfairLock(initialState: false)
        await host.setSoundStreamHandler { sender in
            sender.onEnd { ended.withLock { $0 = true } }
            senders.continuation.yield(sender)
        }
        let headset = try await pairAndConnect(host)
        let received = AsyncStream<Data>.makeStream()
        let stream = try await headset.openSoundStream(onBytes: { received.continuation.yield($0) }, onEnd: {})
        var sendersIterator = senders.stream.makeAsyncIterator()
        let sender = try #require(await sendersIterator.next())

        stream.keepLinkAwake(true)
        // Long enough for a dozen of its sends to reach the Mac.
        try await Task.sleep(for: .milliseconds(300))
        #expect(!ended.withLock { $0 }, "The Mac kept the stream open")
        for _ in 0..<3 { sender.send(chunk) }
        var bytes = Data()
        for await data in received.stream {
            bytes.append(data)
            if bytes.count >= chunk.count * 3 { break }
        }
        #expect(bytes == chunk + chunk + chunk, "Nothing but the sound came back")
        stream.close()
        await headset.stop()
        await host.stop()
    }

    /// The sound goes from the Mac, so the Mac's end has to mark it as voice:
    /// the headset opens its stream on a port the Mac keeps for that (19 Nov 2026).
    @Test func theSoundStreamOpensOnTheMacsVoicePort() async throws {
        let host = makeHost()
        await host.start()
        let marked = AsyncStream<Bool>.makeStream()
        await host.setSoundStreamHandler { sender in marked.continuation.yield(sender.isMarkedAsVoice) }
        let headset = try await pairAndConnect(host)
        // The port comes in the Mac's facts, a moment after the listener is up.
        for _ in 0..<200 where await headset.knownSoundPort == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        let port = await host.soundPort
        #expect(port != nil)
        #expect(await headset.knownSoundPort == port)

        let stream = try await headset.openSoundStream(onBytes: { _ in }, onEnd: {})
        var iterator = marked.stream.makeAsyncIterator()
        #expect(await iterator.next() == true)
        #expect(stream.isOnVoicePort)
        stream.close()
        await headset.stop()
        await host.stop()
    }

    /// A sound port that can't be reached mustn't leave the viewer silent:
    /// the next stream goes where the control connection went.
    @Test func aDeadSoundPortFallsBackToTheMainOne() async throws {
        let host = makeHost()
        await host.start()
        let marked = AsyncStream<Bool>.makeStream()
        await host.setSoundStreamHandler { sender in marked.continuation.yield(sender.isMarkedAsVoice) }
        let headset = try await pairAndConnect(host)
        for _ in 0..<200 where await headset.knownSoundPort == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        // Nothing listens on port 9, so the stream there ends with no sound.
        await headset.useSoundPort(9)
        let ended = AsyncStream<Void>.makeStream()
        let first = try await headset.openSoundStream(onBytes: { _ in }, onEnd: { ended.continuation.yield() })
        #expect(first.isOnVoicePort)
        var endings = ended.stream.makeAsyncIterator()
        _ = await endings.next()
        var second: SoundStreamReceiver?
        for _ in 0..<200 {
            let stream = try await headset.openSoundStream(onBytes: { _ in }, onEnd: {})
            if !stream.isOnVoicePort {
                second = stream
                break
            }
            stream.close()
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(second != nil)
        var iterator = marked.stream.makeAsyncIterator()
        #expect(await iterator.next() == false)
        second?.close()
        await headset.stop()
        await host.stop()
    }

    /// A Vision Pro app from before the sound port, or one not yet told it,
    /// opens its stream where it connected, and the Mac still sends.
    @Test func withNoSoundPortKnownTheStreamOpensOnTheMainOne() async throws {
        let host = makeHost()
        await host.start()
        let marked = AsyncStream<Bool>.makeStream()
        await host.setSoundStreamHandler { sender in marked.continuation.yield(sender.isMarkedAsVoice) }
        let headset = try await pairAndConnect(host)
        for _ in 0..<200 where await headset.knownSoundPort == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        await headset.useSoundPort(nil)
        let stream = try await headset.openSoundStream(onBytes: { _ in }, onEnd: {})
        #expect(!stream.isOnVoicePort)
        var iterator = marked.stream.makeAsyncIterator()
        #expect(await iterator.next() == false)
        stream.close()
        await headset.stop()
        await host.stop()
    }

    @Test func theSoundPortComesBackFreshAfterAStopAndStart() async throws {
        let keys = InMemoryKeyStore()
        let host = makeHost(keys: keys)
        await host.start()
        let headset = try await pairAndConnect(host)
        #expect(await eventually { await host.soundPort != nil })
        await headset.stop()
        await host.stop()
        #expect(await eventually { await host.soundPort == nil })
        await host.start()
        #expect(await eventually { await host.soundPort != nil })
        await host.stop()
    }

    @Test func factsFromAMacBeforeTheSoundPortStillLoad() throws {
        var mac = sampleMac()
        mac.soundPort = 5_000
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(mac)) as? [String: Any])
        #expect(json["soundPort"] as? Int == 5_000)
        json["soundPort"] = nil
        let old = try JSONDecoder().decode(MacFacts.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.soundPort == nil)
    }

    @Test func theSoundPortGoesWhenTheMacStops() async throws {
        let host = makeHost()
        await host.start()
        // The sound port comes with the paired listener, so only once paired.
        let headset = try await pairAndConnect(host)
        for _ in 0..<200 where await host.soundPort == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(await host.soundPort != nil)
        await headset.stop()
        await host.stop()
        try await Task.sleep(for: .milliseconds(200))
        #expect(await host.soundPort == nil)
    }

    @Test func aMacWithNoSoundRefusesTheStream() async throws {
        let host = makeHost()
        await host.start()
        let headset = try await pairAndConnect(host)
        let ended = AsyncStream<Void>.makeStream()
        _ = try await headset.openSoundStream(onBytes: { _ in }, onEnd: { ended.continuation.yield() })
        var iterator = ended.stream.makeAsyncIterator()
        _ = await iterator.next()
        await headset.stop()
        await host.stop()
    }

    @Test func aHeadsetThatConnectsLaterIsToldWhatTheMacWants() async throws {
        let host = makeHost()
        await host.start()
        await host.setHeadsetRequest(.smoothnessTest)
        let headset = try await pairAndConnect(host)

        let request = Task { () -> HeadsetRequest? in
            for await event in headset.events {
                if case .headsetRequestChanged(let request) = event { return request }
            }
            return nil
        }
        #expect(await request.value == .smoothnessTest)
        await headset.stop()
        await host.stop()
    }

    @Test func aPersonSayingTheCodesDifferStoresNothingAndClosesTheWindow() async throws {
        let macKeys = InMemoryKeyStore()
        let host = makeHost(keys: macKeys)
        await host.start()
        try await host.openPairingWindow()
        let port = try #require(await host.pairingPort)

        let keys = InMemoryKeyStore()
        let headset = HeadsetLink(keyStore: keys, facts: headsetFacts)
        await #expect(throws: LinkFailure.pairingStopped) {
            try await headset.pair(host: "127.0.0.1", port: port) { code in
                // The Mac shows the same code, and the person says no all the same.
                _ = await eventually { await host.pairingWindow?.code == code }
                return false
            }
        }
        #expect(try keys.allKeys().isEmpty)
        #expect(try macKeys.allKeys().isEmpty)
        #expect(await headset.state == .failed(.pairingStopped))
        #expect(await eventually { await host.pairingWindow == nil }, "A code that was refused is never shown again")
        await host.stop()
    }

    @Test func eachHeadsetGetsItsOwnKeyAndOneCanBeForgotten() async throws {
        let macKeys = InMemoryKeyStore()
        let host = makeHost(keys: macKeys)
        await host.start()
        let firstKeys = InMemoryKeyStore()
        let secondKeys = InMemoryKeyStore()
        let first = try await pairAndConnect(host, keys: firstKeys)
        let second = try await pairAndConnect(host, keys: secondKeys)

        let firstKey = try #require(try firstKeys.allKeys().first)
        let secondKey = try #require(try secondKeys.allKeys().first)
        #expect(firstKey.key != secondKey.key)
        #expect(try macKeys.allKeys().count == 2)
        #expect(await eventually { await host.connectedPeers.count == 2 })
        let paired = await host.pairedHeadsets
        #expect(Set(paired.map(\.id)) == [firstKey.id, secondKey.id])
        #expect(paired.allSatisfy { $0.isConnected && !$0.sharesOldKey })
        #expect(Set(await host.connectedPeers.compactMap(\.pairingID)) == [firstKey.id, secondKey.id])

        // The first is forgotten. It is turned away; the second never notices.
        try await host.forgetHeadset(firstKey.id)
        #expect(try macKeys.allKeys().count == 1)
        #expect(await eventually { await !isConnected(first.state) })
        try? await Task.sleep(for: .milliseconds(500))
        #expect(await isConnected(second.state))
        #expect(await host.pairedHeadsets.map(\.id) == [secondKey.id])
        #expect(await host.pairedPort(forKey: firstKey.id) == nil)
        #expect(await !isConnected(first.state), "Its key opens nothing now")

        // After a restart the Mac still knows the one that is left.
        await second.stop()
        await first.stop()
        await host.stop()
        let again = makeHost(keys: macKeys)
        await again.start()
        #expect(await again.pairedHeadsets.map(\.id) == [secondKey.id])
        let port = try #require(await again.pairedPort(forKey: secondKey.id))
        let back = HeadsetLink(keyStore: secondKeys, facts: headsetFacts)
        await back.connect(host: "127.0.0.1", port: port)
        #expect(await eventually { await isConnected(back.state) })
        await back.stop()
        await again.stop()
    }

    /// A Mac's login Keychain can refuse to delete a key that another build
    /// made. Forgetting must still work, and stay done after a restart.
    @Test func aKeyTheStoreWillNotDeleteIsForgottenAllTheSame() async throws {
        let shared = PairingSecrets.generateLongTermKey()
        let sharedID = PairingSecrets.keyID(for: shared)
        let macKeys = StubbornKeyStore(refusing: ["host"])
        try macKeys.save(StoredPairingKey(id: "host", key: shared))
        let headsetKeys = InMemoryKeyStore()
        try headsetKeys.save(StoredPairingKey(id: sharedID, key: shared))

        let host = HostLink(keyStore: macKeys, facts: macFacts, options: LinkOptions(discovery: .fixedPort(0)))
        await host.start()
        let port = try #require(await host.pairedPort(forKey: sharedID))
        let headset = HeadsetLink(keyStore: headsetKeys, facts: headsetFacts)
        await headset.connect(host: "127.0.0.1", port: port)
        #expect(await eventually { await isConnected(headset.state) })

        try await host.forgetHeadset(sharedID)
        #expect(await eventually { await !isConnected(headset.state) })
        #expect(await host.pairedHeadsets.isEmpty)
        #expect(await host.state == .notPaired)
        #expect(try macKeys.allKeys().contains { $0.id == "host" }, "The store refused, so the key is still there")
        await headset.stop()
        await host.stop()

        // A new start doesn't listen for it.
        let again = HostLink(keyStore: macKeys, facts: macFacts, options: LinkOptions(discovery: .fixedPort(0)))
        await again.start()
        #expect(await again.pairedHeadsets.isEmpty)
        #expect(await again.state == .notPaired)
        await again.stop()

        // Once the store lets it go, a start deletes the key and its mark.
        macKeys.refusing = []
        let later = HostLink(keyStore: macKeys, facts: macFacts, options: LinkOptions(discovery: .fixedPort(0)))
        await later.start()
        #expect(try macKeys.allKeys().isEmpty)
        await later.stop()
    }

    /// Headsets paired before each had its own key hold the Mac's one shared
    /// key. A Mac that still has it goes on taking them, beside new pairings.
    @Test func aMacWithTheOldSharedKeyStillTakesItsHeadsets() async throws {
        let shared = PairingSecrets.generateLongTermKey()
        let sharedID = PairingSecrets.keyID(for: shared)
        let macKeys = InMemoryKeyStore()
        try macKeys.save(StoredPairingKey(id: "host", key: shared))
        let oldKeys = InMemoryKeyStore()
        try oldKeys.save(StoredPairingKey(id: sharedID, key: shared))

        let host = makeHost(keys: macKeys)
        await host.start()
        #expect(await host.pairedHeadsets == [PairedHeadset(id: sharedID, sharesOldKey: true, isConnected: false)])
        let port = try #require(await host.pairedPort(forKey: sharedID))
        let old = HeadsetLink(keyStore: oldKeys, facts: headsetFacts)
        await old.connect(host: "127.0.0.1", port: port)
        #expect(await eventually { await isConnected(old.state) })

        // A new pairing gets a key of its own and leaves the old one alone.
        let newKeys = InMemoryKeyStore()
        let new = try await pairAndConnect(host, keys: newKeys)
        #expect(try newKeys.allKeys().first?.key != shared)
        #expect(await isConnected(old.state))
        #expect(await host.pairedHeadsets.count == 2)

        try await host.forgetPairing()
        #expect(try macKeys.allKeys().isEmpty)
        #expect(await host.state == .notPaired)
        #expect(await eventually { await !isConnected(old.state) })
        #expect(await eventually { await !isConnected(new.state) })
        await old.stop()
        await new.stop()
        await host.stop()
    }

    @Test func bothDevicesShowTheSameSixDigits() async throws {
        let host = makeHost()
        await host.start()
        let window = try await host.openPairingWindow()
        #expect(window.code == nil, "There is no code before a Vision Pro joins")
        let port = try #require(await host.pairingPort)
        let shown = Mutex<String?>(nil)
        let headset = HeadsetLink(keyStore: InMemoryKeyStore(), facts: headsetFacts)
        try await headset.pair(host: "127.0.0.1", port: port) { code in
            shown.withLock { $0 = code }
            guard await eventually({ await host.pairingWindow?.code == code }) else { return false }
            await host.confirmPairingCode()
            return true
        }
        let code = try #require(shown.withLock { $0 })
        #expect(code.count == 6)
        #expect(code.allSatisfy { $0.isASCII && $0.isNumber })
        await host.stop()
    }

    /// The press in the Vision Pro proves nothing to the Mac: anything can send it.
    @Test func theMacSendsNoKeyUntilItsOwnPersonSaysYes() async throws {
        let macKeys = InMemoryKeyStore()
        let host = makeHost(keys: macKeys)
        await host.start()
        try await host.openPairingWindow()
        let port = try #require(await host.pairingPort)

        let keys = InMemoryKeyStore()
        let headset = HeadsetLink(keyStore: keys, facts: headsetFacts)
        let pairing = Task { try await headset.pair(host: "127.0.0.1", port: port) { _ in true } }
        #expect(await eventually { await host.pairingWindow?.matchedInHeadset == true })
        try? await Task.sleep(for: .milliseconds(300))
        #expect(try macKeys.allKeys().isEmpty, "No key exists until the Mac's person vouches for the Vision Pro")
        #expect(try keys.allKeys().isEmpty)

        // The person at the Mac stops instead.
        await host.closePairingWindow()
        await #expect(throws: LinkFailure.pairingStopped) { try await pairing.value }
        #expect(try keys.allKeys().isEmpty)
        await host.stop()
    }

    /// The Mac's press proves the Vision Pro to the Mac. The Vision Pro still
    /// needs its own person before it trusts what the Mac sent.
    @Test func theHeadsetKeepsNoKeyUntilItsOwnPersonSaysYes() async throws {
        for answer in [true, false] {
            let host = makeHost()
            await host.start()
            try await host.openPairingWindow()
            let port = try #require(await host.pairingPort)

            let keys = InMemoryKeyStore()
            let headset = HeadsetLink(keyStore: keys, facts: headsetFacts)
            let (gate, open) = AsyncStream<Void>.makeStream()
            let pairing = Task {
                try await headset.pair(host: "127.0.0.1", port: port) { code in
                    _ = await eventually { await host.pairingWindow?.code == code }
                    await host.confirmPairingCode()
                    for await _ in gate { break }
                    return answer
                }
            }
            // The Mac has finished: its window is closed and it listens for the paired headset.
            #expect(await eventually { await host.pairedPort != nil })
            try? await Task.sleep(for: .milliseconds(300))
            #expect(try keys.allKeys().isEmpty, "The key has arrived and is not kept yet")

            open.yield()
            if answer {
                try await pairing.value
                #expect(try keys.allKeys().count == 1)
            } else {
                await #expect(throws: LinkFailure.pairingStopped) { try await pairing.value }
                #expect(try keys.allKeys().isEmpty)
            }
            await host.stop()
        }
    }

    /// The Mac's own closing of the pairing connection, 5 seconds after the key
    /// went, must not end a pairing whose Vision Pro person hasn't answered yet.
    @Test func aSlowAnswerInTheHeadsetStillPairs() async throws {
        let host = makeHost()
        await host.start()
        try await host.openPairingWindow()
        let port = try #require(await host.pairingPort)
        let keys = InMemoryKeyStore()
        let headset = HeadsetLink(keyStore: keys, facts: headsetFacts)
        try await headset.pair(host: "127.0.0.1", port: port) { code in
            _ = await eventually { await host.pairingWindow?.code == code }
            await host.confirmPairingCode()
            _ = await eventually { await host.pairedPort != nil }
            await host.dropConnections()
            try? await Task.sleep(for: .milliseconds(300))
            return true
        }
        #expect(try keys.allKeys().count == 1)
        await host.stop()
    }

    /// A device between the two has to run one pairing with each, and each has
    /// its own keys, so the two real devices show different codes.
    @Test func aDeviceInTheMiddleMakesTheCodesDiffer() async throws {
        let realMac = makeHost()
        let pretendMac = makeHost()
        await realMac.start()
        await pretendMac.start()
        try await realMac.openPairingWindow()
        try await pretendMac.openPairingWindow()
        let realPort = try #require(await realMac.pairingPort)
        let pretendPort = try #require(await pretendMac.pairingPort)

        // The person's Vision Pro reaches the pretend Mac; the pretender's own
        // client reaches the real Mac.
        let inHeadset = Mutex<String?>(nil)
        let headset = HeadsetLink(keyStore: InMemoryKeyStore(), facts: headsetFacts)
        let pretender = HeadsetLink(keyStore: InMemoryKeyStore(), facts: headsetFacts)
        let (gate, open) = AsyncStream<Void>.makeStream()
        let first = Task {
            try await headset.pair(host: "127.0.0.1", port: pretendPort) { code in
                inHeadset.withLock { $0 = code }
                for await _ in gate { break }
                return false
            }
        }
        let second = Task { try await pretender.pair(host: "127.0.0.1", port: realPort) { _ in true } }
        #expect(await eventually { await realMac.pairingWindow?.code != nil && inHeadset.withLock { $0 } != nil })
        let onMac = try #require(await realMac.pairingWindow?.code)
        #expect(onMac != inHeadset.withLock { $0 }, "One chance in a million of being equal")

        open.yield()
        await realMac.closePairingWindow()
        _ = try? await first.value
        _ = try? await second.value
        await realMac.stop()
        await pretendMac.stop()
    }

    /// Reads messages from a raw pairing client until one matches, or it closes.
    private func next<T: Sendable>(_ iterator: inout AsyncStream<SecureChannel.Event>.AsyncIterator, _ pick: (LinkMessage) -> T?) async -> T? {
        while let event = await iterator.next() {
            if case .message(let message) = event, let found = pick(message) { return found }
        }
        return nil
    }

    @Test func aRevealThatDoesNotFitItsCommitmentIsRefused() async throws {
        let host = makeHost()
        await host.start()
        try await host.openPairingWindow()
        let (client, events) = try pairingClient(port: try #require(await host.pairingPort))
        var iterator = events.makeAsyncIterator()
        client.send(.hello(protocolVersion: protocolVersion, role: .headset, facts: SetupFacts()))
        let first = PairingExchange.Share()
        client.send(.pairingCommit(first.commitment))
        let offered: Bool? = await next(&iterator) { if case .pairingOffer = $0 { true } else { nil } }
        #expect(offered == true)

        // Having seen the Mac's values, it reveals a different key from the one it committed to.
        let other = PairingExchange.Share()
        client.send(.pairingReveal(publicKey: other.publicKey, nonce: other.nonce))
        let more: Bool? = await next(&iterator) { _ in true }
        #expect(more == nil, "The connection is closed with nothing more sent")
        #expect(await host.pairingWindow?.code == nil)
        await host.stop()
    }

    @Test func aForgedMatchGetsNoKey() async throws {
        // The exchange runs under the usual window. Held to a short one from the
        // start, a busy Mac could run it out before the match was seen (18 Dec
        // 2026, the link suite under a load average near 70).
        let macKeys = InMemoryKeyStore()
        let host = makeHost(keys: macKeys)
        await host.start()
        try await host.openPairingWindow()
        let (client, events) = try pairingClient(port: try #require(await host.pairingPort))
        var iterator = events.makeAsyncIterator()
        client.send(.hello(protocolVersion: protocolVersion, role: .headset, facts: SetupFacts()))
        let share = PairingExchange.Share()
        client.send(.pairingCommit(share.commitment))
        let offered: Bool? = await next(&iterator) { if case .pairingOffer = $0 { true } else { nil } }
        // With no offer, the connection never got through, and the checks below
        // would only fail for that too. The match is only expected: a Mac that
        // sent its key at the match would close the window before it was seen,
        // and that must still show as a key below.
        try #require(offered == true)
        client.send(.pairingReveal(publicKey: share.publicKey, nonce: share.nonce))
        client.send(.pairingMatch)
        #expect(await eventually { await host.pairingWindow?.matchedInHeadset == true })

        // Nobody presses at the Mac, and the window runs out. Its end closes this
        // connection, so the close comes no sooner than the short limit; a close
        // for any other reason could come at once.
        let limit = 0.2
        let shortened = ContinuousClock.now
        await host.usePairingWindowSeconds(limit)
        let key: Bool? = await next(&iterator) { if case .pairingKey = $0 { true } else { nil } }
        let closedAfter = ContinuousClock.now - shortened
        #expect(key == nil)
        #expect(closedAfter >= .seconds(limit), "Not closed before the window ran out")
        #expect(await host.pairingWindow == nil, "The window is closed")
        #expect(try macKeys.allKeys().isEmpty)
        await host.stop()
    }

    @Test func aSecondDeviceCanNotJoinAPairingUnderWay() async throws {
        let host = makeHost()
        await host.start()
        try await host.openPairingWindow()
        let port = try #require(await host.pairingPort)
        let (first, firstEvents) = try pairingClient(port: port)
        var firstIterator = firstEvents.makeAsyncIterator()
        first.send(.hello(protocolVersion: protocolVersion, role: .headset, facts: SetupFacts()))
        first.send(.pairingCommit(PairingExchange.Share().commitment))
        let offered: Bool? = await next(&firstIterator) { if case .pairingOffer = $0 { true } else { nil } }
        #expect(offered == true)

        let (second, secondEvents) = try pairingClient(port: port)
        var secondIterator = secondEvents.makeAsyncIterator()
        second.send(.hello(protocolVersion: protocolVersion, role: .headset, facts: SetupFacts()))
        second.send(.pairingCommit(PairingExchange.Share().commitment))
        let secondOffer: Bool? = await next(&secondIterator) { if case .pairingOffer = $0 { true } else { nil } }
        #expect(secondOffer == nil, "The second is closed without an offer")
        await host.stop()
    }

    @Test func confirmingWithNoCodeShowingDoesNothing() async throws {
        let macKeys = InMemoryKeyStore()
        let host = makeHost(keys: macKeys)
        await host.start()
        await host.confirmPairingCode()
        try await host.openPairingWindow()
        await host.confirmPairingCode()
        #expect(try macKeys.allKeys().isEmpty)
        #expect(await host.pairingWindow != nil)
        await host.stop()
    }

    @Test func pairingWindowExpires() async throws {
        let host = makeHost(options: LinkOptions(discovery: .fixedPort(0), pairingWindowSeconds: 0.2))
        await host.start()
        let window = try await host.openPairingWindow()
        #expect(window.code == nil)
        #expect(await eventually { await host.pairingWindow == nil })
        #expect(await host.pairingPort == nil)
        await host.stop()
    }

    @Test func defaultPairingWindowIsTwoMinutes() {
        #expect(LinkOptions().pairingWindowSeconds == 120)
    }

    @Test func aFixedPortUsesTheNextPortForPairing() {
        #expect(LinkPorts(fixedPort: 7000) == LinkPorts(paired: 7000, pairing: 7001))
    }

    @Test func twoHeadsetsCanPairAndStayConnected() async throws {
        let host = makeHost()
        await host.start()
        let first = try await pairAndConnect(host)
        let second = try await pairAndConnect(host)

        #expect(await eventually { await host.connectedPeers.count == 2 })
        #expect(await isConnected(first.state))
        #expect(await isConnected(second.state))

        await first.stop()
        #expect(await eventually { await host.connectedPeers.count == 1 })
        #expect(await isConnected(host.state), "The other headset is still connected")
        await second.stop()
        await host.stop()
    }

    @Test func aForgottenPairingIsRejected() async throws {
        let macKeys = InMemoryKeyStore()
        let headsetKeys = InMemoryKeyStore()
        let host = makeHost(keys: macKeys)
        await host.start()
        let headset = try await pairAndConnect(host, keys: headsetKeys)
        await headset.stop()
        try await host.forgetPairing()
        #expect(await host.state == .notPaired)
        #expect(try macKeys.allKeys().isEmpty)
        await host.stop()
    }

    @Test func aWrongLongTermKeyStopsRetryingAndSaysSo() async throws {
        let host = makeHost()
        await host.start()
        let paired = try await pairAndConnect(host)
        let port = try #require(await host.pairedPort)
        await paired.stop()

        let strangerKeys = InMemoryKeyStore()
        let stranger = Data(repeating: 9, count: 32)
        try strangerKeys.save(StoredPairingKey(id: PairingSecrets.keyID(for: stranger), key: stranger))
        let headset = HeadsetLink(keyStore: strangerKeys, facts: headsetFacts)
        await headset.connect(host: "127.0.0.1", port: port)
        #expect(await eventually { await headset.state == .failed(.keyRejected) })

        // Trying again by hand gets one more go, and a key that's still wrong stops again.
        await headset.retryNow()
        #expect(await eventually { await headset.state == .failed(.keyRejected) })
        await headset.stop()
        await host.stop()
    }

    @Test func onlyAKeyThatDoesNotMatchStopsRetrying() {
        // What a wrong key gave in these tests.
        for status: OSStatus in [-9864, -9846, -9820] {
            #expect(SecureChannel.failure(for: .tls(status)) == .keyRejected, "\(status)")
        }
        // A connection closed or reset mid-handshake, as when a network changes.
        for status: OSStatus in [-9805, -9806, -9816, -9852, -9853] {
            #expect(SecureChannel.failure(for: .tls(status)) == .couldNotReach, "\(status)")
        }
        #expect(SecureChannel.failure(for: .posix(.ECONNRESET)) == .couldNotReach)
    }

    @Test func retryingNowFindsAMacThatCameBack() async throws {
        let macKeys = InMemoryKeyStore()
        let first = makeHost(keys: macKeys)
        await first.start()
        let headset = try await pairAndConnect(first)
        let port = try #require(await first.pairedPort)

        // Asking while connected changes nothing.
        await headset.retryNow()
        #expect(isConnected(await headset.state))

        await first.stop()
        #expect(await eventually { await !isConnected(headset.state) })
        let second = makeHost(keys: macKeys, options: LinkOptions(discovery: .fixedPort(port)))
        await second.start()
        await headset.retryNow()
        #expect(await eventually { await isConnected(headset.state) })
        await headset.stop()
        await second.stop()
    }

    @Test func differentProtocolVersionsFailPlainly() async throws {
        let host = makeHost()
        await host.start()
        let keys = InMemoryKeyStore()
        let good = try await pairAndConnect(host, keys: keys)
        await good.stop()
        #expect(await eventually { await host.connectedPeers.isEmpty })

        let port = try #require(await host.pairedPort)
        let headset = HeadsetLink(keyStore: keys, facts: headsetFacts, protocolVersion: 999)
        await headset.connect(host: "127.0.0.1", port: port)
        #expect(await eventually { await headset.state == .failed(.versionMismatch) })
        #expect(await eventually { await host.state == .failed(.versionMismatch) })
        await headset.stop()
        await host.stop()
    }

    /// A client that speaks the pairing protocol directly, so a test can stay silent.
    private func pairingClient(port: UInt16) throws -> (SecureChannel, AsyncStream<SecureChannel.Event>) {
        let (events, sink) = AsyncStream<SecureChannel.Event>.makeStream()
        let parameters = SecureTransport.parameters(key: PairingSecrets.pairingTransportKey, identity: PairingSecrets.pairingIdentity)
        let channel = SecureChannel(connection: NWConnection(host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: port)), using: parameters)) { event in
            sink.yield(event)
            if case .closed = event { sink.finish() }
        }
        channel.start()
        return (channel, events)
    }

    @Test func aConnectionFromAnOldWindowCanNotCollectTheKey() async throws {
        let host = makeHost()
        await host.start()
        try await host.openPairingWindow()
        let (client, events) = try pairingClient(port: try #require(await host.pairingPort))
        var iterator = events.makeAsyncIterator()
        guard case .ready = await iterator.next() else {
            Issue.record("TLS should finish")
            return
        }

        // That window ends, and someone opens a new one.
        await host.closePairingWindow()
        try await host.openPairingWindow()
        client.send(.hello(protocolVersion: protocolVersion, role: .headset, facts: headsetFacts))

        var received: [LinkMessage] = []
        while let event = await iterator.next() {
            if case .message(let message) = event { received.append(message) }
        }
        #expect(received.isEmpty, "The old connection is closed, so it learns nothing")
        await host.stop()
    }

    @Test func aConnectionStoppingAtTheEndOfTheWindowIsClosed() async throws {
        let host = makeHost(options: LinkOptions(discovery: .fixedPort(0), pairingWindowSeconds: 0.5))
        await host.start()
        try await host.openPairingWindow()
        let (_, events) = try pairingClient(port: try #require(await host.pairingPort))
        var closed = false
        for await event in events {
            if case .closed = event { closed = true }
        }
        #expect(closed)
        await host.stop()
    }

    @Test func aConnectionThatSaysNothingIsDropped() async throws {
        // The real headset pairs and connects under the usual limit. Held to the
        // short one below, a busy Mac closed the headset's own handshakes too,
        // about one run in four, and pairing failed with couldNotReach or
        // pairingNotOpen.
        let host = makeHost()
        await host.start()
        let paired = try await pairAndConnect(host)
        #expect(await eventually { await host.connectionCount == 1 }, "Only the headset's own connection is left")
        let limit = 0.3
        // Its own latest, well short of the usual limit, so a hook that did
        // nothing fails here even if the usual limit is lowered below
        // `eventually`'s usual 8 seconds.
        let latest = 3.0
        #expect(LinkOptions().introductionSeconds > latest, "A close at the usual limit has to come after this test's latest")
        await host.useIntroductionSeconds(limit)
        let rawPort = try #require(await host.pairedPort)
        let port = try #require(NWEndpoint.Port(rawValue: rawPort))

        // Watched from the silent end, so a slow look at the Mac's count can't
        // miss it: how long after opening it the Mac closed it.
        let closedAfter = Mutex<Duration?>(nil)
        let opened = ContinuousClock.now
        let silent = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        silent.start(queue: DispatchQueue(label: "test.silent"))
        defer { silent.cancel() }
        silent.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, isComplete, error in
            if isComplete || error != nil { closedAfter.withLock { $0 = $0 ?? ContinuousClock.now - opened } }
        }
        #expect(await eventually(seconds: latest) { closedAfter.withLock { $0 } != nil }, "The Mac closes it")
        let after = try #require(closedAfter.withLock { $0 })
        #expect(after >= .seconds(limit), "Not before its time to say who it is ran out")
        #expect(after < .seconds(latest), "Held to the short limit, not the usual one")
        #expect(await eventually { await host.connectionCount == 1 })
        #expect(await host.connectedPeers.count == 1, "The real headset stays connected")
        #expect(await isConnected(paired.state))
        await paired.stop()
        await host.stop()
    }

    @Test func aFloodOfSilentConnectionsIsCapped() async throws {
        let host = makeHost(options: LinkOptions(discovery: .fixedPort(0), maximumUnintroduced: 3))
        await host.start()
        let paired = try await pairAndConnect(host)
        let rawPort = try #require(await host.pairedPort)
        let port = try #require(NWEndpoint.Port(rawValue: rawPort))

        let flood = (0..<8).map { _ in NWConnection(host: "127.0.0.1", port: port, using: .tcp) }
        flood.forEach { $0.start(queue: DispatchQueue(label: "test.flood")) }
        defer { flood.forEach { $0.cancel() } }
        try await Task.sleep(for: .milliseconds(500))
        #expect(await host.connectionCount <= 4, "Three waiting, plus the real headset")
        #expect(await host.connectedPeers.count == 1)
        await paired.stop()
        await host.stop()
    }

    @Test func aHelloFromANewerAppSaysUpdateBoth() async throws {
        let host = makeHost()
        await host.start()
        let keys = InMemoryKeyStore()
        let good = try await pairAndConnect(host, keys: keys)
        await good.stop()
        #expect(await eventually { await host.connectedPeers.isEmpty })

        let key = try #require(try keys.allKeys().first)
        let rawPort = try #require(await host.pairedPort)
        let port = try #require(NWEndpoint.Port(rawValue: rawPort))
        let parameters = SecureTransport.parameters(key: key.key, identity: key.id)
        let (ready, sink) = AsyncStream<Void>.makeStream()
        let client = SecureChannel(connection: NWConnection(host: "127.0.0.1", port: port, using: parameters)) { event in
            if case .ready = event { sink.yield() }
        }
        client.start()
        defer { client.close() }
        var iterator = ready.makeAsyncIterator()
        _ = await iterator.next()

        // A newer app's hello that this build can't fully read.
        let hello = #"{"hello":{"protocolVersion":2,"role":"headset","facts":{"answers":{},"testResults":{},"newShape":{"wants":["ps5"]},"mac":{"unknown":true}}}}"#
        client.sendRaw(try LinkFraming.frame(Data(hello.utf8))) { _ in }
        #expect(await eventually { await host.state == .failed(.versionMismatch) })
        await host.stop()
    }

    @Test func nothingToReachKeepsRetrying() async throws {
        let keys = InMemoryKeyStore()
        let key = Data(repeating: 3, count: 32)
        try keys.save(StoredPairingKey(id: PairingSecrets.keyID(for: key), key: key))
        let headset = HeadsetLink(keyStore: keys, facts: headsetFacts)
        await headset.connect(host: "127.0.0.1", port: 9)
        #expect(await eventually { await headset.state == .searching })
        await headset.stop()
    }

    // MARK: Network test

    private let shortPlan = NetworkTestPlan(durationSeconds: 1.5)

    private func expectSensible(_ result: NetworkTestResult) {
        #expect(result.averageMbps > 0)
        #expect(result.worstSecondMbps > 0)
        #expect(result.worstSecondMbps <= result.averageMbps * 1.5)
        #expect(result.medianRoundTripMs >= 0)
        #expect(result.jitterMs >= 0)
        #expect(result.durationSeconds > 1)
        #expect(result.durationSeconds < 5)
    }

    @Test func networkTestStartedFromTheHeadset() async throws {
        let host = makeHost()
        await host.start()
        let headset = try await pairAndConnect(host)

        let onMac = Task { () -> NetworkTestResult? in
            for await event in host.events {
                if case .networkTestFinished(let result) = event { return result }
            }
            return nil
        }
        let result = try await headset.runNetworkTest(plan: shortPlan)
        expectSensible(result)
        var onMacResult = try #require(await onMac.value)
        // Only the Mac knows which of its links the data left by.
        #expect(onMacResult.macInterface != nil)
        onMacResult.macInterface = nil
        #expect(onMacResult == result, "The Mac is sent the same result")
        await headset.stop()
        await host.stop()
    }

    @Test func theStreamTestFollowsTheNetworkTestWhenTheMacCanSendIt() async throws {
        var mac = sampleMac()
        mac.streamTest = true
        let host = HostLink(keyStore: InMemoryKeyStore(), facts: SetupFacts(mac: mac), options: LinkOptions(discovery: .fixedPort(0)))
        await host.start()
        let headset = try await pairAndConnect(host)
        await headset.useStreamPlan(StreamTestPlan(ratesMbps: [5, 20], stepSeconds: 1, framesPerSecond: 60))

        func streamResult(in events: AsyncStream<LinkEvent>) -> Task<StreamTestResult?, Never> {
            Task {
                for await event in events {
                    if case .testResultsReceived(let results) = event, let stream = results.stream { return stream }
                }
                return nil
            }
        }
        // Loopback carries both rates with nothing late. A busy Mac can still make
        // two frames more than 50 ms late (load average near 40, 19 Nov 2026), so
        // it gets three goes at that; a fault in the pacing fails all three.
        var result: StreamTestResult?
        for go in 1...3 {
            let onMac = streamResult(in: host.events)
            let onHeadset = streamResult(in: headset.events)
            _ = try await headset.runNetworkTest(plan: shortPlan)
            let received = try #require(await onHeadset.value)
            #expect(await onMac.value == received, "The Mac is sent the same result")
            result = received
            if received.steadyMbps == 20 { break }
            // A warning even when a later go is steady, so a fault that shows
            // only sometimes is still in the run's results.
            let steps = received.steps.map { "\($0.rateMbps.formatted()) Mbps \($0.lateFrames) late (worst \(Int($0.worstLateMs.rounded())) ms)" }
            Issue.record("Go \(go) of 3 wasn't steady: \(steps.joined(separator: ", "))", severity: .warning)
        }
        let last = try #require(result)
        #expect(last.steps.map(\.rateMbps) == [5, 20])
        #expect(last.steps.map(\.framesArrived) == [60, 60])
        #expect(last.steadyMbps == 20, "Late ms by tenth of a second: \(last.lateMsByTenth ?? [])")
        #expect(last.regularStallSeconds == nil)
        await headset.stop()
        await host.stop()
    }

    @Test func noStreamTestIsAskedOfAMacThatCantSendIt() async throws {
        // An older Mac app would ignore the stream part and send flat out.
        let host = makeHost()
        await host.start()
        let headset = try await pairAndConnect(host)
        await headset.useStreamPlan(StreamTestPlan(ratesMbps: [5], stepSeconds: 1, framesPerSecond: 60))
        let sawStream = Mutex(false)
        let watching = Task {
            for await event in headset.events {
                if case .testResultsReceived(let results) = event, results.stream != nil { sawStream.withLock { $0 = true } }
            }
        }
        _ = try await headset.runNetworkTest(plan: shortPlan)
        try await Task.sleep(for: .seconds(2))
        #expect(!sawStream.withLock { $0 })
        watching.cancel()
        await headset.stop()
        await host.stop()
    }

    @Test func networkTestStartedFromTheMac() async throws {
        let host = makeHost()
        await host.start()
        let headset = try await pairAndConnect(host)

        let result = try await host.runNetworkTest(plan: shortPlan)
        expectSensible(result)
        await headset.stop()
        await host.stop()
    }

    @Test func networkTestWithNobodyConnectedSaysSo() async throws {
        let host = makeHost()
        await host.start()
        await #expect(throws: LinkFailure.notConnected) {
            try await host.runNetworkTest(plan: shortPlan)
        }
        let headset = HeadsetLink(keyStore: InMemoryKeyStore(), facts: headsetFacts)
        await #expect(throws: LinkFailure.notConnected) {
            try await headset.runNetworkTest(plan: shortPlan)
        }
    }

    @Test func oneNetworkTestAtATime() async throws {
        let host = makeHost()
        await host.start()
        let headset = try await pairAndConnect(host)

        let first = Task { try await headset.runNetworkTest(plan: shortPlan) }
        try await Task.sleep(for: .milliseconds(100))
        await #expect(throws: LinkFailure.testAlreadyRunning) {
            try await headset.runNetworkTest(plan: shortPlan)
        }
        _ = try await first.value
        await headset.stop()
        await host.stop()
    }

    @Test func droppingTheLinkFailsARunningTest() async throws {
        let host = makeHost()
        await host.start()
        let headset = try await pairAndConnect(host)

        let test = Task { try await host.runNetworkTest(plan: NetworkTestPlan(durationSeconds: 3)) }
        try await Task.sleep(for: .milliseconds(300))
        await headset.stop()
        await #expect(throws: LinkFailure.testFailed) {
            try await test.value
        }
        await host.stop()
    }

    @Test func aMacThatStopsMidTestGivesNoResult() async throws {
        let host = makeHost()
        await host.start()
        let headset = try await pairAndConnect(host)

        let test = Task { try await headset.runNetworkTest(plan: NetworkTestPlan(durationSeconds: 3)) }
        try await Task.sleep(for: .milliseconds(300))
        await host.dropConnections()
        await #expect(throws: LinkFailure.testFailed) {
            try await test.value
        }
        await headset.stop()
        await host.stop()
    }

    @Test func aFinishedTestsLimitLeavesTheNextOneAlone() async throws {
        var options = LinkOptions(discovery: .fixedPort(0))
        options.testLimitMarginSeconds = 1.5
        let host = makeHost(options: options)
        await host.start()
        let headset = try await pairAndConnect(host)

        // The first test's limit runs out while the second is still going.
        _ = try await host.runNetworkTest(plan: NetworkTestPlan(durationSeconds: 1))
        let second = try await host.runNetworkTest(plan: NetworkTestPlan(durationSeconds: 3))
        expectSecondRun(second)
        await headset.stop()
        await host.stop()
    }

    private func expectSecondRun(_ result: NetworkTestResult) {
        #expect(result.durationSeconds > 2)
    }

    @Test func anotherHeadsetsResultDoesNotAnswerATest() async throws {
        let host = makeHost()
        await host.start()
        let first = try await pairAndConnect(host)
        let firstPeer = try #require(await host.connectedPeers.first)
        let second = try await pairAndConnect(host)
        #expect(await eventually { await host.connectedPeers.count == 2 })

        let waiting = Task { try await host.runNetworkTest(plan: NetworkTestPlan(durationSeconds: 3), peerID: firstPeer.id) }
        try await Task.sleep(for: .milliseconds(200))
        _ = try? await second.runNetworkTest(plan: NetworkTestPlan(durationSeconds: 1))
        let result = try await waiting.value
        #expect(result.durationSeconds > 2, "That's the first headset's own result")
        await first.stop()
        await second.stop()
        await host.stop()
    }

    @Test func connectionsReallyUseTLSWithThePreSharedKey() async throws {
        let key = Data(repeating: 4, count: 32)
        let parameters = SecureTransport.parameters(key: key, identity: "test")
        let listener = try NWListener(using: parameters, on: .any)
        let (ports, portSink) = AsyncStream<UInt16>.makeStream()
        let (stream, serverSink) = AsyncStream<LinkMessage>.makeStream()
        let accepted = Mutex<[SecureChannel]>([])
        listener.newConnectionHandler = { connection in
            let channel = SecureChannel(connection: connection) { event in
                if case .message(let message) = event { serverSink.yield(message) }
            }
            accepted.withLock { $0.append(channel) }
            channel.start()
        }
        listener.stateUpdateHandler = { [weak listener] state in
            if case .ready = state, let port = listener?.port?.rawValue { portSink.yield(port) }
        }
        listener.start(queue: DispatchQueue(label: "test.listener"))
        defer { listener.cancel() }

        var iterator = ports.makeAsyncIterator()
        let port = try #require(await iterator.next())
        let (ready, readySink) = AsyncStream<Void>.makeStream()
        let client = SecureChannel(
            connection: NWConnection(host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: port)), using: SecureTransport.parameters(key: key, identity: "test")),
            greeting: .ping(77)
        ) { event in
            if case .ready = event { readySink.yield() }
        }
        client.start()
        defer { client.close() }

        var readyIterator = ready.makeAsyncIterator()
        _ = await readyIterator.next()
        #expect(client.negotiatedCipherSuite == SecureTransport.cipherSuite)
        var messages = stream.makeAsyncIterator()
        #expect(await messages.next() == .ping(77))
    }

    @Test func plainTCPGetsNoConnection() async throws {
        let host = makeHost()
        await host.start()
        let headset = try await pairAndConnect(host)
        let port = try #require(await host.pairedPort)
        #expect(await host.connectedPeers.count == 1)

        // A well-formed hello with no TLS around it must be ignored.
        let hello = try LinkFraming.frame(.hello(protocolVersion: protocolVersion, role: .headset, facts: headsetFacts))
        let plain = NWConnection(host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: port)), using: .tcp)
        plain.start(queue: DispatchQueue(label: "test.plain"))
        plain.send(content: hello, completion: .contentProcessed { _ in })
        try await Task.sleep(for: .milliseconds(300))
        plain.cancel()

        #expect(await host.connectedPeers.count == 1, "Plain text never counts as connected")
        await headset.stop()
        await host.stop()
    }

    @Test func aStrangerWithAnotherKeyGetsNoConnection() async throws {
        let host = makeHost()
        await host.start()
        let headset = try await pairAndConnect(host)
        let port = try #require(await host.pairedPort)

        let strangerKeys = InMemoryKeyStore()
        let other = Data(repeating: 5, count: 32)
        try strangerKeys.save(StoredPairingKey(id: "stranger", key: other))
        let stranger = HeadsetLink(keyStore: strangerKeys, facts: headsetFacts)
        await stranger.connect(host: "127.0.0.1", port: port)
        #expect(await eventually { await stranger.state == .failed(.keyRejected) })
        #expect(await host.connectedPeers.count == 1, "A stranger never counts as connected")
        await stranger.stop()
        await headset.stop()
        await host.stop()
    }

    @Test func peersAreListedOldestFirst() async throws {
        let host = makeHost()
        await host.start()
        let first = try await pairAndConnect(host)
        let firstPeer = try #require(await host.connectedPeers.first)
        let second = try await pairAndConnect(host)
        #expect(await eventually { await host.connectedPeers.count == 2 })
        #expect(await host.connectedPeers.first == firstPeer)
        await first.stop()
        await second.stop()
        await host.stop()
    }

    @Test func forgettingOnTheHeadsetStopsRetrying() async throws {
        let host = makeHost()
        await host.start()
        let keys = InMemoryKeyStore()
        let headset = try await pairAndConnect(host, keys: keys)

        try await headset.forgetPairing()
        #expect(try keys.allKeys().isEmpty)
        #expect(await eventually { await host.connectedPeers.isEmpty })
        try await Task.sleep(for: .milliseconds(400))
        #expect(await headset.state == .notPaired)
        await headset.stop()
        await host.stop()
    }

    @Test func aFailedBrowserIsReplaced() async throws {
        let keys = InMemoryKeyStore()
        let key = Data(repeating: 6, count: 32)
        try keys.save(StoredPairingKey(id: PairingSecrets.keyID(for: key), key: key))
        let headset = HeadsetLink(keyStore: keys, facts: headsetFacts)
        await headset.start()
        await headset.startPairingSearch()
        #expect(await headset.hasPairedBrowser)
        #expect(await headset.hasPairingBrowser)

        await headset.failBrowsers()
        #expect(await !headset.hasPairedBrowser)
        #expect(await !headset.hasPairingBrowser)
        #expect(await eventually { await headset.hasPairedBrowser })
        #expect(await eventually { await headset.hasPairingBrowser })

        // Nothing comes back once the search has ended.
        await headset.stopPairingSearch()
        await headset.failBrowsers()
        try await Task.sleep(for: .seconds(2.5))
        #expect(await !headset.hasPairingBrowser)
        await headset.stop()
    }

    @Test func forgettingEndsTheBrowser() async throws {
        let keys = InMemoryKeyStore()
        let key = Data(repeating: 7, count: 32)
        try keys.save(StoredPairingKey(id: PairingSecrets.keyID(for: key), key: key))
        let headset = HeadsetLink(keyStore: keys, facts: headsetFacts)
        await headset.start()
        #expect(await headset.hasPairedBrowser)
        try await headset.forgetPairing()
        #expect(await !headset.hasPairedBrowser, "The next pairing needs a new browser to see the same Mac")
        await headset.stop()
    }

    /// A rejected key never surfaces on a Bonjour connection, so this checks the
    /// meaning given to the time limit. It uses no network.
    @Test func theLimitOnABonjourPairingMeansAnotherVersion() {
        let service = NWEndpoint.service(name: "Mac", type: LinkService.pairing, domain: "local.", interface: nil)
        let address = NWEndpoint.hostPort(host: "127.0.0.1", port: 1)
        #expect(HeadsetLink.pairingFailure(closedWith: nil, endpoint: service, tlsFinished: false) == .versionMismatch)
        #expect(HeadsetLink.pairingFailure(closedWith: nil, endpoint: service, tlsFinished: true) == .pairingTimedOut)
        #expect(HeadsetLink.pairingFailure(closedWith: nil, endpoint: address, tlsFinished: false) == .pairingTimedOut)
        #expect(HeadsetLink.pairingFailure(closedWith: .keyRejected, endpoint: address, tlsFinished: false) == .versionMismatch)
        #expect(HeadsetLink.pairingFailure(closedWith: .connectionLost, endpoint: service, tlsFinished: false) == .pairingNotOpen)
        #expect(HeadsetLink.pairingFailure(closedWith: .couldNotReach, endpoint: service, tlsFinished: false) == .couldNotReach)
    }

    /// Needs the local network, so it's off unless `VH_TEST_BONJOUR` is set.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VH_TEST_BONJOUR"] != nil))
    func pairsAndReconnectsOverBonjour() async throws {
        let name = "Test Mac \(UUID().uuidString.prefix(8))"
        let host = makeHost(options: LinkOptions(discovery: .bonjour, displayName: name))
        await host.start()
        try await host.openPairingWindow()

        let headset = HeadsetLink(keyStore: InMemoryKeyStore(), facts: headsetFacts)
        await headset.start()
        await headset.startPairingSearch()
        #expect(await eventually(seconds: 15) { await headset.discoveredMacs.contains { $0.name == name } })
        let mac = try #require(await headset.discoveredMacs.first { $0.name == name })

        try await headset.pair(with: mac, codesMatch: bothAgree(host))
        #expect(await eventually(seconds: 15) { await isConnected(headset.state) })

        await host.dropConnections()
        #expect(await eventually(seconds: 15) { await !isConnected(headset.state) })
        #expect(await eventually(seconds: 15) { await isConnected(headset.state) })

        let result = try await host.runNetworkTest(plan: shortPlan)
        expectSensible(result)
        await headset.stop()
        await host.stop()
    }

    /// Needs the local network, so it's off unless `VH_TEST_BONJOUR` is set.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VH_TEST_BONJOUR"] != nil))
    func forgetThenPairAgainOverBonjourConnects() async throws {
        let name = "Test Mac \(UUID().uuidString.prefix(8))"
        let host = makeHost(options: LinkOptions(discovery: .bonjour, displayName: name))
        await host.start()
        let headset = HeadsetLink(keyStore: InMemoryKeyStore(), facts: headsetFacts)
        await headset.start()

        for round in 1...2 {
            try await host.openPairingWindow()
            await headset.startPairingSearch()
            #expect(await eventually(seconds: 15) { await headset.discoveredMacs.contains { $0.name == name } }, "round \(round)")
            let mac = try #require(await headset.discoveredMacs.first { $0.name == name })
            try await headset.pair(with: mac, codesMatch: bothAgree(host))
            #expect(await eventually(seconds: 15) { await isConnected(headset.state) }, "round \(round)")
            if round == 1 {
                try await headset.forgetPairing()
                #expect(await eventually { await host.connectedPeers.isEmpty })
            }
        }
        await headset.stop()
        await host.stop()
    }
}

/// Keys in memory, with deletion refused for some ids, as a Mac's login
/// Keychain refuses for a key another build made.
final class StubbornKeyStore: PairingKeyStore, @unchecked Sendable {
    private let inner = InMemoryKeyStore()
    private let lock = NSLock()
    private var refused: Set<String>
    var refusing: Set<String> {
        get { lock.withLock { refused } }
        set { lock.withLock { refused = newValue } }
    }

    init(refusing: Set<String>) { refused = refusing }

    func allKeys() throws -> [StoredPairingKey] { try inner.allKeys() }
    func save(_ key: StoredPairingKey) throws { try inner.save(key) }
    func deleteKey(id: String) throws {
        if refusing.contains(id) { throw KeychainError(status: -25244) }
        try inner.deleteKey(id: id)
    }
}
