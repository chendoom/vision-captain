// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Synchronization

// The catalogue is the live data: everything that could change without a new
// rule. It's read-only data, never code. See `CatalogueStore` for how a copy is
// chosen and refreshed.

/// How sure we are about a claim.
public enum Evidence: String, Decodable, Sendable, CaseIterable {
    /// Apple or a vendor documents it.
    case documented
    /// Users or a vendor's claim.
    case reported
    case untested
    /// This project has run it.
    case tested
}

/// Thrown for a catalogue link that isn't https. It rejects the whole file.
struct InsecureCatalogueLink: Error {
    let link: String
}

/// Thrown for a value this build doesn't know. Only that entry is skipped.
struct SkipEntry: Error {}

/// Skips an entry that throws `SkipEntry`, and lets every other error through.
struct Lossy<Element: Decodable>: Decodable {
    let value: Element?

    init(from decoder: any Decoder) throws {
        do {
            value = try Element(from: decoder)
        } catch is SkipEntry {
            value = nil
        }
    }
}

/// Where the person does a step, so a guided screen can say where to look.
public enum StepPlace: String, Sendable, CaseIterable {
    case mac, headset
    /// Both the Mac and the headset.
    case both
    /// The PS5 or Xbox.
    case console
}

/// A web link from the catalogue. It can only hold an https address with a host,
/// so every link in a decoded catalogue is safe to open.
public struct SecureLink: Decodable, Sendable, Hashable {
    public let url: URL

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let url = URL(string: raw), url.scheme?.lowercased() == "https", url.host()?.isEmpty == false else {
            throw InsecureCatalogueLink(link: raw)
        }
        self.url = url
    }
}

public struct Route: Decodable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        /// Other tools do the work.
        case guide
        /// Our own code does the work.
        case builtIn
        /// Not built, so never ready.
        case planned
    }

    public enum Need: String, Sendable, CaseIterable {
        case mac, headset, ps5, xbox, captureCard, strapGen2

        /// Only the person can say if they own one of these.
        public var isConsole: Bool { self == .ps5 || self == .xbox }
    }

    public enum Check: String, Sendable, CaseIterable {
        case macVirtualDisplayActive, captureCardPresent, headsetPaired, askPerson
        /// Ticks when this Mac sees the Vision Pro on a Developer Strap's cable.
        case strapConnected
        /// Ticks when this Mac measures Mac Virtual Display's picture going over that cable.
        case virtualDisplayOverCable
        /// Ticks when the Vision Pro says it's on Ethernet, through an adapter in the strap.
        case headsetOnEthernet
    }

    public struct Step: Sendable, Equatable {
        public let text: String
        public let link: SecureLink?
        public let check: Check?
        /// Where it's done. Nil when it could be anywhere, such as "play for a while".
        public let place: StepPlace?
    }

    public let id: String
    public let title: String
    public let summary: String
    /// What it's for.
    public let sources: [PlayTarget]
    public let level: Int
    public let kind: Kind
    public let needs: [Need]
    public let picture: String
    public let sound: String
    public let lag: String
    public let cost: String
    public let evidence: Evidence
    /// Replaces the general evidence label where that would claim too much, such
    /// as a maker's claim that no user has reported.
    public let evidenceNote: String?
    public let warnings: [String]
    public let steps: [Step]
    public let sourcesOfClaim: [SecureLink]
    /// How well this route suits the setup, judged from the tests. The first
    /// rule that applies is the one shown.
    public let fit: [AdviceRule]
    /// The settings to choose for this setup. Every rule that applies is shown.
    public let bestSettings: [AdviceRule]
    /// How this way joins things up, when it differs from its tier's, such as a
    /// cable where the tier draws Wi-Fi. What the tier needs still comes from the tier.
    public let diagram: TierDiagram?
    /// Where the game controller connects on this way, and how.
    public let controller: ControllerLink?
    /// What to do to start playing once everything's ready.
    public let play: PlayGuide?

    /// The key for a step in `PersonAnswers.confirmedSteps`.
    public func stepKey(_ index: Int) -> String { "\(id)/\(index)" }

    /// False for a way played with the Vision Pro alone, such as a capture card
    /// on its strap or Vision Captain's own Remote Play: nothing about it waits for the Mac (decided 19 Nov 2026).
    public var usesMac: Bool { needs.contains(.mac) }

    private enum CodingKeys: String, CodingKey {
        case id, title, summary, sources, level, kind, needs, picture, sound, lag, cost, evidence, evidenceNote, warnings, steps, sourcesOfClaim
        case fit, bestSettings, diagram, controller, play
    }

    private struct RawStep: Decodable {
        let text: String
        let link: SecureLink?
        let check: String?
        let place: String?
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        // A value from the future skips this route. These come first, so a route
        // this build can't read is skipped whatever else it holds.
        func known<T>(_ raw: String, _ make: (String) -> T?) throws -> T {
            guard let value = make(raw) else { throw SkipEntry() }
            return value
        }
        kind = try known(c.decode(String.self, forKey: .kind), Kind.init(rawValue:))
        evidence = try known(c.decode(String.self, forKey: .evidence), Evidence.init(rawValue:))
        needs = try c.decode([String].self, forKey: .needs).map { try known($0, Need.init(rawValue:)) }
        sources = try c.decode([String].self, forKey: .sources).map { try known($0, PlayTarget.init(rawValue:)) }
        let rawSteps = try c.decode([RawStep].self, forKey: .steps)
        steps = try rawSteps.map { step in
            let check = try step.check.map { try known($0, Check.init(rawValue:)) }
            // A place from the future only loses the "where" line, not the step.
            return Step(text: step.text, link: step.link, check: check, place: step.place.flatMap(StepPlace.init(rawValue:)))
        }

        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        summary = try c.decode(String.self, forKey: .summary)
        level = try c.decode(Int.self, forKey: .level)
        picture = try c.decode(String.self, forKey: .picture)
        sound = try c.decode(String.self, forKey: .sound)
        lag = try c.decode(String.self, forKey: .lag)
        cost = try c.decode(String.self, forKey: .cost)
        evidenceNote = try c.decodeIfPresent(String.self, forKey: .evidenceNote)
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
        sourcesOfClaim = try c.decodeIfPresent([SecureLink].self, forKey: .sourcesOfClaim) ?? []
        fit = try c.decodeIfPresent([AdviceRule].self, forKey: .fit) ?? []
        bestSettings = try c.decodeIfPresent([AdviceRule].self, forKey: .bestSettings) ?? []
        // One this build can't draw loses only the picture.
        diagram = (try? c.decodeIfPresent(TierDiagram.self, forKey: .diagram)) ?? nil
        // One this build can't place loses only the controller's line.
        controller = (try? c.decodeIfPresent(ControllerLink.self, forKey: .controller)) ?? nil
        play = (try? c.decodeIfPresent(PlayGuide.self, forKey: .play)) ?? nil
    }
}

/// A line of advice that applies when the tests found what it asks for. Every
/// condition it names must hold. One with no conditions always applies.
public struct AdviceRule: Decodable, Sendable, Equatable {
    /// May use `{value}` for the network's slowest second in Mbps, and `{encode}`
    /// for the largest size this Mac sent in time.
    public let text: String
    /// A shorter form for a tile. Falls back to `text`.
    public let short: String?
    public let place: StepPlace?
    /// For a fit line: true when the setup gets the best this route offers. For
    /// spending: true when the tests say it would help.
    public let isPerfect: Bool
    /// `reported` for a claim only others have made, or `waiting` for "not yet".
    /// Without it, `isPerfect` decides between good and short.
    public let mark: AdviceMark
    public let minNetworkMbps: Double?
    public let belowNetworkMbps: Double?
    /// A size name from the encode test, such as `4K`.
    public let encodePasses: String?
    public let encodeFails: String?
    /// Applies only while the network test hasn't been run.
    public let noNetworkResult: Bool
    public let noEncodeResult: Bool
    /// Applies only while Mac Virtual Display is, or isn't, showing.
    public let virtualDisplayShowing: Bool?
    /// Applies only while the Vision Pro is, or isn't, on Ethernet through the strap.
    public let headsetOnEthernet: Bool?
    /// Applies only while the strap's link is, or isn't, slow, such as USB 2 speed.
    public let strapSlow: Bool?
    /// Mac Virtual Display was measured going over the strap's cable (true) or Wi-Fi (false).
    /// A rule with either never applies while it hasn't been measured.
    public let virtualDisplayOverCable: Bool?
    /// The strap's cable is plugged into this Mac.
    public let strapOnMac: Bool?

    private enum CodingKeys: String, CodingKey {
        case text, short, place, isPerfect, mark, minNetworkMbps, belowNetworkMbps, encodePasses, encodeFails
        case noNetworkResult, noEncodeResult, virtualDisplayShowing, headsetOnEthernet, strapSlow, virtualDisplayOverCable, strapOnMac
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        short = try c.decodeIfPresent(String.self, forKey: .short)
        place = try c.decodeIfPresent(String.self, forKey: .place).flatMap(StepPlace.init(rawValue:))
        isPerfect = try c.decodeIfPresent(Bool.self, forKey: .isPerfect) ?? false
        // An unknown mark from a newer catalogue falls back to the plain light.
        let named = try c.decodeIfPresent(String.self, forKey: .mark).flatMap(AdviceMark.init(rawValue:))
        mark = named ?? (isPerfect ? .good : .short)
        minNetworkMbps = try c.decodeIfPresent(Double.self, forKey: .minNetworkMbps)
        belowNetworkMbps = try c.decodeIfPresent(Double.self, forKey: .belowNetworkMbps)
        encodePasses = try c.decodeIfPresent(String.self, forKey: .encodePasses)
        encodeFails = try c.decodeIfPresent(String.self, forKey: .encodeFails)
        noNetworkResult = try c.decodeIfPresent(Bool.self, forKey: .noNetworkResult) ?? false
        noEncodeResult = try c.decodeIfPresent(Bool.self, forKey: .noEncodeResult) ?? false
        virtualDisplayShowing = try c.decodeIfPresent(Bool.self, forKey: .virtualDisplayShowing)
        headsetOnEthernet = try c.decodeIfPresent(Bool.self, forKey: .headsetOnEthernet)
        strapSlow = try c.decodeIfPresent(Bool.self, forKey: .strapSlow)
        virtualDisplayOverCable = try c.decodeIfPresent(Bool.self, forKey: .virtualDisplayOverCable)
        strapOnMac = try c.decodeIfPresent(Bool.self, forKey: .strapOnMac)
    }
}

public struct Purchase: Decodable, Sendable, Equatable, Identifiable {
    public enum Condition: String, Sendable {
        case always, encodeTestFailed
    }

    public let id: String
    public let title: String
    public let reason: String
    /// What it opens up, in plain words.
    public let unlocks: [String]
    /// Which route needs this purchase meets.
    public let provides: [Route.Need]
    public let when: Condition
    /// A plain phrase. Only quoted where the catalogue has real evidence.
    public let price: String?
    public let warnings: [String]
    public let link: SecureLink?
    /// How sure we are that it does what it says. Spending money needs this most.
    public let evidence: Evidence?
    /// For a purchase that provides no route need: the routes it would really help.
    public let helpsRoutes: [String]

    private enum CodingKeys: String, CodingKey {
        case id, title, reason, unlocks, provides, when, price, warnings, link, evidence, helpsRoutes
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let when = Condition(rawValue: try c.decode(String.self, forKey: .when)) else { throw SkipEntry() }
        self.when = when
        provides = try c.decode([String].self, forKey: .provides).map {
            guard let need = Route.Need(rawValue: $0) else { throw SkipEntry() }
            return need
        }
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        reason = try c.decode(String.self, forKey: .reason)
        unlocks = try c.decodeIfPresent([String].self, forKey: .unlocks) ?? []
        price = try c.decodeIfPresent(String.self, forKey: .price)
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
        link = try c.decodeIfPresent(SecureLink.self, forKey: .link)
        evidence = try c.decodeIfPresent(String.self, forKey: .evidence).flatMap(Evidence.init(rawValue:))
        helpsRoutes = try c.decodeIfPresent([String].self, forKey: .helpsRoutes) ?? []
    }
}

/// One path on the PS5 ladder.
public struct LadderRung: Decodable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let summary: String
    /// What it costs, as a plain phrase.
    public let buy: String
    public let evidence: Evidence
    public let routes: [String]
    /// A few words for a tier card. Falls back to `title`.
    public let shortTitle: String?
    /// What this tier gets you, in a few words.
    public let quality: String?
    /// What it takes, in a few words, such as "Free" or "A capture card".
    public let cost: String?
    /// What gets harder going up to it, said wherever it's offered, such as
    /// sound on a card straight into the Vision Pro (decided 18 Nov 2026).
    public let caveat: String?
    /// For a quality tier within one route, such as a GeForce NOW quality: the
    /// network's slowest second must reach this. Such tiers place the person by
    /// the network test, not by what they own.
    public let minNetworkMbps: Double?
    /// What this tier uses, from the source to the headset. Nil when the file
    /// has none, or one this build can't read.
    public let diagram: TierDiagram?

    private enum CodingKeys: String, CodingKey {
        case id, title, summary, buy, evidence, routes, shortTitle, quality, cost, caveat, minNetworkMbps, diagram
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let evidence = Evidence(rawValue: try c.decode(String.self, forKey: .evidence)) else { throw SkipEntry() }
        self.evidence = evidence
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        summary = try c.decode(String.self, forKey: .summary)
        buy = try c.decode(String.self, forKey: .buy)
        routes = try c.decode([String].self, forKey: .routes)
        shortTitle = try c.decodeIfPresent(String.self, forKey: .shortTitle)
        quality = try c.decodeIfPresent(String.self, forKey: .quality)
        cost = try c.decodeIfPresent(String.self, forKey: .cost)
        caveat = try c.decodeIfPresent(String.self, forKey: .caveat)
        minNetworkMbps = try c.decodeIfPresent(Double.self, forKey: .minNetworkMbps)
        // A diagram from the future only loses the diagram, not the tier.
        diagram = (try? c.decodeIfPresent(TierDiagram.self, forKey: .diagram)) ?? nil
    }
}

public enum NoteSeverity: String, Decodable, Sendable {
    case good, info, warning
}

/// The wording of one note. The rule that decides when it applies is in code,
/// and finds the note by `id`. Any text may use `{value}` for one number.
public struct NoteText: Decodable, Sendable, Equatable, Identifiable {
    public let id: String
    public let severity: NoteSeverity
    public let title: String
    public let explanation: String
    /// Secondary text. This is where numbers go.
    public let detail: String?
    /// Set when the note isn't confirmed, so the app can say so.
    public let evidence: Evidence?

    private enum CodingKeys: String, CodingKey {
        case id, severity, title, explanation, detail, evidence
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let severity = NoteSeverity(rawValue: try c.decode(String.self, forKey: .severity)) else { throw SkipEntry() }
        self.severity = severity
        if let raw = try c.decodeIfPresent(String.self, forKey: .evidence) {
            guard let evidence = Evidence(rawValue: raw) else { throw SkipEntry() }
            self.evidence = evidence
        } else {
            evidence = nil
        }
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        explanation = try c.decode(String.self, forKey: .explanation)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
    }
}

/// What to do to start playing a way once everything's ready, such as opening
/// a game in Steam, in order, and the Mac apps worth offering to open.
public struct PlayGuide: Decodable, Sendable, Equatable {
    /// A button that starts the game, such as GeForce NOW's site in Safari.
    public struct Link: Decodable, Sendable, Equatable {
        public let title: String
        public let url: SecureLink
    }

    public let steps: [String]
    /// Mac apps to offer to open, by bundle ID, such as Steam's. Only those
    /// installed are offered.
    public let macApps: [String]
    /// Where the game starts: on the Mac, or in the Vision Pro, as GeForce NOW does in Safari.
    public let startsOn: StepPlace
    /// Opened from the Vision Pro, for a way that starts there.
    public let link: Link?
    /// Whether it plays in Vision Captain's own capture viewer, in the Vision Pro.
    public let viewer: Bool
    /// Whether Vision Captain plays it itself, by Remote Play, in the Vision Pro,
    /// as it does a PS5. The game's sound comes with the stream, so unlike
    /// `viewer` it has no sound part and needs no Mac (decided 25 Nov 2026).
    public let remotePlay: Bool
    /// Where to get its Mac app, offered on the Mac while none of `macApps` is
    /// installed, such as Sony's PS Remote Play (decided 18 Nov 2026).
    public let macDownload: Link?

    private enum CodingKeys: String, CodingKey { case steps, macApps, startsOn, link, viewer, remotePlay, macDownload }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        steps = try c.decode([String].self, forKey: .steps)
        macApps = try c.decodeIfPresent([String].self, forKey: .macApps) ?? []
        startsOn = try c.decodeIfPresent(String.self, forKey: .startsOn).flatMap(StepPlace.init(rawValue:)) ?? .mac
        link = try c.decodeIfPresent(Link.self, forKey: .link)
        viewer = try c.decodeIfPresent(Bool.self, forKey: .viewer) ?? false
        remotePlay = try c.decodeIfPresent(Bool.self, forKey: .remotePlay) ?? false
        macDownload = try c.decodeIfPresent(Link.self, forKey: .macDownload)
    }
}

/// Where a way's game controller connects: the Vision Pro, the Mac, or the
/// console itself, and how, such as Bluetooth or USB.
public struct ControllerLink: Decodable, Sendable, Equatable {
    public enum To: String, Decodable, Sendable {
        case headset, mac, console
    }

    public let to: To
    /// Such as "Bluetooth".
    public let by: String
}

/// Every limit the rules use.
public struct Thresholds: Decodable, Sendable, Equatable {
    public let mbpsFor1080p: Double
    /// Optional in the file, so a catalogue from before 1440p was tested still decodes.
    public let mbpsFor1440p: Double
    public let mbpsFor4K: Double
    public let frameTimeMs: Double
    public let forcedDisplayRateHz: Double
    public let displayRateToleranceHz: Double
    public let captureUsbMbpsFor4K60: Int
    /// A capture card's USB link this fast or faster is green: 5 Gbps gives 1080p
    /// and 1440p at 60 and 4K at 30, and played sharp (18 Nov 2026). Optional in the file.
    public let captureUsbMbpsGood: Int
    public let encodeDroppedFramesAllowed: Int
    /// An Ethernet link this fast or faster is as good as it gets. Optional in the file.
    public let ethernetGoodMbps: Int
    /// The internet's delay while busy, at or under which online play is as good
    /// as it gets. Optional in the file.
    public let internetGoodBusyDelayMs: Double

    private enum CodingKeys: String, CodingKey {
        case mbpsFor1080p, mbpsFor1440p, mbpsFor4K, frameTimeMs, forcedDisplayRateHz, displayRateToleranceHz
        case captureUsbMbpsFor4K60, captureUsbMbpsGood, encodeDroppedFramesAllowed, ethernetGoodMbps, internetGoodBusyDelayMs
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mbpsFor1080p = try c.decode(Double.self, forKey: .mbpsFor1080p)
        mbpsFor4K = try c.decode(Double.self, forKey: .mbpsFor4K)
        // Halfway between, by pixel count, when the file doesn't say.
        mbpsFor1440p = try c.decodeIfPresent(Double.self, forKey: .mbpsFor1440p) ?? (mbpsFor1080p * 16 / 9).rounded()
        frameTimeMs = try c.decode(Double.self, forKey: .frameTimeMs)
        forcedDisplayRateHz = try c.decode(Double.self, forKey: .forcedDisplayRateHz)
        displayRateToleranceHz = try c.decode(Double.self, forKey: .displayRateToleranceHz)
        captureUsbMbpsFor4K60 = try c.decode(Int.self, forKey: .captureUsbMbpsFor4K60)
        captureUsbMbpsGood = try c.decodeIfPresent(Int.self, forKey: .captureUsbMbpsGood) ?? 5_000
        encodeDroppedFramesAllowed = try c.decode(Int.self, forKey: .encodeDroppedFramesAllowed)
        ethernetGoodMbps = try c.decodeIfPresent(Int.self, forKey: .ethernetGoodMbps) ?? 1_000
        internetGoodBusyDelayMs = try c.decodeIfPresent(Double.self, forKey: .internetGoodBusyDelayMs) ?? 60
    }
}

public struct HeadsetEntry: Decodable, Sendable, Equatable {
    public let identifier: String
    public let model: HeadsetModel
    public let name: String
}

public struct KnownCaptureCard: Decodable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// A device whose name contains any of these is this card.
    public let matchNames: [String]
    public let evidence: Evidence
    public let quirks: [String]
    public let sourcesOfClaim: [SecureLink]
    /// Who ran it with this app, such as "Chendoom", so others know it
    /// worked (decided 21 Nov 2026). Nil when nobody has yet.
    public let testedBy: String?
    /// What they ran it with, and anything it took.
    public let testedNote: String?
}

/// A USB capture stick that has carried a console's sound through a Mac to
/// the Vision Pro. Its picture isn't used.
public struct TestedSoundStick: Decodable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let matchNames: [String]
    public let testedBy: String
    public let testedNote: String?
}

public struct CaptureCardTable: Decodable, Sendable, Equatable {
    public let known: [KnownCaptureCard]
    /// Sticks known to work for sound in the Mac. Absent in older catalogues.
    public let soundSticks: [TestedSoundStick]?
    /// Model ID prefixes of personal devices, such as `iPhone`.
    public let personalModelPrefixes: [String]
    /// Names of video devices that aren't capture cards, such as webcams.
    public let notCaptureCards: [String]
}

/// Links to the other app, once they exist. Nil means it isn't published yet.
public struct CompanionApps: Decodable, Sendable, Equatable {
    public let mac: SecureLink?
    public let headset: SecureLink?
}

/// The shape of the headset and encode tests. Every value here is held in range
/// when it's read, and the catalogue check rejects a file outside the limits.
public struct TestSettings: Decodable, Sendable, Equatable {
    public struct Sharpness: Decodable, Sendable, Equatable {
        public let minimumWidthDegrees: Double
        public let maximumWidthDegrees: Double
        public let startingWidthDegrees: Double
        public let distanceMeters: Double

        static let limits: [String: ClosedRange<Double>] = [
            "minimumWidthDegrees": 10...170,
            "maximumWidthDegrees": 10...170,
            "startingWidthDegrees": 10...170,
            "distanceMeters": 1...20,
        ]

        public init(minimumWidthDegrees: Double = 40, maximumWidthDegrees: Double = 110, startingWidthDegrees: Double = 70, distanceMeters: Double = 3) {
            self.minimumWidthDegrees = minimumWidthDegrees
            self.maximumWidthDegrees = maximumWidthDegrees
            self.startingWidthDegrees = startingWidthDegrees
            self.distanceMeters = distanceMeters
        }

        public init(from decoder: any Decoder) throws {
            let values = try SettingValues(decoder, limits: Self.limits)
            let standard = Sharpness()
            let low = values.number("minimumWidthDegrees") ?? standard.minimumWidthDegrees
            let high = values.number("maximumWidthDegrees") ?? standard.maximumWidthDegrees
            minimumWidthDegrees = min(low, high)
            maximumWidthDegrees = max(low, high)
            startingWidthDegrees = (minimumWidthDegrees...maximumWidthDegrees).clamping(values.number("startingWidthDegrees") ?? standard.startingWidthDegrees)
            distanceMeters = values.number("distanceMeters") ?? standard.distanceMeters
        }

        public var widthRange: ClosedRange<Double> { minimumWidthDegrees...maximumWidthDegrees }
    }

    public struct Smoothness: Decodable, Sendable, Equatable {
        /// The rate measurement must run for at least 3 seconds.
        public let measureSeconds: Double
        /// Time for the display to change before measuring it.
        public let settleSeconds: Double
        public let requestedRateHz: Double

        static let limits: [String: ClosedRange<Double>] = [
            "measureSeconds": 3...30,
            "settleSeconds": 0...10,
            "requestedRateHz": 60...240,
        ]

        public init(measureSeconds: Double = 4, settleSeconds: Double = 1, requestedRateHz: Double = 120) {
            self.measureSeconds = measureSeconds
            self.settleSeconds = settleSeconds
            self.requestedRateHz = requestedRateHz
        }

        public init(from decoder: any Decoder) throws {
            let values = try SettingValues(decoder, limits: Self.limits)
            let standard = Smoothness()
            measureSeconds = values.number("measureSeconds") ?? standard.measureSeconds
            settleSeconds = values.number("settleSeconds") ?? standard.settleSeconds
            requestedRateHz = values.number("requestedRateHz") ?? standard.requestedRateHz
        }
    }

    public struct Encode: Decodable, Sendable, Equatable {
        /// Left out of the result, because an encoder is slow for its first moments.
        public let warmUpSeconds: Int
        public let measuredSeconds: Int
        /// Pictures drawn in advance. Each 4K one holds about 12 MB.
        public let frameCount: Int

        static let limits: [String: ClosedRange<Double>] = [
            "warmUpSeconds": 0...10,
            "measuredSeconds": 1...30,
            "frameCount": 10...60,
        ]

        public init(warmUpSeconds: Int = 1, measuredSeconds: Int = 4, frameCount: Int = 30) {
            self.warmUpSeconds = warmUpSeconds
            self.measuredSeconds = measuredSeconds
            self.frameCount = frameCount
        }

        public init(from decoder: any Decoder) throws {
            let values = try SettingValues(decoder, limits: Self.limits)
            let standard = Encode()
            warmUpSeconds = values.number("warmUpSeconds").map { Int($0) } ?? standard.warmUpSeconds
            measuredSeconds = values.number("measuredSeconds").map { Int($0) } ?? standard.measuredSeconds
            frameCount = values.number("frameCount").map { Int($0) } ?? standard.frameCount
        }
    }

    public let sharpness: Sharpness
    public let smoothness: Smoothness
    public let encode: Encode

    public init(sharpness: Sharpness = Sharpness(), smoothness: Smoothness = Smoothness(), encode: Encode = Encode()) {
        self.sharpness = sharpness
        self.smoothness = smoothness
        self.encode = encode
    }

    /// Values a file can hold, by section and key.
    static let limits = ["sharpness": Sharpness.limits, "smoothness": Smoothness.limits, "encode": Encode.limits]

    private enum CodingKeys: String, CodingKey {
        case sharpness, smoothness, encode
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sharpness = try c.decodeIfPresent(Sharpness.self, forKey: .sharpness) ?? Sharpness()
        smoothness = try c.decodeIfPresent(Smoothness.self, forKey: .smoothness) ?? Smoothness()
        encode = try c.decodeIfPresent(Encode.self, forKey: .encode) ?? Encode()
    }
}

/// Numbers from one settings section, each held to its limit.
private struct SettingValues {
    private let raw: [String: Double]
    private let limits: [String: ClosedRange<Double>]

    init(_ decoder: any Decoder, limits: [String: ClosedRange<Double>]) throws {
        raw = try decoder.singleValueContainer().decode([String: Double].self)
        self.limits = limits
    }

    func number(_ key: String) -> Double? {
        guard let value = raw[key], let range = limits[key] else { return nil }
        return range.clamping(value)
    }
}

public struct UpdateNotice: Decodable, Sendable, Equatable {
    public let title: String
    public let message: String
    public let link: SecureLink?
}

/// Short phrases the rules use. They're all required, so a file missing one is
/// rejected as a whole and the app keeps what it has.
public struct Wording: Decodable, Sendable, Equatable {
    public struct EvidenceLabels: Decodable, Sendable, Equatable {
        public let documented: String
        public let reported: String
        public let untested: String
        public let tested: String
    }

    public struct NeedLabels: Decodable, Sendable, Equatable {
        public let mac: String
        public let headset: String
        public let ps5: String
        public let xbox: String
        public let captureCard: String
        public let strapGen2: String
    }

    public struct PlayTargetLabels: Decodable, Sendable, Equatable {
        public let ps5: String
        public let xbox: String
        public let macGames: String
        /// Optional, so a catalogue from before GeForce NOW was added still decodes.
        public let geforceNow: String?
    }

    public struct LadderLabels: Decodable, Sendable, Equatable {
        public let done: String
        /// A rung behind the person that they skipped, because hardware they own
        /// put them further up. It's no tick: they may still want to try it.
        public let notTried: String
        public let youAreHere: String
        public let next: String
        public let later: String
    }

    /// Words for a button beside something a route needs.
    public struct OwnershipLabels: Decodable, Sendable, Equatable {
        public let mac: String
        public let headset: String
        public let ps5: String
        public let xbox: String
        public let captureCard: String
        public let strapGen2: String
    }

    /// What a step's automatic check found.
    public struct CheckNotes: Decodable, Sendable, Equatable {
        public let macDisplayPassed: String
        public let macDisplayNotYet: String
        /// With no Mac paired, this app can't see the display at all.
        public let macDisplayNoMac: String
        public let cardPassed: String
        public let cardNotYet: String
        public let pairedPassed: String
        public let pairedNotYet: String
    }

    public struct NextStepWords: Decodable, Sendable, Equatable {
        public let tryFirstTitle: String
        public let tryFirstExplanation: String
        public let tryRouteTitle: String
        public let tryRouteExplanation: String
        public let buyTitle: String
        public let allSetTitle: String
        public let allSetExplanation: String
        public let chooseTitle: String
        public let chooseExplanation: String
        public let askOwnTitle: String
        public let askOwnExplanation: String
        public let dontHaveOne: String
        public let alsoTry: String
    }

    public let evidence: EvidenceLabels
    public let needs: NeedLabels
    public let playTargets: PlayTargetLabels
    public let ladderStatus: LadderLabels
    public let nextStep: NextStepWords
    public let ownership: OwnershipLabels
    public let checkNotes: CheckNotes
    /// Words on the apps' screens, by `ScreenText` raw value.
    public let screens: [String: String]
    public let notBuiltYet: String
    public let unknownHeadset: String
    /// Optional, so a catalogue from before this existed still decodes.
    public let simulatorHeadset: String?
    public let guidanceUpdated: String
    public let guidanceBuiltIn: String
    public let networkTestTip: String
    public let reportLeftOut: String
    /// By `LinkFailure` raw value.
    public let linkFailures: [String: String]
    public let linkFailureFallback: String

    public func label(for evidence: Evidence) -> String {
        switch evidence {
        case .documented: self.evidence.documented
        case .reported: self.evidence.reported
        case .untested: self.evidence.untested
        case .tested: self.evidence.tested
        }
    }

    public func label(for need: Route.Need) -> String {
        switch need {
        case .mac: needs.mac
        case .headset: needs.headset
        case .ps5: needs.ps5
        case .xbox: needs.xbox
        case .captureCard: needs.captureCard
        case .strapGen2: needs.strapGen2
        }
    }

    public func label(for target: PlayTarget) -> String {
        switch target {
        case .ps5: playTargets.ps5
        case .xbox: playTargets.xbox
        case .macGames: playTargets.macGames
        case .geforceNow: playTargets.geforceNow ?? "GeForce NOW"
        }
    }

    /// Such as "I have a PS5".
    public func ownershipLabel(for need: Route.Need) -> String {
        switch need {
        case .mac: ownership.mac
        case .headset: ownership.headset
        case .ps5: ownership.ps5
        case .xbox: ownership.xbox
        case .captureCard: ownership.captureCard
        case .strapGen2: ownership.strapGen2
        }
    }
}

/// Wording on the apps' screens that may need fixing after real use. It's kept in
/// the catalogue, so a fix needs no release. A test checks each one is in the file.
public enum ScreenText: String, CaseIterable, Sendable {
    case yourMac
    case networkOfflineMeaning
    case captureCardExplainer, strapExplainer
    case pairingCodeHelp
    case pairingHeadsetStepPrompt, pairingStillLooking, openSettings
    case sharpnessWouldNotOpen, smoothnessRateRefused
    case updateChecksMac, updateChecksHeadset
    // Where to look, on the next step across the top. `placeConsole` takes the console's name.
    case placeMac, placeHeadset, placeBoth, placeConsole
    // The code's countdown.
    case setupCodeNewIn
    // The line that opens the next step's help in place, when it doesn't name its own.
    case stepHelpTitle
    // The connection badge, before the Vision Pro connects.
    case homeNotConnected
    // The Mac's and the Vision Pro's own tests.
    case checkEncodeTitle, checkEncodeText
    case checkSharpnessTitle, checkSharpnessText, checkSmoothnessTitle, checkSmoothnessText
    // The headset app, which only points back to the Mac.
    case headsetFollowMac, headsetBackToPlatforms, headsetLooking, headsetLookingHelp
    case headsetTypeCode, headsetReconnecting, headsetWaitingForMac, headsetMacAsked, headsetTestDone
    // One light per picture size. These take `{value}` and `{need}`.
    case levelNetworkPass, levelNetworkFail
    case levelEncodePass, levelEncodeSlow, levelEncodeDropped
    case whyNetworkHeadsetWifi, whyNetworkBothWifi
    // The picture of the Mac, the router and the Vision Pro.
    case netRouter, netHeadsetLinked
    case netEthernet, netEthernetGood, netEthernetSlow, netEthernetUnknownSpeed
    case netWifi, netWifiBetter, netWifi6, netWifi24, netOffline
    case netHeadsetWifi, netHeadsetWired, netNotTested, netTestStale
    case netCarries4K, netCarries1440p, netCarries1080p, netTooSlow
    case netVirtualDisplay, netVirtualDisplayOn, netVirtualDisplayOff
    // The Vision Pro on Ethernet, through an adapter in the strap.
    case linkEthernetPlugIn, checkEthernetPassed, checkEthernetNotYet, checkEthernetStrapOnMac
    case nodePS5, nodeXbox, nodeCaptureCard, nodeCloud
    case linkConsoleTitle, linkConsoleDetail
    case linkWifiGood, linkWifiShort, linkWifiCable, linkWifiCableNeedsStrap, linkWifiFromInternetGood, linkWifiFromInternetShort
    case linkHDMITitle, linkHDMIOwned, linkNeedsCard
    case linkUSBTitle, linkUSBFast, linkUSBSlow, linkUSBUnknown, linkUSBPlugIn
    case linkStrapUSBTitle, linkStrapCableTitle, linkStrapOwned, linkNeedsStrap
    case linkInternetTitle, linkInternetDetail
    // What a strap step's check found. `checkStrapSlow` takes `{value}`, a speed.
    case checkStrapConnected, checkStrapNotYet, checkStrapSlow
    case checkCablePassed, checkCableOnWifi, checkCableNoStrap, checkCableNotYet, checkCableNoUSBLink
    case linkStrapConnected
    // Why a strap is on USB 2. Each takes `{value}`, its speed.
    case strapSlowGen1, strapSlowPort, strapSlowCable, strapSlowNoChip, strapSlowReplug
    // A strap whose fast link is up without its USB link.
    case strapNoUSBLink
    // The line straight from the Mac to the Vision Pro, and what goes through the router.
    // `netDirectCable`, `netDirectTest` and `netCableSpeed` take `{value}`; `netPort` takes `{value}`, its number, and `{kind}`;
    // `netCable` takes `{maker}` and `{speed}`; `netStrap` takes `{value}`, its generation.
    case netDirectCable, netDirectCableNoSpeed, netDirectNoneText, netDirectDown, netDirectDownText, netDirectWifi, netDirectWifiStrap, netMacAway
    case netDirectVDHere, netDirectVDOnWifi, netDirectVDOff, netDirectTest, netDirectFast
    case netPort, netPortThunderbolt, netPortUSB3, netPortUSB2
    case netCable, netCableNoChip, netCableUnknownMaker, netCableSpeed480, netCableSpeed
    case netStrap, netStrapUnknown
    case netViaRouter, netViaRouterNoTest, netTestOverCable
    case netEthernetUSB2, netEthernetEnough
    // Each test's past runs. `histMac` and `histHeadset` take `{value}`, a name, and `{version}`.
    case histMac, histHeadset, histNoHeadset
    case histEthernet, histEthernetUSB2, histWifi, histOffline
    case histTestWifi, histTestEthernet, histTestCable, histTestOther, histTestUnknown
    case histNoStrap, histStrap, histStrapSpeed
    case histEncode, histEncodeNone, histSharp1080, histSharp1440, histSharp4K
    case histSmooth120, histSmoothRate, histSmoothNoRate
    // The one screen's next step. `oneTestText` and `oneTestAgainText` take `{value}`, seconds.
    case oneFixLinkTitle, oneOpenTitle, oneOpenText, oneOpenHelpTitle, oneOpenHelp, oneReconnectTitle
    case oneReconnectText, oneCodeTitle, oneCodeText, oneCodeHelpTitle, oneCodeHelp, oneTestTitle, oneTestText
    case oneTestAgainTitle, oneTestAgainText
    // The rest of the one screen. `oneAddHelp`, `oneStepsHelp`, `oneStopPlaying` take `{value}`, a platform.
    case oneAdd, oneAddHelp, oneCardSpot, oneTestNow, oneTesting
    case oneStepsHelp, oneStopPlaying
    case oneTestsHelp
    case oneHeadsetNotOpen, oneHeadsetOpen, oneShowingMac, oneCardNotPlugged, oneBadgeConnected, oneBadgeFound, oneBadgeNotConnected
    // A platform's ways to improve. `fixNextTier` takes `{value}`, the tier.
    case focusGoFurther
    case fixStrapCable, fixStrapPort, fixStrapReplug, fixStrapGen1, fixEthernetUSB3, fixMacNetwork, fixHeadsetWifi, fixHeadsetCable
    case fixHeadsetEthernet, fixCaptureUSB, fixNextTier, fixStrapPlugIn, linkStrapNotPlugged
    // Each part of a platform's path, in its panel. `compUpTo`, `compTooSlowFor`, `compWifiSlowest`,
    // `compCableSlowest` and `compHz` take `{value}`.
    case compConnection, compEncoding, compDisplaySize, compApp, compSharpness, compSmoothness
    // A Mac encoding short of 4K: enough by the sharpness test, or not yet known. Each takes `{value}`, a size.
    case compEncodeEnough, compEncodeShort, compEncodeCheck
    // The game controller part and the steps to pair a PS5 controller.
    case compController, focusController, controllerNotConnected, controllerOnMac, controllerOnHeadset
    case controllerNeedMac, controllerNeedHeadset, controllerElsewhereHeadset, controllerElsewhereMac, controllerOpenHeadsetApp
    case controllerPairMac, controllerPairHeadset, controllerStepPairMode, controllerStepMac, controllerStepHeadset
    case controllerStepCable, controllerStepPS5, controllerStepDone, controllerOpenBluetooth, controllerOpenBluetoothOnMac
    case captureViewerOpen, captureViewerTitle, captureViewerStarting, captureViewerNoAccess, captureViewerNoCard
    /// Vision Captain's own Remote Play: the button that starts it, and what the
    /// Vision Pro's connection says while no network test has measured it.
    case remotePlayPlay, remotePlayUntested
    case captureViewerPicture, captureViewerSound, captureViewerSoundVisionPro, captureViewerSoundMac, captureViewerSoundOff
    /// The viewer's menu at the picture's side: its name, its sections, and what its
    /// resting mark says while AirDrop or AirPlay has the Vision Pro's radio.
    /// The Sound & picture window and its tab for where the sound sits.
    case soundPictureTitle, soundPlaceTitle, soundPlaceHelp, soundPlaceWindow, soundPlaceWindowNote, soundPlaceEdges, soundPlaceEdgesNote, soundPlaceFront, soundPlaceFrontNote
    /// Moving the sound's two points by hand on drawings of the screen, from
    /// the front and from above: their headings, hints and labels, the
    /// settings' names, and Put back.
    case soundSpreadHelp, soundSpreadFront, soundSpreadFrontHint, soundSpreadAboveView, soundSpreadAboveHint, soundSpreadScreen, soundSpreadYou, soundSpreadBehind
    case soundSpreadWidth, soundSpreadHeight, soundSpreadMiddle, soundSpreadDepth, soundSpreadReset
    case captureViewerMenu, captureViewerSectionPicture, captureViewerSectionScreen, captureViewerSectionSound, captureViewerSectionChecks, captureViewerSoundBreaking, captureViewerSectionWarnings, captureViewerMoreWarnings, captureViewerSoundBreakingTitle, captureViewerSoundBreakingDetail
    /// The capture viewer's diary: its button on the bar and the sheet it opens.
    case captureViewerDiary, diaryTitle, diaryHelp, diaryEmpty, diaryShare, diaryDone
    /// The viewer's Smooth motion switch and its caption.
    case captureViewerSmooth, captureViewerSmoothNote
    /// The viewer's Curved switch, and its slider's spoken name.
    case captureViewerCurved, captureViewerCurve
    /// The viewer's 3D switch, and its strength slider's spoken name.
    case captureViewer3D, captureViewer3DStrength
    /// The sync test in the viewer: its button and title, its switch, its graph and its lines.
    case syncTitle, syncSwitch, syncHelp, syncNoBeats, syncCantRead
    case syncArriving, syncPlayed, syncAtMac, syncNothingYet, syncNote
    case syncSeriesArrives, syncSeriesPlays, syncSeriesMac, syncAxisSeconds, syncAxisLate
    /// The Mac's own load and dropped sound under the graph. `syncMacStats` takes `{cpu}` and `{dropped}`.
    case syncMacStats, syncSeriesProcessor, syncSeriesDropped, syncAxisPercent
    /// The Mac's own link for Mac Virtual Display, up or down. `syncDesktopLink` takes `{value}`.
    case syncDesktopLink, syncLinkUp, syncLinkDown, syncLinkUnknown
    /// Each round of the test video's results, and the sound's shape at each
    /// stage. `syncCycleLine` takes `{n}`, `{sync}`, `{tone}` and `{way}`; the
    /// format lines take `{value}`.
    case syncCyclesTitle, syncCyclesNone, syncCycleLine, syncHearingTone, syncWayDatagrams, syncWayStream
    /// The rounds' table: its headings, and how the sound was sent, in a word or two.
    case syncColRound, syncColSync, syncColRange, syncColBeats, syncColTone, syncColBreaks, syncColBroken, syncColLongest, syncColJumps, syncColWay
    case syncWayShortDatagrams, syncWayShortStream
    case syncFormatsTitle, syncFormatMac, syncFormatSent, syncFormatPlayed
    /// Let's test, under Let's play: its button, its dialog and the sync test's
    /// steps there. `syncSaved`, `syncSaveFailed` and `syncAtThisMac` take `{value}`.
    /// What carries each leg of the sound's way on the picture, beside its speaker.
    case soundLegStick, soundLegCable, soundLegWifi, soundLegWifiMac
    /// While the sound has a way of its own, each leg's chip is headed by
    /// which it carries, each word in its own colour, with `legAnd` between
    /// the two on a leg that carries both. What carries it goes underneath.
    case legSound, legVideo, legAnd
    case letsTestButton, letsTestTitle, syncTestName, syncTestAbout
    case syncStepSave, syncStepSaveOnMac, syncSaveButton, syncChooseDrive, syncChooseButton, syncSaved, syncSaveFailed
    case syncStepPlay, syncStepMeasure, syncStepMeasureHere, syncAtThisMac
    case linkUSBTooSlow, linkHDMISeen, compStrapCard, oneCardOnStrap, cardSetupTitle, focusConsoleOnline
    case focusSound, soundChoose, soundExplainer, soundFromMacWaiting, soundFromMacReady
    /// Mac Virtual Display open while the Mac relays the sound: the Sound
    /// part's words, and the chip on the picture's line from the Mac to the Vision Pro.
    case soundFromMacDesktopOpen, desktopLagTitle, desktopLagDetail
    case soundTV, soundTVDetail, soundHeadphones, soundHeadphonesDetail
    case soundFromMac, soundFromMacDetail, soundBluetooth, soundBluetoothDetail
    case soundHeadphonesShort, soundBluetoothShort, soundFromMacWaitingShort, soundFromMacAway, soundFromMacAwayShort, soundFromMacWifiOn, soundFromMacWifiButton, soundFromMacOnWifi, captureViewerSoundSilentTitle, captureViewerSoundSilentDetail, cardWorksHere, cardKnownStrap, cardKnownSound, cardTestedBy, cardTellButton, cardTellAbout, cardTellAddress, cardTellSubject, cardTellBody
    case askCable, askWifi, askHDMIReady, consoleSaidCable, consoleSaidWifi, linkHDMISaid, saidSoDetail, consoleInternetFromMac
    case askConsoleWhich, controllerStepTurnOff
    /// The pairing step as it reads after `controllerStepTurnOff`. Version 1.0
    /// shows `controllerStepPairMode` first, so that one never starts "Then".
    case controllerStepPairModeNext
    case letsPlayUpdateMac, letsPlayUpdateHeadset, soundFromMacUpdate
    /// On the Mac, while a capture device's sound goes to the Vision Pro or plays here.
    case soundSendingNow, soundSendingHelp, soundPlayingHere, soundPlayingHereHelp
    /// On the Mac, while macOS asks whether it may use the microphone to read that sound.
    case soundWaitingForMicrophone, soundWaitingForMicrophoneHelp
    /// In the capture viewer, while the Mac may not use the microphone, so no sound can come.
    case captureViewerSoundMicrophoneTitle, captureViewerSoundMicrophoneDetail
    /// The stream test's row and what it advises.
    /// At the foot of the left section, in both apps.
    case notAffiliated
    /// The empty capture card tile, on a way with the card in the Vision Pro's strap.
    case oneCardSpotStrap
    case compStream, compStreamAll, compStreamSteady, compStreamUneven, compStreamStalls, compStreamLate
    /// On the stream test's picture: its late mark, a rate, and what it shows.
    case streamChartLate, streamChartRate, streamChartLabel, streamChartNotReached
    case letsPlayStartMac, letsPlayStartHeadset, letsPlayMoveMac, letsPlayMoveMacTitle, waysTitle, waysStartsMac, waysStartsHeadset
    // The ways to play as a drop-down (decided 19 Nov 2026). `waysInHeadset` and `waysOnMac` take `{value}`, a way's title.
    case waysQuestion, waysInHeadset, waysOnMac
    // A way that doesn't need the Mac: the Vision Pro's quiet line while the Mac
    // isn't connected, its Connect button, and the Vision Pro's app row.
    case headsetMacNotNeeded, headsetConnectMac, compOpenMacNotNeeded
    /// After `headsetReconnecting` on the Vision Pro's one line: where to look.
    case headsetOpenMacThere
    /// The Vision Pro on the picture, open, on a way that doesn't need the Mac.
    case oneHeadsetOpenAlone
    // Pairing by comparing a code on both screens. The words for pairing by a
    // typed code (`oneCodeTitle`, `headsetTypeCode` and the like) stay in the
    // catalogue for app versions that still pair that way.
    case onePairTitle, onePairText, onePairWaiting, onePairAsk, onePairMatchedInHeadset
    case pairMatch, pairDifferent, pairAgain
    case headsetCompareCode, headsetCompareHelp, headsetMatchOnMacToo
    case headsetLookingForMac, headsetChooseMac, headsetReconnectHelp, pairingStillLookingForMac
    case oneHeadsetOpenToPair, oneReconnectOrPair
    // The picture of a PS5 controller beside the first pairing step.
    case controllerPartCreate, controllerPartPS, controllerPartLightBar, controllerPictureLabel
    // A controller paired before and off now. The two `KnownOff` keys take `{value}`, its name.
    case controllerOff, controllerKnownOffMac, controllerKnownOffHeadset, controllerTurnOn
    case controllerStepTurnOnMac, controllerStepTurnOnHeadset, controllerStepRepair
    // The network test's delay. `compDelayValue` and `compDelayJitter` take `{value}`, in ms.
    case compDelay, compDelayValue, compDelayJitter
    // The Vision Pro on Ethernet, as a link on a way that comes over the internet.
    case linkEthernetGood
    // A platform shown but not offered yet.
    case oneComingSoon, oneComingSoonHelp
    // What the network test measured, and how the Vision Pro was connected, in its history.
    // `measuredPath` takes `{mac}` and `{headset}`, each `measuredWifi` or `measuredEthernet`.
    case measuredPath, measuredWifi, measuredEthernet, histHeadsetWifi, histHeadsetEthernet, histStrapEthernet
    // Once a platform is green: the button and the dialog that says how to start a game. `letsPlayTitle` and `letsPlayOpen` take `{value}`.
    case letsPlayButton, letsPlayTitle, letsPlayOpen, letsPlayDone
    // For a way that starts in the Vision Pro: on the Mac, go there (`letsPlayMoveLink` takes the link's title as `{value}`);
    // in the Vision Pro, close Mac Virtual Display first, while it's open or not known.
    case letsPlayMoveTitle, letsPlayMoveLink, letsPlayMove, letsPlayCloseDisplay, letsPlayCloseDisplayIfOpen, letsPlayDisplayClosed
    case compStrapRow, compPort, compCable, compLinkSpeed, compCardRow, compCardUSB
    case compNoValue, compNotTested, compTested, compUpTo, compTooSlowFor, compShowingCable, compShowingWifi
    case compShowingWifiDetail, compStandard, compWider, compSizeNotShowing
    case compConnected, compOpenNotConnected, compNotOpen, compWifiSlowest, compCableSlowest, compWifiUntested
    case compCableUntested, compHz, compNotPlugged, compNone, compPluggedIn, compGen1, compGen2, compStrapEthernet
    case compNoChip
    // Mac games' parts that aren't on its path, and the strap's switch.
    case focusMultiplayer, focusMultiplayerHeading, focusPlaysMultiplayer, focusMultiplayerWifi, focusOverWifi, focusWifiValue, focusDisplaySettings
    case focusShowingNotCable, focusHaveStrap, focusStrapSeen, focusOpenMacApp, compMacAway
    // A platform's verdict: whether you can play it now. `verdictBetterStill` takes `{value}`, the better way.
    case verdictCant, verdictCompromise, verdictBest, verdictBestYours, verdictUnknown, verdictCheckFirst, verdictCheckInternetFirst, verdictBetterStill
    // A lower way that works now. Each takes `{way}`, `{better}` and `{why}`, what stops the better way.
    case verdictFallback, verdictFallbackCheck
    // A test in its part: the question it answers, what it finds out and its button.
    // `testRun`, `testRunAgain`, `testRunInHeadset`, `testRunAgainInHeadset`, `testRunning` and
    // `testRunningInHeadset` take `{value}`, a test's name such as `testNameSharpness`.
    case testChip, testNetworkTitle, testNetworkPurpose, testEncodePurpose, testSharpnessPurpose, testSmoothnessPurpose
    case testSharpNeed1080, testSharpNeed1440, testSharpNeed4K, testSmoothSaidSmooth, testSmoothSaidStutter, testSmoothSaidPoor
    case testRun, testRunAgain, testRunInHeadset, testRunAgainInHeadset, testRunning, testRunningInHeadset, testStop, testRunAgainShort, testRunOnMac
    case testNameNetwork, testNameEncode, testNameSharpness, testNameSmoothness, testNameInternet
    // The internet test, in multiplayer's Internet connection. `testInternetValue` takes `{value}`, ms;
    // `testInternetDetail` takes `{down}`, `{up}` and `{idle}`; `linkInternetMeasured` takes `{value}` and `{need}`.
    case compInternet, testInternetTitle, testInternetPurpose, testInternetHow, testInternetValue, testInternetDetail
    case testInternetBusy, testInternetFailed, linkInternetMeasured, linkInternetMeasuredHere
    case focusHeadsetInternet, focusHeadsetConnection, focusMacConnection, focusConsoleConnection, focusMeasuredFromMac, compMacConnection, compMacInternet, compWifiFromInternet
    case testHeadsetInternetTitle, testHeadsetInternetPurpose, testHeadsetInternetHow, testHeadsetInternetFailed
    // The picture's box for multiplayer Mac games, and its line's words.
    case oneMultiplayer, oneMultiplayerOnly, oneMultiplayerHelp
    // Inside the internet cloud. `oneInternetCloud` takes `{delay}` in ms and `{down}` in Mbps.
    case oneInternetCloud, oneInternetStale, oneController
    // Arranging the picture.
    case tipHeading, tipText, tipButton, tipThanks, tipFailed, tipPending, moreAppsHeading
    // Where the app's source is. `sourceText` takes `{value}`, the version and build.
    case sourceHeading, sourceText, sourceButton
    // The licence and every third-party notice, opened from the source section.
    case licencesButton, licencesTitle, licencesDone
    // The Vision Pro asks before it takes the Mac's Remote Play sign-in.
    case handoverAskTitle, handoverAskText, handoverUse, handoverNotNow
    case onePartCardMove, onePartCardClose, oneOwnHardware, oneOwnHardwareHelp
    // The picture's "Only what's used" switch. `oneSimpleOthers` takes `{value}`, the platform.
    case oneSimplePicture, oneSimplePictureHelp, oneSimpleOthers
    // A platform got better or worse. Each takes `{value}`, the platform.
    case chgBetter, chgWorse
    // What changed, on the one screen. The card, link, platform and test lines take `{value}`.
    case chgStrapIn, chgStrapOut, chgCardIn, chgCardOut, chgStrapLink, chgMacLink, chgVirtualDisplayOn
    case chgVirtualDisplayOff, chgAdded, chgRemoved, chgNetworkTest, chgEncodeTest, chgEncodeTestFailed, chgTiers
    // Remote Play's two steps under Let's play, and the Vision Pro's wizard. Buttons and titles both use.
    case rpSignIn, rpSignedInTitle, rpPairWithYourPS5, rpPairWith, rpPairedWith, rpPlay
    case rpCancel, rpSave, rpHide, rpPair, rpClose, rpSignOut
    case rpRemove
    // A step's spoken mark. `rpStepNumber` takes `{value}`, its number.
    case rpStepDone, rpStepNumber
    // Signing in. `rpAsName` takes `{value}`, the player's name, and fills `rpSignedInName` and `rpPlayingName`; `rpIfAsksCodeValue` takes `{value}`, Sony's code.
    case rpSignInAbout, rpSigningIn, rpAskingSony, rpAsName, rpSignedInName, rpPlayingName
    case rpUseAccountID, rpAccountIDAbout, rpAccountIDField, rpQRLabel, rpApproveMac, rpApproveHeadset
    case rpOpenSonyPage, rpIfAsksCodeValue
    // Pairing with a PS5, and what a PS5 in the list is doing.
    case rpLooking, rpNoLocalNetwork, rpTryEveryAddress, rpPS5, rpStateAway, rpStateOn
    case rpStateResting, rpStateNotAnswering, rpStateFound, rpForget, rpPairCodeHelp, rpCodeField
    case rpPairWithoutCode, rpAccountPairAbout, rpRemotePlayOff, rpNoAccountConsoles
    // Sending the sign-in and pairing from the Mac to the Vision Pro, and how that went.
    case rpSendTitle, rpSendAbout, rpSendButton, rpSendSaying, rpSendNotConnected, rpSendTaken
    case rpSendRefused, rpSendNoAnswer
    // The wizard's frame and its get-ready page. `rpWizardStep` and `rpWizardStepDone` take `{number}` and `{title}`.
    case rpGetReady, rpBack, rpNext, rpWizardStep, rpWizardStepDone, rpGetReadyAbout
    case rpVPN
    // The wizard's sign-in page. `rpWizardSignedInAs` and `rpWizardPlayingAs` take `{value}`, the player's name; `rpCodeSpoken` takes `{value}`, the code's characters.
    case rpSignedInHeading, rpWizardSignedIn, rpWizardSignedInAs, rpWizardPlaying, rpWizardPlayingAs, rpApproveTitle
    case rpApproveWizard, rpIfAsksCode, rpCodeSpoken, rpWaitingApprove, rpSignInAboutWizard, rpHideAccountID
    // The wizard's pair page. `rpItIs` takes `{value}`, such as `rpStateOn`; `rpForgetName` and `rpPairCodeHelpResting` take `{value}`, the PS5's name.
    case rpSignInFirst, rpLookingTitle, rpLookingAbout, rpItIs, rpForgetName, rpPairCodeHelpOn
    case rpPairCodeHelpResting, rpCodeFromPS5
    // The wizard's play page. `rpPlayName` takes `{value}`, the PS5's name; `rpControllerName` takes `{value}`, the controller's.
    case rpPlayName, rpPlayResting, rpPlayOn, rpPlayAway, rpPlayNotAnswering, rpControllerName
    case rpConnectController, rpNotReady, rpNotReadyAbout
    // Over the viewer's picture while it plays a PS5. The connecting lines that name the PS5 take `{value}`, its name, or `rpThePS5`.
    case rpStopped, rpPlayAgain, rpThePS5, rpPasscodeAsk, rpPasscodeWrong, rpPasscodeField
    case rpSend, rpTypeForPS5, rpTextField, rpEnter, rpPictureBlocked, rpWaiting
    case rpWaking, rpFinding, rpReaching, rpMeasuring, rpStartingPicture, rpConnecting
    // Remote Play's rows in the viewer's menu. `rpSettingsDidNotOpen` takes `{value}`, why.
    case rpNotPlaying, rpPlaying, rpPSButton, rpCreate, rpTouchpad, rpGameVolume
    case rpMicrophone, rpStop, rpStopAndRest, rpSteadier, rpSteadierNote, rp3DAudio
    case rpNoController, rpRumble, rpMotion, rpPSButtonHome, rpOpenControllerSettings, rpSettingsDidNotOpen
    case rpPSButtonToPS5
    // The picture and sound to ask the PS5 for, under the wizard's play page.
    case rpPictureAndSound, rpPicture, rpSixtyFrames, rpDataRate, rpUsual, rpVideo
    case rpHEVCWithHDR, rpSound, rpStereo, rpRestOnStop, rpSettingsNote
    // What went wrong signing in or pairing. `rpSignInFailed` and `rpPairFailed` take `{value}`, the fault's name; `rpPairNoAnswer` takes `{value}`, the PS5's name.
    case rpCouldNotOpen, rpSignInRefused, rpSignInExpired, rpSignInLayoutChanged, rpSignInNoAnswer, rpSignInFailed
    case rpNotAccountID, rpNoConsoleList, rpPairInvalidCode, rpPairRefused, rpTurnOnRemotePlay, rpPairNoAnswer
    case rpPairBusy, rpPairFailed
    // Why a game didn't start or how it ended. `rpEndNotAnswering`, `rpStartNotPaired` and `rpStartNoAnswer` take `{value}`, the PS5's name; `rpStartFailed` takes `{value}`, the fault's name.
    case rpEndNotAnswering, rpStartNotPaired, rpStartNoAnswer, rpStartBusy, rpStartFailed, rpEndFinishingLast
    case rpEndInUse, rpEndConnection
}

/// How this Mac spots a Developer Strap. A Vision Pro has no USB port of its own,
/// so one on USB is plugged in by a strap's cable. It's kept here so a new
/// headset's name or a new interface name needs no release.
public struct StrapTable: Decodable, Sendable, Equatable {
    /// Apple's USB vendor ID, 1452.
    public let vendorID: Int
    /// A USB device from `vendorID` whose name contains one of these is the Vision Pro.
    public let usbNames: [String]
    /// ...unless its name also contains one of these, such as the Vision Pro's
    /// battery, which shows as "Apple Vision Pro Battery" when charged from a Mac.
    public let usbNotNames: [String]
    /// The network link the strap's cable makes, such as `anri2`.
    public let cableInterfacePrefixes: [String]
    /// The name the Vision Pro gives on a Thunderbolt or USB4 link, such as
    /// `RealityDevice17,1`, which a Gen 2 strap makes on a fast cable.
    public let usb4NamePrefixes: [String]
    /// The Wi-Fi links Mac Virtual Display uses without a cable, such as `llw0` and `awdl0`.
    public let wifiInterfacePrefixes: [String]
    /// At or below this, the link is USB 2: a charging cable or a Gen 1 strap.
    public let slowLinkMbps: Int
    /// Straps known by their USB Power Delivery product ID.
    public let versions: [Version]
    /// Cable makers by USB Power Delivery vendor ID, such as `10522` for Anker.
    public let cableMakers: [String: String]

    public struct Version: Decodable, Sendable, Equatable {
        public let productID: Int
        public let kind: StrapKind

        private enum CodingKeys: String, CodingKey { case productID, kind }

        // A generation from the future skips only this entry.
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            guard let kind = StrapKind(rawValue: try c.decode(String.self, forKey: .kind)) else { throw SkipEntry() }
            self.kind = kind
            productID = try c.decode(Int.self, forKey: .productID)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case vendorID, usbNames, usbNotNames, cableInterfacePrefixes, usb4NamePrefixes, wifiInterfacePrefixes, slowLinkMbps, versions, cableMakers
    }

    /// What the Vision Pro called itself on a fast strap link on 5 Nov 2026,
    /// for a file from before `usb4NamePrefixes` existed.
    static let knownUSB4Names = ["RealityDevice"]

    /// What isn't the Vision Pro, for a file from before `usbNotNames` existed.
    static let knownNotStrapNames = ["Battery"]

    init(vendorID: Int, usbNames: [String], usbNotNames: [String] = knownNotStrapNames, cableInterfacePrefixes: [String], usb4NamePrefixes: [String] = knownUSB4Names, wifiInterfacePrefixes: [String], slowLinkMbps: Int, versions: [Version] = [], cableMakers: [String: String] = [:]) {
        self.vendorID = vendorID
        self.usbNames = usbNames
        self.usbNotNames = usbNotNames
        self.cableInterfacePrefixes = cableInterfacePrefixes
        self.usb4NamePrefixes = usb4NamePrefixes
        self.wifiInterfacePrefixes = wifiInterfacePrefixes
        self.slowLinkMbps = slowLinkMbps
        self.versions = versions
        self.cableMakers = cableMakers
    }

    // Later fields have defaults, so an older file still reads.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vendorID = try c.decode(Int.self, forKey: .vendorID)
        usbNames = try c.decode([String].self, forKey: .usbNames)
        usbNotNames = try c.decodeIfPresent([String].self, forKey: .usbNotNames) ?? Self.knownNotStrapNames
        cableInterfacePrefixes = try c.decodeIfPresent([String].self, forKey: .cableInterfacePrefixes) ?? []
        usb4NamePrefixes = try c.decodeIfPresent([String].self, forKey: .usb4NamePrefixes) ?? Self.knownUSB4Names
        wifiInterfacePrefixes = try c.decodeIfPresent([String].self, forKey: .wifiInterfacePrefixes) ?? []
        slowLinkMbps = try c.decodeIfPresent(Int.self, forKey: .slowLinkMbps) ?? 480
        versions = try c.decodeIfPresent([Lossy<Version>].self, forKey: .versions)?.compactMap(\.value) ?? []
        cableMakers = try c.decodeIfPresent([String: String].self, forKey: .cableMakers) ?? [:]
    }

    /// True for a link name, such as `anri2`, that is the strap's cable.
    public func isCableInterface(_ name: String) -> Bool {
        cableInterfacePrefixes.contains(where: name.hasPrefix)
    }

    /// True for the name at the far end of a Thunderbolt or USB4 link that is the Vision Pro.
    public func isUSB4Name(_ name: String) -> Bool {
        usb4NamePrefixes.contains(where: name.hasPrefix)
    }
}

/// One of Chendoom's other apps, with its App Store page. Its icon ships in
/// the apps under `id`; one without shows a plain symbol.
public struct MoreApp: Decodable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// One short line on what it does.
    public let blurb: String
    public let appStoreID: String

    public var url: URL? { URL(string: "https://apps.apple.com/app/id\(appStoreID)") }
}

public struct Catalogue: Decodable, Sendable, Equatable {
    /// The schema generation this build reads. A change old apps can't read goes
    /// in a new file, and the old one stays in place for them. Generation 2
    /// (from 1.2, 26 Nov 2026) is in `v2.json`: its PS5 ways are Vision
    /// Captain's own Remote Play and capture cards, which 1.0 and 1.1 can't
    /// play, so they keep `v1.json` with the ways they can.
    public static let supportedSchemaVersion = 2

    public let schemaVersion: Int
    /// Goes up with every edit.
    public let catalogueVersion: Int
    /// `yyyy-MM-dd`.
    public let updatedOn: String
    public let updateNotice: UpdateNotice?
    public let thresholds: Thresholds
    /// The shape of the network test. Pass this to `runNetworkTest(plan:)`.
    public let networkTest: NetworkTestPlan
    public let headsets: [HeadsetEntry]
    /// Mac model identifier to friendly name.
    public let macNames: [String: String]
    /// A display whose name contains one of these is taken to be Mac Virtual
    /// Display. It's a best guess, kept here so it can be corrected with no release.
    public let macVirtualDisplayNames: [String]
    public let captureCards: CaptureCardTable
    public let routes: [Route]
    public let purchases: [Purchase]
    public let ladder: [LadderRung]
    public let notes: [NoteText]
    /// Notes the rules use that were retired on purpose. Any other missing note
    /// is treated as a mistake and rejects the file.
    public let retiredNotes: [String]
    public let wording: Wording
    /// The shape of the other tests. Pass the right part to each test.
    public let testSettings: TestSettings
    public let companionApps: CompanionApps?
    /// Platforms shown but not offered yet, such as Xbox until its ways are
    /// tested. Their tabs say "Coming soon" and can't be opened. A platform
    /// the file lists here but makes available from this app's version on,
    /// such as PS5 from 1.1, is offered: older apps, which App Review saw
    /// without it, keep it coming soon.
    public var comingSoon: Set<PlayTarget> {
        comingSoon(forAppVersion: Self.appVersion)
    }

    /// Whether an app of this version offers a platform. Nil is an app from
    /// before the two told each other their versions, taken as 1.0.
    public func offers(_ target: PlayTarget, toAppVersion appVersion: String?) -> Bool {
        !comingSoon(forAppVersion: appVersion ?? "1.0").contains(target)
    }

    /// Platforms this build never offers, whatever the file says. App Review
    /// saw this build without Xbox, so a published file must not be able to
    /// switch it on here; a later build, reviewed with it, takes it out of this.
    static let heldBack: Set<PlayTarget> = [.xbox]

    /// What's coming soon for an app at this version.
    public func comingSoon(forAppVersion appVersion: String) -> Set<PlayTarget> {
        listedComingSoon.filter { target in
            guard let from = availableFrom[target] else { return true }
            return !Self.version(appVersion, isAtLeast: from)
        }.union(Self.heldBack)
    }
    /// `comingSoon` as the file lists it, for every app version.
    let listedComingSoon: Set<PlayTarget>
    /// The app version from which a platform the file lists as coming soon is offered.
    public let availableFrom: [PlayTarget: String]

    /// This app's version, such as "1.1".
    public static let appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    /// True when `version` is `minimum` or later, comparing each number in turn.
    static func version(_ version: String, isAtLeast minimum: String) -> Bool {
        let have = version.split(separator: ".").map { Int($0) ?? 0 }
        let need = minimum.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(have.count, need.count) {
            let a = index < have.count ? have[index] : 0
            let b = index < need.count ? need[index] : 0
            if a != b { return a > b }
        }
        return true
    }
    /// Quality tiers for every way to play but PS5, whose tiers are `ladder`.
    let tiersInFile: [String: [LadderRung]]?
    /// Nil when the file has none, so `strap` uses the built-in one.
    let strapInFile: StrapTable?
    /// Chendoom's other apps, listed under "More from Chendoom".
    public let moreApps: [MoreApp]
    /// Where the source of the app is published. The licence gives everyone
    /// who has the app the right to its source, so the app says where it is.
    public let sourceCode: SecureLink?

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, catalogueVersion, updatedOn, updateNotice, thresholds, networkTest
        case headsets, macNames, macVirtualDisplayNames, captureCards, routes, purchases, ladder, notes, retiredNotes, wording
        case testSettings, companionApps, tiers, strap, comingSoon, availableFrom, moreApps, sourceCode
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        catalogueVersion = try c.decode(Int.self, forKey: .catalogueVersion)
        updatedOn = try c.decode(String.self, forKey: .updatedOn)
        updateNotice = try c.decodeIfPresent(UpdateNotice.self, forKey: .updateNotice)
        thresholds = try c.decode(Thresholds.self, forKey: .thresholds)
        networkTest = try c.decode(NetworkTestPlan.self, forKey: .networkTest)
        headsets = try c.decode([HeadsetEntry].self, forKey: .headsets)
        macNames = try c.decode([String: String].self, forKey: .macNames)
        macVirtualDisplayNames = try c.decodeIfPresent([String].self, forKey: .macVirtualDisplayNames) ?? ["Vision"]
        captureCards = try c.decode(CaptureCardTable.self, forKey: .captureCards)
        routes = try c.decode([Lossy<Route>].self, forKey: .routes).compactMap(\.value)
        purchases = try c.decode([Lossy<Purchase>].self, forKey: .purchases).compactMap(\.value)
        ladder = try c.decode([Lossy<LadderRung>].self, forKey: .ladder).compactMap(\.value)
        notes = try c.decode([Lossy<NoteText>].self, forKey: .notes).compactMap(\.value)
        retiredNotes = try c.decodeIfPresent([String].self, forKey: .retiredNotes) ?? []
        wording = try c.decode(Wording.self, forKey: .wording)
        testSettings = try c.decodeIfPresent(TestSettings.self, forKey: .testSettings) ?? TestSettings()
        companionApps = try c.decodeIfPresent(CompanionApps.self, forKey: .companionApps)
        listedComingSoon = Set((try? c.decodeIfPresent([String].self, forKey: .comingSoon))?.compactMap(PlayTarget.init(rawValue:)) ?? [])
        let from = (try? c.decodeIfPresent([String: String].self, forKey: .availableFrom)) ?? [:]
        availableFrom = Dictionary(uniqueKeysWithValues: from.compactMap { key, value in PlayTarget(rawValue: key).map { ($0, value) } })
        tiersInFile = try c.decodeIfPresent([String: [Lossy<LadderRung>]].self, forKey: .tiers)?.mapValues { $0.compactMap(\.value) }
        strapInFile = try? c.decodeIfPresent(StrapTable.self, forKey: .strap)
        moreApps = (try? c.decodeIfPresent([Lossy<MoreApp>].self, forKey: .moreApps))?.compactMap(\.value) ?? []
        // A downloaded catalogue from before this, or with a bad address, falls back to the built-in one's.
        sourceCode = (try? c.decodeIfPresent(SecureLink.self, forKey: .sourceCode)) ?? nil
    }

    /// Decodes a catalogue with no version checks.
    public static func decode(_ data: Data) throws -> Catalogue {
        try JSONDecoder().decode(Catalogue.self, from: data)
    }

    /// The copy shipped in the app. A test proves it decodes.
    public static let builtIn: Catalogue = {
        guard let url = Bundle.module.url(forResource: "catalogue", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalogue = try? decode(data) else {
            preconditionFailure("The built-in catalogue must decode")
        }
        return catalogue
    }()

    /// The catalogue is written from the Mac's side, such as "plug the card into
    /// this Mac". In the Vision Pro the same words say "your Mac".
    public static func seenFromHeadset(_ data: Data) -> Data {
        Data(String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "this Mac", with: "your Mac")
            .replacingOccurrences(of: "This Mac", with: "Your Mac")
            .utf8)
    }

    /// The copy shipped in the app, as the Vision Pro reads it.
    public static let builtInSeenFromHeadset: Catalogue = {
        guard let url = Bundle.module.url(forResource: "catalogue", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalogue = try? decode(seenFromHeadset(data)) else {
            preconditionFailure("The built-in catalogue must decode")
        }
        return catalogue
    }()

    // MARK: Lookups

    /// The quality tiers for one way to play, lowest first. PS5's are the ladder.
    /// A file from before tiers existed uses the built-in ones.
    public func tiers(for target: PlayTarget) -> [LadderRung] {
        if target == .ps5 { return ladder }
        return (tiersInFile ?? Self.builtIn.tiersInFile)?[target.rawValue] ?? []
    }

    /// How to spot a Developer Strap. A file from before this existed uses the built-in one.
    public var strap: StrapTable {
        strapInFile ?? Self.builtIn.strapInFile ?? StrapTable(vendorID: 1452, usbNames: ["Vision Pro"], cableInterfacePrefixes: [], wifiInterfacePrefixes: [], slowLinkMbps: 480)
    }

    /// True for the Vision Pro on USB, which only a Developer Strap's cable can be.
    /// Its battery on a Mac's USB isn't: the Vision Pro isn't cabled to the Mac.
    public func isStrapLink(_ device: UsbDeviceFact) -> Bool {
        device.vendorID == strap.vendorID
            && strap.usbNames.contains { device.productName.contains($0) }
            && !strap.usbNotNames.contains { device.productName.contains($0) }
    }

    public func route(_ id: String) -> Route? {
        routes.first { $0.id == id }
    }

    public func note(_ id: String) -> NoteText? {
        notes.first { $0.id == id }
    }

    /// Unknown identifiers give `.unknown`, never a crash.
    public func headsetModel(forIdentifier identifier: String) -> HeadsetModel {
        headsets.first { $0.identifier == identifier }?.model ?? .unknown
    }

    /// A plain name for a headset, or "a Vision Pro this app doesn't know yet".
    public func headsetName(for headset: HeadsetFacts) -> String {
        if headset.model == .simulator { return wording.simulatorHeadset ?? "Vision Pro simulator" }
        return headsets.first { $0.identifier == headset.modelIdentifier }?.name ?? wording.unknownHeadset
    }

    /// `headsetName` for the start of a line. The unknown name reads as part of a sentence.
    public func headsetTitle(for headset: HeadsetFacts) -> String {
        let name = headsetName(for: headset)
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// The friendly name, or the identifier itself if the catalogue doesn't know it.
    public func macName(forIdentifier identifier: String) -> String {
        macNames[identifier] ?? identifier
    }

    /// A name for a person to read. An identifier such as `Mac15,12` isn't one, so
    /// an unknown Mac is "Your Mac", with its identifier kept in the details.
    public func macTitle(forIdentifier identifier: String) -> String {
        macNames[identifier] ?? text(.yourMac)
    }

    /// Screen wording. A file without this entry falls back to the built-in copy.
    public func text(_ key: ScreenText) -> String {
        wording.screens[key.rawValue] ?? Self.builtIn.wording.screens[key.rawValue] ?? ""
    }

    /// Screen wording with its `{value}` filled in.
    public func text(_ key: ScreenText, value: String) -> String {
        text(key).replacingOccurrences(of: "{value}", with: value)
    }

    /// Screen wording with several placeholders filled in, such as `{value}` and `{need}`.
    public func text(_ key: ScreenText, fill: [String: String]) -> String {
        fill.reduce(text(key)) { line, entry in
            line.replacingOccurrences(of: "{\(entry.key)}", with: entry.value)
        }
    }

    /// A best guess from the display's name. Case matters, so "Television" doesn't match.
    public func isMacVirtualDisplay(_ displayName: String) -> Bool {
        macVirtualDisplayNames.contains { displayName.contains($0) }
    }

    /// True for an iPhone or iPad, judged by model ID.
    public func isPersonalModelID(_ modelID: String) -> Bool {
        captureCards.personalModelPrefixes.contains { modelID.hasPrefix($0) }
    }

    /// False for a phone, a tablet, or anything the catalogue lists as not being a card.
    private func couldBeACard(_ device: CaptureDeviceFact) -> Bool {
        guard !device.isPersonalDevice, !isPersonalModelID(device.modelID) else { return false }
        return !captureCards.notCaptureCards.contains { device.name.localizedCaseInsensitiveContains($0) }
    }

    /// True only for a card the catalogue knows. A name can't prove anything else
    /// is a capture card, and webcams and virtual cameras look the same to a Mac.
    public func isCaptureCard(_ device: CaptureDeviceFact) -> Bool {
        let kind = cardKind(of: device)
        return kind.couldBeACard && kind.known != nil
    }

    /// True for an external video device this app doesn't know. Only the person
    /// can say if it's a capture card.
    public func isPossibleCaptureCard(_ device: CaptureDeviceFact) -> Bool {
        let kind = cardKind(of: device)
        return kind.couldBeACard && kind.known == nil
    }

    /// What a device is, worked out once for each device and table of cards.
    /// Matching a name against every list is slow, and working out one
    /// platform asks about the same device about a hundred times.
    private func cardKind(of device: CaptureDeviceFact) -> CardKind {
        let question = CardQuestion(name: device.name, modelID: device.modelID, isPersonal: device.isPersonalDevice, table: captureCards)
        if let known = Self.cardKinds.withLock({ $0[question] }) { return known }
        let kind = CardKind(couldBeACard: couldBeACard(device), known: matchedCard(for: device))
        Self.cardKinds.withLock { kinds in
            // A handful in real use. Never left to grow.
            if kinds.count >= 256 { kinds.removeAll() }
            kinds[question] = kind
        }
        return kind
    }

    private struct CardKind: Sendable {
        let couldBeACard: Bool
        let known: KnownCaptureCard?
    }

    /// A device and the table it's judged by. The same only when both are.
    private struct CardQuestion: Hashable, Sendable {
        let name: String
        let modelID: String
        let isPersonal: Bool
        let table: CaptureCardTable

        func hash(into hasher: inout Hasher) {
            hasher.combine(name)
            hasher.combine(modelID)
            hasher.combine(isPersonal)
        }
    }

    private static let cardKinds = Mutex<[CardQuestion: CardKind]>([:])

    /// What the catalogue knows about this device, if anything.
    public func knownCard(for device: CaptureDeviceFact) -> KnownCaptureCard? {
        cardKind(of: device).known
    }

    private func matchedCard(for device: CaptureDeviceFact) -> KnownCaptureCard? {
        captureCards.known.first { card in
            card.matchNames.contains { device.name.localizedCaseInsensitiveContains($0) }
        }
    }
}

// MARK: - Content checks

extension Catalogue {
    /// Every note id the rules can ask for. A test checks this against the rules.
    static let notesTheRulesUse: Set<String> = [
        "mac-on-6ghz", "mac-on-2ghz", "mac-on-5ghz", "mac-on-ethernet",
        "headset-m2", "headset-m5", "headset-unknown", "headset-simulator",
        "encode-good", "encode-failing", "encode-failing-1080",
        "network-4k", "network-1080p", "network-too-slow", "network-too-slow-wired",
        "capture-slow-usb", "display-100hz", "thermal-hot",
        "sharpness-lower-same", "sharpness-4k-better",
        "smoothness-120-worked", "smoothness-120-not-worked",
    ]

    /// What's wrong with this file's content, in words for whoever edits it. The
    /// file can decode and still be useless, and a live file reaches every install,
    /// so a bad edit must never replace good guidance. The fields here are checked
    /// after unknown entries are skipped. `CatalogueValidator` adds the checks that
    /// need the raw file.
    ///
    /// - Parameter routeIDsInFile: Every route id in the file, including skipped ones.
    func contentProblems(routeIDsInFile: Set<String>) -> [String] {
        var problems: [String] = []
        func check(_ isFine: Bool, _ problem: @autoclosure () -> String) {
            if !isFine { problems.append(problem()) }
        }

        for target in PlayTarget.allCases {
            check(routes.contains { $0.kind != .planned && $0.sources.contains(target) }, "No built route for \(target.rawValue)")
        }
        for route in routes {
            check(!route.title.isEmpty && !route.summary.isEmpty, "Route \(route.id) has no words")
            check(route.kind != .guide || !route.steps.isEmpty, "Guide route \(route.id) has no steps")
        }

        check(ladder.contains { $0.routes.contains(where: { route($0) != nil }) }, "No ladder rung has a route this build can read")
        for id in ladder.flatMap(\.routes) {
            check(routeIDsInFile.contains(id), "The ladder names route \(id), which isn't in the file")
        }

        check(!purchases.isEmpty, "No purchases")
        for id in purchases.flatMap(\.helpsRoutes) {
            check(routeIDsInFile.contains(id), "A purchase names route \(id), which isn't in the file")
        }

        let missingNotes = Self.notesTheRulesUse.subtracting(notes.map(\.id)).subtracting(retiredNotes)
        check(missingNotes.isEmpty, "Missing notes: \(missingNotes.sorted().joined(separator: ", "))")
        check(notes.allSatisfy { !$0.title.isEmpty && !$0.explanation.isEmpty }, "A note has no words")

        let limits = thresholds
        check((1...100_000).contains(limits.mbpsFor1080p), "mbpsFor1080p is out of range")
        check((1...100_000).contains(limits.mbpsFor4K), "mbpsFor4K is out of range")
        check(limits.mbpsFor4K >= limits.mbpsFor1080p, "mbpsFor4K is below mbpsFor1080p")
        check(limits.mbpsFor1440p >= limits.mbpsFor1080p && limits.mbpsFor1440p <= limits.mbpsFor4K, "mbpsFor1440p isn't between 1080p and 4K")
        check((1...1_000_000).contains(limits.ethernetGoodMbps), "ethernetGoodMbps is out of range")
        check((1...100).contains(limits.frameTimeMs), "frameTimeMs is out of range")
        check((1...1_000).contains(limits.forcedDisplayRateHz), "forcedDisplayRateHz is out of range")
        check((0...50).contains(limits.displayRateToleranceHz), "displayRateToleranceHz is out of range")
        check((1...1_000_000).contains(limits.captureUsbMbpsFor4K60), "captureUsbMbpsFor4K60 is out of range")
        check((0...1_000).contains(limits.encodeDroppedFramesAllowed), "encodeDroppedFramesAllowed is out of range")

        check(!headsets.isEmpty, "No headsets")
        check(Set(captureCards.personalModelPrefixes).isSuperset(of: ["iPhone", "iPad"]), "personalModelPrefixes must keep iPhone and iPad")
        check(!macVirtualDisplayNames.isEmpty, "No Mac Virtual Display names")
        // An empty string matches every name, so one would mark every device or display.
        let matchLists = [captureCards.personalModelPrefixes, captureCards.notCaptureCards, macVirtualDisplayNames] + captureCards.known.map(\.matchNames)
        check(matchLists.allSatisfy { !$0.contains("") }, "A name list holds an empty string")
        check(wording.screens.values.allSatisfy { !$0.isEmpty }, "A screen text is empty")

        if let tiers = tiersInFile {
            for id in tiers.values.flatMap({ $0.flatMap(\.routes) }) {
                check(routeIDsInFile.contains(id), "A tier names route \(id), which isn't in the file")
            }
        }
        return problems
    }
}
