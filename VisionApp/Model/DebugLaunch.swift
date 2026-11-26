// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
#if DEBUG
import Foundation

/// Launch arguments for headless checks. None of this exists in a Release build.
///
/// - `--dump-facts`: print `HeadsetFacts` as JSON and exit.
/// - `--auto-pair <word>`: pair, saying the codes match with nobody pressing, and print link
///   state changes. The word is not used; it stays so older scripts still read.
/// - `--type-code <word>`: on the pairing screen, press "They match" by itself once the code shows.
/// - `--connect <host>:<port>`: skip Bonjour and use this address.
/// - `--run-network-test`: once connected, run the test, print JSON and exit.
/// - `--screen <name>`: show this screen whatever the link says, for screenshots
///   and test runs. One of `pairing`, `waiting`, `connected`, `sharpness`,
///   `sharpness-run`, `smoothness` or `smoothness-run`. The `-run` forms play the
///   test by themselves and print the result as JSON. `capture-viewer` also opens
///   the capture viewer's window. `remote-play` lists the PS5s that chiaki-ng's
///   core finds on the home network, and prints each change as JSON.
/// - `--sample-mac <wired|wifi>`: shown as paired and connected to a sample Mac,
///   with this Vision Pro on Ethernet or Wi-Fi and every test run, for App Store
///   screenshots. No link starts. See `ScreenshotSample`.
/// - `--platform <id>`: open this platform, such as `geforceNow`.
/// - `--simple-picture`: open with "Only what's used" on.
/// - `--multiplayer`: open as someone who plays multiplayer Mac games.
/// - `--lets-play`: with `--platform <id>`, open its Let's play dialog.
/// - `--way <route id>`: with `--platform <id>`, this way chosen, such as `ps5-asobi`.
///
/// `VH_AUTOPAIR` in the environment can hold a code, or any of these arguments
/// in one line, for when launch arguments are awkward. With `simctl`, set
/// `SIMCTL_CHILD_VH_AUTOPAIR`.
struct DebugLaunch: Sendable {
    var autoPairCode: String?
    var connect: (host: String, port: UInt16)?
    var runNetworkTest = false
    var dumpFacts = false
    var screen: String?
    /// `--pairing-sample <code|matched|stopped>`: with `--screen pairing`, the
    /// pairing screen in that state with a made-up code and Mac.
    var pairingSample: String?
    var typeCode: String?
    /// `--sample-mac`: true for Ethernet, false for Wi-Fi, nil when not asked.
    var sampleMac: Bool?
    var platform: String?
    var simplePicture = false
    var multiplayer = false
    var letsPlay = false
    var way: String?
    /// `--sample-picture flat|curved|3d|curved-3d`: colour bars in the capture viewer instead of a card.
    var samplePicture: String?
    /// `--bar-shown`: the capture viewer's bar stays shown without being looked at.
    var barShown = false
    /// `--menu-tab picture`: the tab the viewer's menu window opens on, for screenshots.
    var menuTab: String?
    /// `--sample-remote-play`: the viewer as it is for a PS5 that isn't playing, to see what it says over the picture.
    var sampleRemotePlay = false
    /// `--viewer-alone`: the main window closes once the viewer is open, for a screenshot of the viewer.
    var viewerAlone = false
    /// `--sound-place`: Sound & picture opens on where the sound sits, set to the
    /// picture's edges, for screenshots of its drawings. With `--sync-sample`.
    var soundPlace = false
    /// `--sample-playing`: with `--sample-mac`, a capture card on a Gen 2 strap
    /// showing a picture, and the Mac on a cable with its Wi-Fi off relaying the
    /// sound: the setup that played cleanly on 22 Nov 2026. For screenshots.
    var samplePlaying = false
    /// `--sample-picture-file <path>`: with `--sample-picture`, this image in
    /// place of the colour bars. For screenshots.
    var samplePictureFile: String?
    /// `--sync-sample`: the capture viewer opens its Logs with the sync test on and made-up beats.
    var syncSample = false

    static let current = DebugLaunch(
        arguments: Array(ProcessInfo.processInfo.arguments.dropFirst()),
        environment: ProcessInfo.processInfo.environment
    )

    init(arguments: [String], environment: [String: String]) {
        var tokens = arguments
        if let value = environment["VH_AUTOPAIR"], !value.isEmpty {
            tokens += value.hasPrefix("--") ? value.split(separator: " ").map(String.init) : ["--auto-pair", value]
        }

        var remaining = tokens[...]
        while let token = remaining.popFirst() {
            switch token {
            case "--dump-facts": dumpFacts = true
            case "--run-network-test": runNetworkTest = true
            case "--auto-pair": autoPairCode = remaining.popFirst()
            case "--screen": screen = remaining.popFirst()
            case "--pairing-sample": pairingSample = remaining.popFirst()
            case "--type-code": typeCode = remaining.popFirst()
            case "--connect": connect = remaining.popFirst().flatMap(Self.address)
            case "--sample-mac": sampleMac = remaining.popFirst() == "wired"
            case "--platform": platform = remaining.popFirst()
            case "--simple-picture": simplePicture = true
            case "--multiplayer": multiplayer = true
            case "--lets-play": letsPlay = true
            case "--way": way = remaining.popFirst()
            case "--sample-picture": samplePicture = remaining.popFirst()
            case "--bar-shown": barShown = true
            case "--sample-remote-play": sampleRemotePlay = true
            case "--viewer-alone": viewerAlone = true
            case "--menu-tab": menuTab = remaining.popFirst()
            case "--sync-sample": syncSample = true
            case "--sound-place": soundPlace = true
            case "--sample-playing": samplePlaying = true
            case "--sample-picture-file": samplePictureFile = remaining.popFirst()
            default: break
            }
        }
    }

    /// `host:port`, splitting at the last colon.
    private static func address(_ text: String) -> (host: String, port: UInt16)? {
        guard let colon = text.lastIndex(of: ":"), let port = UInt16(text[text.index(after: colon)...]) else { return nil }
        return (String(text[..<colon]), port)
    }

    /// True when these arguments decide how the link starts.
    var drivesLink: Bool {
        autoPairCode != nil || connect != nil
    }

    /// Unbuffered stdout, so `simctl launch --console` sees it straight away.
    /// Never pass a code or key to this.
    static func log(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    static func printJSON(_ value: some Encodable) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        log(String(decoding: data, as: UTF8.self))
    }
}
#endif
