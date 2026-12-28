// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
#if DEBUG
import AppKit
import Foundation
import RemotePlayKit
import VisionHDMICore

/// Launch arguments for headless checks. This whole file is compiled out of Release.
///
/// - `--dump-facts`: print `MacFacts` as JSON and exit.
/// - `--dump-guidance`: print guidance and the report as text, then exit.
/// - `--find-ps5`: search the home network with chiaki-ng's core for six
///   seconds, print each change in what it sees as JSON, then exit.
/// - `--remote-play`: open the trial of Remote Play (find, pair, play) in
///   place of the app's own screen.
/// - `--auto-pair <word>`: open pairing, say the codes match with nobody pressing, stay running,
///   and print link changes. The word is not used; it stays so older scripts still read.
/// - `--run-network-test`: once connected, run the network test, print the result as JSON and exit.
/// - `--listen-port <port>`: use this TCP port and the next, with no Bonjour.
/// - `--key-file <path>`: keep the long-term key in this file, so a restart can
///   reconnect by itself. Without it, debug link runs forget the key on exit.
/// - `--guide <name>`: open the one screen, for screenshots, keeping nothing:
///   `fresh`, `code` (a Vision Pro seen, so a code shows), `connected`,
///   or `platform:<ps5|xbox|macGames|geforceNow>[:<way to improve, from 0>]`.
/// - `--show-step`: the next step's box open under its pill, such as the pairing code's.
/// - `--pairing-sample <waiting|code|matched|stopped>`: with `--guide code`, the pairing box in
///   that state with a made-up code.
/// - `--settings`: Settings in the main window, listing two sample headsets.
/// - `--open-all`: every part of the open platform's panel open, and the help in the
///   next step's box, for screenshots.
/// - `--window <width>x<height>`: the window's size, for screenshots.
/// - `--scroll-bottom`: the platform's panel scrolled to its end, for screenshots.
/// - `--run-internet-test`: start the internet test once the app is up.
/// - `--multiplayer`: open as someone who plays multiplayer Mac games.
/// - `--choose-controller`: with `--guide platform:<id>`, open the controller's card.
/// - `--sample-controller`: a PS5 controller connected to this Mac, for screenshots.
/// - `--own-hardware`: open with green meaning the best with your hardware.
/// - `--sample-headset <wired|wifi>`: a connected Vision Pro (M5) with a controller,
///   on Ethernet or Wi-Fi, and every test run, for App Store screenshots.
/// - `--sample-tip`: the beer tip at £4.99 without the App Store, for its review screenshot.
/// - `--auto-test`: connect with the real pairing, run the network test and the
///   stream test after it, print both results as JSON and exit. See
///   `scripts/dev/auto-test.zsh`, which also opens the app in the Vision Pro.
/// - `--sound-line <sending|asked>`: the line that says sound is going to the
///   Vision Pro, or that it's asking, with nothing sent.
/// - `--lets-play`: with `--guide platform:<id>`, open its Let's play dialog.
/// - `--simple-picture`: with `--guide platform:<id>`, "Only what's used" on.
/// - `--sample-card-strap`: with `--sample-headset`, an Elgato 4K X on the strap
///   whose picture the viewer shows, for screenshots of the direct way.
/// - `--sound <tv|consoleHeadphones|fromMac|consoleBluetooth>`: how the game is
///   heard on a way whose sound doesn't reach the Vision Pro.
/// The cable measurement, waited for by a dump that has no app running yet.
@MainActor
private final class MeasuredLink {
    var overCable: Bool?
    var isDone = false
}

struct DebugLaunch {
    var dumpFacts = false
    var dumpGuidance = false
    var findPS5 = false
    var remotePlay = false
    var autoPairCode: String?
    var runNetworkTest = false
    var listenPort: UInt16?
    var keyFile: String?
    var guide: String?
    /// `--sample-results <mbps>`: a network result whose slowest second was this,
    /// and encode runs where only 4K falls short. Kept in memory, for screenshots.
    var sampleMbps: Double?
    /// `--rated-not-good <route ids>`: these routes were tried and weren't good
    /// enough, comma separated. Kept in memory, for screenshots.
    var ratedNotGood: [String] = []
    /// `--sample-strap`: a Gen 2 strap on port 2 by a USB 2 Anker cable, with Mac
    /// Virtual Display going over it, as seen on 4 Nov. For screenshots.
    var sampleStrap = false
    /// `--sample-history`: three network runs, on Wi-Fi with no strap, on Ethernet
    /// through a USB 2 hub with the strap on a USB 2 cable, then on Wi-Fi with a fast
    /// cable. Kept in memory, for screenshots.
    var sampleHistory = false
    /// `--sample-changes`: three changes leading to this Mac's setup now. Kept in
    /// memory, for screenshots of the one screen's last change and History.
    var sampleChanges = false
    var openAll = false
    /// `--show-step`: the next step's box open under its pill, for screenshots.
    var showStep = false
    /// `--pairing-sample <waiting|code|matched|stopped>`: with `--guide code`, the
    /// pairing box in that state with a made-up code, and no real pairing opened.
    var pairingSample: String?
    /// `--settings`: Settings in the main window, with two sample headsets, for screenshots.
    var settings = false
    var scrollBottom = false
    var runInternetTest = false
    var multiplayer = false
    var ownHardware = false
    var sampleController = false
    var chooseController = false
    var letsPlay = false
    /// `--lets-test`: the Let's test dialog open.
    var letsTest = false
    var simplePicture = false
    var sampleTip = false
    /// `--sound-line sending`: the line for sound going to the Vision Pro, with
    /// nothing sent. For screenshots.
    var soundLine: String?
    /// `--auto-test`: with the person's own pairing and saved state, wait for the
    /// Vision Pro to connect, run the network test, print its result and the
    /// stream test's that follows as JSON, then exit. Nobody has to click.
    var autoTest = false
    /// `--sample-stream`: with `--sample-headset`, a stream test result with
    /// stalls every half second, for screenshots of its picture.
    var sampleStream = false
    /// `--sample-headset`: true for Ethernet, false for Wi-Fi, nil when not asked.
    var sampleHeadset: Bool?
    var sampleCardStrap = false
    var soundWay: SoundWay?
    var windowSize: CGSize?

    static let current = DebugLaunch(arguments: CommandLine.arguments)

    init(arguments: [String]) {
        var remaining = arguments.dropFirst().makeIterator()
        while let argument = remaining.next() {
            switch argument {
            case "--dump-facts": dumpFacts = true
            case "--dump-guidance": dumpGuidance = true
            case "--find-ps5": findPS5 = true
            case "--remote-play": remotePlay = true
            case "--run-network-test": runNetworkTest = true
            case "--auto-pair": autoPairCode = remaining.next()
            case "--listen-port": listenPort = remaining.next().flatMap { UInt16($0) }
            case "--key-file": keyFile = remaining.next()
            case "--guide": guide = remaining.next()
            case "--sample-results": sampleMbps = remaining.next().flatMap(Double.init)
            case "--rated-not-good": ratedNotGood = remaining.next()?.split(separator: ",").map(String.init) ?? []
            case "--sample-strap": sampleStrap = true
            case "--sample-history": sampleHistory = true
            case "--sample-changes": sampleChanges = true
            case "--open-all": openAll = true
            case "--show-step": showStep = true
            case "--pairing-sample": pairingSample = remaining.next()
            case "--settings": settings = true
            case "--scroll-bottom": scrollBottom = true
            case "--run-internet-test": runInternetTest = true
            case "--multiplayer": multiplayer = true
            case "--own-hardware": ownHardware = true
            case "--sample-controller": sampleController = true
            case "--choose-controller": chooseController = true
            case "--lets-play": letsPlay = true
            case "--lets-test": letsTest = true
            case "--simple-picture": simplePicture = true
            case "--sample-tip": sampleTip = true
            case "--sound-line": soundLine = remaining.next()
            case "--auto-test": autoTest = true
            case "--sample-stream": sampleStream = true
            case "--sample-headset": sampleHeadset = remaining.next() == "wired"
            case "--sample-card-strap": sampleCardStrap = true
            case "--sound": soundWay = remaining.next().flatMap(SoundWay.init(rawValue:))
            case "--window":
                let sides = remaining.next()?.split(separator: "x").compactMap { Double($0) } ?? []
                if sides.count == 2 { windowSize = CGSize(width: sides[0], height: sides[1]) }
            default: break
            }
        }
    }

    /// These runs keep their state in memory, away from the person's saved results and Keychain.
    var usesLink: Bool {
        autoPairCode != nil || listenPort != nil || runNetworkTest || keyFile != nil
    }

    /// Screenshot runs mustn't change the person's saved setup either.
    var keepsStateInMemory: Bool {
        usesLink || guide != nil
    }

    /// Never the person's Keychain, because a test key doesn't belong there.
    func makeKeyStore() -> any PairingKeyStore {
        guard keepsStateInMemory else { return KeychainKeyStore() }
        return keyFile.map(DebugKeyFile.init(path:)) ?? InMemoryKeyStore()
    }

    /// Prints what was asked for and exits. Does nothing for a normal launch.
    @MainActor
    func runDumpsIfAsked() {
        guard dumpFacts || dumpGuidance || findPS5 else { return }
        _ = NSApplication.shared
        if findPS5 {
            Self.prepareOutput()
            Self.log("core: \(RemotePlay.coreVersion)")
            RemotePlay.openKeepingNothing(directory: RemotePlay.defaultDirectory)
            let finder = RemotePlayFinder()
            finder.start()
            var last: [RemotePlayConsole]?
            let end = Date().addingTimeInterval(6)
            while Date() < end, finder.isSearching {
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                if finder.view.consoles != last {
                    last = finder.view.consoles
                    Self.log("consoles", finder.view.consoles)
                }
            }
            if let failure = finder.failure { Self.log("search failed: \(failure)") }
            finder.stop()
            exit(0)
        }
        let store = CatalogueStore()
        var mac = MacDetector.detect(catalogue: store.catalogue, displayNames: MacDetector.displayNames())
        // As `AppModel.detect()` does: with the strap in and Mac Virtual Display on, measure its link.
        if mac.visionVirtualDisplayActive, mac.hasStrapCable(catalogue: store.catalogue) {
            let measured = MeasuredLink()
            let strap = store.catalogue.strap
            Task { @MainActor in
                measured.overCable = await MacDetector.virtualDisplayOverCable(strap: strap)
                measured.isDone = true
            }
            while !measured.isDone { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            mac.virtualDisplayOverCable = measured.overCable
        }
        if dumpFacts {
            print(Self.json(mac))
        }
        if dumpGuidance {
            let saved = StateFile.standard.load()
            let facts = SetupFacts(mac: mac, headset: saved.lastHeadset, answers: saved.answers, testResults: saved.testResults)
            let guidance = makeGuidance(facts: facts, catalogue: store.catalogue)
            print(Self.describe(guidance))
        }
        exit(0)
    }

    // MARK: Output

    static func prepareOutput() {
        setvbuf(stdout, nil, _IOLBF, 0)
    }

    static func log(_ line: String) {
        print(line)
        fflush(stdout)
    }

    /// One line: a label, then the value as JSON.
    static func log(_ label: String, _ value: some Encodable) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let json = (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "unreadable"
        log("\(label) \(json)")
    }

    static func finish(printing result: some Encodable) -> Never {
        log(json(result))
        exit(0)
    }

    static func fail(_ line: String) -> Never {
        log(line)
        exit(1)
    }

    private static func json(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    /// Case names only, so no code or key can ever reach the output.
    static func describe(_ state: LinkState) -> String {
        switch state {
        case .notPaired: "notPaired"
        case .searching: "searching"
        case .connecting: "connecting"
        case .connected(let peer): "connected \(peer.name)"
        case .failed(let failure): "failed \(failure.rawValue)"
        }
    }

    private static func describe(_ guidance: Guidance) -> String {
        var lines = ["Guidance version: \(guidance.catalogueVersion)", ""]
        lines.append("Next step: \(guidance.nextStep.title)")
        lines.append("  \(guidance.nextStep.explanation)")
        if !guidance.nextStep.routeIDs.isEmpty {
            lines.append("  Routes: \(guidance.nextStep.routeIDs.joined(separator: ", "))")
        }
        if let purchase = guidance.nextStep.purchase {
            lines.append("  Buy: \(purchase.title)\(purchase.price.map { ", \($0)" } ?? "")")
        }

        lines += ["", "Ready now"]
        lines += guidance.readyNow.isEmpty ? ["  Nothing yet"] : guidance.readyNow.map { "  \($0.route.title) [\($0.evidenceLabel)]" }

        lines += ["", "Needs something"]
        lines += guidance.needsSomething.map { "  \($0.route.title): \($0.missing.joined(separator: ", "))" }

        lines += ["", "Notes"]
        lines += guidance.notes.isEmpty ? ["  None"] : guidance.notes.flatMap { note in
            var text = ["  [\(note.severity.rawValue)] \(note.title)", "    \(note.explanation)"]
            if let detail = note.detail { text.append("    \(detail)") }
            if let evidence = note.evidenceLabel { text.append("    \(evidence)") }
            return text
        }

        lines += ["", "Ladder"]
        lines += guidance.ladder.map { "  \($0.statusLabel): \($0.rung.title)" }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}

/// Long-term keys in a file only the person can read, for `--key-file`.
struct DebugKeyFile: PairingKeyStore {
    let path: String

    private func load() throws -> [String: Data] {
        guard let data = FileManager.default.contents(atPath: path) else { return [:] }
        return try JSONDecoder().decode([String: Data].self, from: data)
    }

    private func store(_ keys: [String: Data]) throws {
        try JSONEncoder().encode(keys).write(to: URL(filePath: path), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }

    func allKeys() throws -> [StoredPairingKey] {
        try load().map { StoredPairingKey(id: $0.key, key: $0.value) }
    }

    func save(_ key: StoredPairingKey) throws {
        var keys = try load()
        keys[key.id] = key.key
        try store(keys)
    }

    func deleteKey(id: String) throws {
        var keys = try load()
        keys[id] = nil
        try store(keys)
    }
}
extension DebugLaunch {
    /// `--window`: sizes the window once it's up.
    @MainActor
    func sizeWindowIfAsked() async {
        guard let windowSize else { return }
        try? await Task.sleep(for: .milliseconds(300))
        for window in NSApp.windows where window.isVisible {
            window.setContentSize(windowSize)
        }
    }
}
#endif
