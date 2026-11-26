// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// One platform, and everything about getting it as good as it can be: how well
// it suits the setup now, then each part its game travels through, in that
// order, each with what's known about it and the fixes and settings for it, and
// last what would go further. Parts it doesn't use aren't here.
//
// Mac games also has Mac Virtual Display's own settings after its path, and
// last, under its own heading, the internet connection multiplayer games use.
// Each row has a grade, shown as a colour and a symbol: green for as good as it
// gets for anyone, yellow for playable with a compromise that a fix, a setting
// or a better way would help, red for can't play now, grey for not known yet,
// and a blue "i" for a result nothing here can change.
// A row a test measures is that test, with what it finds out and its result.
//
// The platform's verdict is the same colours, from its parts: you open the app
// when you want to play, choose what to play, and see whether you can.

/// How good one thing is.
public enum ComponentGrade: Sendable, Equatable {
    /// As good as it gets for anyone. Green.
    case good
    /// Playable, with a compromise. Yellow.
    case couldBeBetter
    /// Can't play now. Red.
    case holdingBack
    /// Not known yet. Grey.
    case unknown
    /// As it is: a result nothing here can change, such as how fast this Mac
    /// encodes. A blue "i". Yellow is kept for what a fix, a setting or a
    /// better way would help, so this never counts toward the verdict.
    case info
}

/// Whether you can play a platform now: red, you can't; yellow, you can with a
/// compromise; green, as good as it gets for anyone; grey, it needs the network
/// test first. It comes from the first part in need, in the order the game
/// travels, and never from a part that matters only for some games.
public struct PlatformVerdict: Sendable, Equatable {
    public let grade: ComponentGrade
    /// Such as "Can't play now".
    public let headline: String
    /// Why, in one line. Nil when it's as good as it gets.
    public let reason: String?
    /// The part it comes from, which opens by itself. Nil when it's green, or
    /// yellow only because a better way needs something you don't have.
    public let part: FocusPart.Key?
}

/// The worst of several: red, then yellow, then green, then information. Grey
/// only when nothing is known, since not knowing one thing isn't worse than good.
public func worstGrade(_ grades: [ComponentGrade]) -> ComponentGrade {
    if grades.contains(.holdingBack) { return .holdingBack }
    if grades.contains(.couldBeBetter) { return .couldBeBetter }
    if grades.contains(.good) { return .good }
    if grades.contains(.info) { return .info }
    return .unknown
}

/// A test that measures a row: the question it answers and what it finds out.
public struct RowTest: Sendable, Equatable {
    public let test: SetupTest
    /// Such as "Is 4K worth it for you?"
    public let question: String
    /// What it finds out, and before it's first run, how it works.
    public let about: String
    /// It has a result, so running it again replaces that.
    public let hasRun: Bool
}

/// What a link is, for its badge in the panel.
public enum LinkIcon: Sendable, Equatable {
    case internet, wifi, ethernet
    /// A USB or HDMI cable, such as the strap's.
    case cable
    /// A console's own link, which this app can't see.
    case network
}

/// One thing about a part.
public struct ComponentRow: Sendable, Equatable, Identifiable {
    public let id: String
    /// Empty when the part's own name says it.
    public let title: String
    /// Short, such as "Cable, 1 Gbps" or "--". A test's result.
    public let value: String
    /// What it means.
    public let detail: String?
    public let grade: ComponentGrade
    /// The test that measures it. The row shows as that test.
    public let test: RowTest?
    /// For something this app can't see: what the person can say about it.
    public let ask: RowAsk?
    /// The stream test's picture, on its row.
    public let stream: StreamChart?

    init(_ id: String, _ title: String, _ value: String, _ grade: ComponentGrade, detail: String? = nil, test: RowTest? = nil, ask: RowAsk? = nil, stream: StreamChart? = nil) {
        self.stream = stream
        self.id = id
        self.title = title
        self.value = value
        self.detail = detail
        self.grade = grade
        self.test = test
        self.ask = ask
    }

    /// Something to press that opens a link, such as an email to send.
    public var link: RowLink? = nil
}

/// A button on a row that opens a link outside the app.
public struct RowLink: Sendable, Equatable {
    public let title: String
    public let url: URL
}

/// The stream test as a picture: its seconds from left to right, and how late
/// the frames of each tenth of a second came. A tenth with nothing is one the
/// stream never reached, because the connection had fallen too far behind.
public struct StreamChart: Sendable, Equatable {
    /// In ms, a tenth of a second each, for as far as frames arrived.
    public let lateMsByTenth: [Double]
    /// The whole test's length, in tenths of a second.
    public let tenths: Int
    /// The rates tried, in order, each for the same time.
    public let ratesMbps: [Double]
    /// Later than this shows as late.
    public let lateMs: Double
    /// The late mark in words, such as "50 ms late", and each rate, such as "15 Mbps".
    public let lateWords: String
    public let rateWords: [String]

    init?(_ result: StreamTestResult, _ catalogue: Catalogue) {
        guard let late = result.lateMsByTenth, let seconds = result.stepSeconds, !result.steps.isEmpty else { return nil }
        lateMsByTenth = late
        tenths = max(Int((seconds * 10).rounded()) * result.steps.count, late.count)
        ratesMbps = result.steps.map(\.rateMbps)
        lateMs = StreamTestMath.lateMs
        lateWords = catalogue.text(.streamChartLate, value: plainNumber(StreamTestMath.lateMs))
        rateWords = result.steps.map { catalogue.text(.streamChartRate, value: plainNumber($0.rateMbps)) }
    }
}

/// A question on a row this app can't check, so the person can sign it off:
/// one answer to tick, or a choice of a few. Saved in `PersonAnswers.saidSo`.
public struct RowAsk: Sendable, Equatable {
    public struct Option: Sendable, Equatable, Identifiable {
        public let value: String
        public let title: String
        public var id: String { value }
    }

    public let key: String
    public let options: [Option]
    public let chosen: String?
}

/// The console's own link, as the person said it is.
func consoleLinkRow(_ id: String, title: String = "", facts: SetupFacts, catalogue: Catalogue) -> ComponentRow {
    let said = facts.answers.saidSo[SaidSo.console]
    let ask = RowAsk(key: SaidSo.console, options: [
        RowAsk.Option(value: "cable", title: catalogue.text(.askCable)),
        RowAsk.Option(value: "wifi", title: catalogue.text(.askWifi)),
    ], chosen: said)
    switch said {
    case "cable": return ComponentRow(id, title, catalogue.text(.askCable), .good, detail: catalogue.text(.consoleSaidCable), ask: ask)
    case "wifi": return ComponentRow(id, title, catalogue.text(.askWifi), .couldBeBetter, detail: catalogue.text(.consoleSaidWifi), ask: ask)
    default: return ComponentRow(id, title, catalogue.text(.linkConsoleTitle), .unknown, detail: catalogue.text(.linkConsoleDetail), ask: ask)
    }
}

/// The "I have a Developer Strap" switch, at the top of the link into the
/// Vision Pro on a platform a strap can make better.
public struct StrapToggle: Sendable, Equatable {
    public let isOn: Bool
    /// This Mac can see the strap, so it stays on.
    public let isSeen: Bool
}

/// One part of a platform's panel: a device, the link between two, or Mac
/// Virtual Display's own settings.
public struct FocusPart: Sendable, Equatable, Identifiable {
    public enum Key: Codable, Sendable, Hashable {
        /// A device or a link on the picture.
        case part(PicturePart)
        /// Mac Virtual Display's settings, which have no part of their own.
        case virtualDisplay
        /// The game controller, on the device this way connects it to.
        case controller
        /// How the game is heard, on a way whose sound doesn't reach the Vision Pro.
        case sound
    }

    public enum Badge: Sendable, Equatable {
        /// A link, by what it is now, such as Wi-Fi or a cable.
        case link(LinkIcon)
        case device(TierDiagram.NodeKind)
        case multiplayer
        case virtualDisplay
        case controller
        case sound
    }

    public let key: Key
    /// What pointing at it lights on the picture.
    public let lights: Set<PicturePart>
    public let badge: Badge
    public let title: String
    /// Under its name: when it matters.
    public let note: String?
    /// It matters only for some games, so it never opens by itself.
    public let isOptional: Bool
    public let strapToggle: StrapToggle?
    public let rows: [ComponentRow]
    /// Its fixes and settings. Tests are on their rows.
    public let improvements: [Improvement]
    /// Steps to follow, such as pairing a controller.
    public var guide: PartGuide? = nil
    /// How to set it up, kept behind an "i" because it's needed once, such as a
    /// capture card's steps for this way.
    public var setup: PartGuide? = nil
    /// For the sound part: the ways to hear it, and which is chosen.
    public var soundChoice: SoundChoice? = nil

    public var id: Key { key }
    public var grade: ComponentGrade { worstGrade(rows.map(\.grade)) }
}

/// What the platform screen shows, the same in both apps: the platform chosen,
/// and each platform's open parts. Between the Mac and the Vision Pro the
/// newest wins, so opening a part on one opens it on the other.
public struct ScreenState: Codable, Sendable, Equatable {
    public var platform: PlayTarget?
    /// By `PlayTarget` raw value. A platform not here yet opens the part its verdict comes from.
    public var openParts: [String: [FocusPart.Key]]
    /// Where the picture's pieces were dragged to, by piece. A device keeps its
    /// centre; a line's words keep how far they were moved from the line's middle.
    /// A piece not here sits where it always has.
    public var layout: [String: PicturePoint]
    /// How strongly the parts the open platform doesn't use show, 0 to 1.
    /// Nil is the usual amount.
    public var fade: Double?
    /// "Only what's used": the picture shows only the open platform's way,
    /// in a line from the game to the Vision Pro, with the rest dimmed in a
    /// row under it. Nil is off, the whole home.
    public var simplePicture: Bool?
    /// When it last changed, on whichever device changed it.
    public var changedOn: Date?

    public init(platform: PlayTarget? = nil, openParts: [String: [FocusPart.Key]] = [:], layout: [String: PicturePoint] = [:], changedOn: Date? = nil) {
        self.platform = platform
        self.openParts = openParts
        self.layout = layout
        self.changedOn = changedOn
    }

    // Saved and sent state must survive a platform or part this build doesn't know.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        platform = try c.decodeIfPresent(String.self, forKey: .platform).flatMap(PlayTarget.init(rawValue:))
        // Part by part, so one part this build doesn't know costs only itself,
        // not every platform's open parts.
        let parts = (try? c.decodeIfPresent([String: [KnownOrNot<FocusPart.Key>]].self, forKey: .openParts)) ?? [:]
        openParts = parts.mapValues { $0.compactMap(\.value) }
        layout = (try? c.decodeIfPresent([String: PicturePoint].self, forKey: .layout)) ?? [:]
        fade = try? c.decodeIfPresent(Double.self, forKey: .fade)
        simplePicture = try? c.decodeIfPresent(Bool.self, forKey: .simplePicture)
        changedOn = try c.decodeIfPresent(Date.self, forKey: .changedOn)
    }

    /// The open parts of one platform, or nil before it's been opened.
    public func open(on target: PlayTarget) -> Set<FocusPart.Key>? {
        openParts[target.rawValue].map(Set.init)
    }

    /// Changes it as the person's own change, dated now.
    public mutating func change(_ apply: (inout ScreenState) -> Void) {
        var changed = self
        apply(&changed)
        guard changed.platform != platform || changed.openParts != openParts || changed.layout != layout || changed.fade != fade || changed.simplePicture != simplePicture else { return }
        changed.changedOn = Date()
        self = changed
    }

    public mutating func setOpen(_ keys: Set<FocusPart.Key>, on target: PlayTarget) {
        change { $0.openParts[target.rawValue] = keys.sorted { String(describing: $0) < String(describing: $1) } }
    }

    /// The newer of two. With no date on either, this one stays.
    ///
    /// - Parameter fromOlderApp: the other came from an app too old to know
    ///   "Only what's used", or every part: it drops them when it reads ours.
    ///   So ours are kept: the switch, and the open parts of any platform its
    ///   copy has none for.
    public func newest(_ other: ScreenState?, fromOlderApp: Bool = false) -> ScreenState {
        guard let other, let theirs = other.changedOn else { return self }
        if let ours = changedOn, theirs == ours {
            // The same change on both, saved by an older app without what it
            // didn't know: the side missing something takes it from the other.
            var filled = self
            if filled.simplePicture == nil { filled.simplePicture = other.simplePicture }
            filled.openParts = other.openParts.merging(openParts) { _, ours in ours }
            return filled
        }
        if let ours = changedOn, theirs < ours { return self }
        guard fromOlderApp else { return other }
        var kept = other
        kept.simplePicture = simplePicture
        kept.openParts = openParts.merging(other.openParts) { _, theirs in theirs }
        return kept
    }
}

/// A value that decodes to nothing, rather than failing, when this build doesn't know it.
private struct KnownOrNot<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// A point on the picture, in its own size.
public struct PicturePoint: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Everything about one platform, for the screen focused on it.
public struct PlatformFocus: Sendable, Equatable {
    public let target: PlayTarget
    /// Whether you can play it now.
    public let verdict: PlatformVerdict
    /// The way it's played, such as "Mac Virtual Display by cable".
    public let wayTitle: String?
    /// That way's route, for its path on the picture.
    public let routeID: String?
    /// Where the game controller connects on that way.
    public var controller: ControllerLink? = nil
    /// In the order the game travels.
    public let parts: [FocusPart]
    /// Fixes and settings with no part of their own on this path.
    public let otherImprovements: [Improvement]
    /// What the next tier takes. Nil on the best one.
    public let goFurther: Improvement?
    /// How to start playing on this way, once it's green.
    public var play: PlayGuide? = nil
    /// Every way to play this platform, to choose from. Empty when there's one.
    public var ways: [WayChoice] = []

    /// The part the verdict comes from, which opens by itself.
    public var worstPart: FocusPart? {
        verdict.part.flatMap { key in parts.first { $0.key == key } }
    }

    /// False for a way played with the Vision Pro alone, so the Vision Pro needn't
    /// wait for the Mac or ask loudly for it. True when no way is known.
    public func usesMac(_ catalogue: Catalogue) -> Bool {
        routeID.flatMap(catalogue.route)?.usesMac ?? true
    }

    /// True when it can't be judged until the Mac app connects.
    public var waitsForMac: Bool {
        parts.contains { part in !part.isOptional && part.rows.contains { $0.id == macAwayRowID } }
    }

    /// The part a click on the picture opens. The router isn't a part, so it
    /// opens the links that reach it.
    public func keys(opening picturePart: PicturePart) -> [FocusPart.Key] {
        if parts.contains(where: { $0.key == .part(picturePart) }) { return [.part(picturePart)] }
        guard case .device(let spot) = picturePart else { return [] }
        return parts.compactMap { part in
            guard case .part(let other) = part.key, case .link = other, other.devices.contains(spot) else { return nil }
            return part.key
        }
    }
}

/// Steps that walk a person through putting a part right, such as pairing a
/// controller, in order.
public struct PartGuide: Sendable, Equatable {
    /// One step, in words, with a picture when the words need one.
    public struct Step: Sendable, Equatable {
        public let text: String
        public var picture: Picture? = nil
    }

    /// A picture an app draws beside a step.
    public enum Picture: Sendable, Equatable {
        /// A PS5 controller with its Create and PS buttons and its light bar marked.
        case controllerPairButtons
    }

    public let title: String
    public let steps: [Step]
    /// True when the Mac's Bluetooth settings are the place to finish it.
    public let opensBluetooth: Bool
}

/// A part before its fixes and settings are placed.
private struct Draft {
    var key: FocusPart.Key
    var lights: Set<PicturePart>
    var badge: FocusPart.Badge
    var title: String
    var note: String? = nil
    var isOptional = false
    var strapToggle: StrapToggle? = nil
    var rows: [ComponentRow]
    var guide: PartGuide? = nil
    var setup: PartGuide? = nil
    var soundChoice: SoundChoice? = nil
}

/// The ways to hear a game whose sound doesn't reach the Vision Pro, to choose from.
public struct SoundChoice: Sendable, Equatable {
    public struct Option: Sendable, Equatable, Identifiable {
        public let way: SoundWay
        public let title: String
        public let detail: String
        public var id: SoundWay { way }
    }

    public let options: [Option]
    public let chosen: SoundWay?
}

extension SoundWay {
    var titleKey: ScreenText {
        switch self {
        case .tv: .soundTV
        case .consoleHeadphones: .soundHeadphones
        case .fromMac: .soundFromMac
        case .consoleBluetooth: .soundBluetooth
        }
    }

    var detailKey: ScreenText {
        switch self {
        case .tv: .soundTVDetail
        case .consoleHeadphones: .soundHeadphonesDetail
        case .fromMac: .soundFromMacDetail
        case .consoleBluetooth: .soundBluetoothDetail
        }
    }

    /// Its name on the screen.
    public func title(_ catalogue: Catalogue) -> String { catalogue.text(titleKey) }

    /// Its name under its node on the picture, where there's little room.
    public func shortTitle(_ catalogue: Catalogue) -> String {
        switch self {
        case .tv: catalogue.text(.soundTV)
        case .consoleHeadphones: catalogue.text(.soundHeadphonesShort)
        case .fromMac: catalogue.text(.soundFromMac)
        case .consoleBluetooth: catalogue.text(.soundBluetoothShort)
        }
    }
}

/// True when the Mac has a capture device's sound to send: as the Mac sees its
/// own inputs, or as it told the Vision Pro.
private func macHasCaptureSound(_ facts: SetupFacts, _ catalogue: Catalogue) -> Bool {
    guard let mac = facts.mac else { return false }
    return mac.captureSound == true || mac.captureSoundInput(catalogue: catalogue) != nil
}

/// True when the Mac relays the sound, or is ready to, while Mac Virtual
/// Display shows its desktop in the Vision Pro.
public func soundLagsBehindDesktop(_ facts: SetupFacts, _ catalogue: Catalogue) -> Bool {
    facts.soundWay == .fromMac && facts.mac?.visionVirtualDisplayActive == true
        && (facts.headset?.soundFromMac == true || macHasCaptureSound(facts, catalogue))
}

/// True when the Mac is on a network cable with its Wi-Fi also on. The sound
/// goes by the cable, but the Mac's Wi-Fi still talks to the Vision Pro in the
/// background, and that takes the Vision Pro's radio off the sound.
func macWifiDisturbsSound(_ facts: SetupFacts) -> Bool {
    facts.mac?.isOnEthernet == true && facts.mac?.wifi != nil
}

/// True when the Mac is on Wi-Fi with no network cable. Its sound then
/// crosses Wi-Fi twice, and the Mac's own radio hands it over in bursts.
func macSendsSoundOverWifi(_ facts: SetupFacts) -> Bool {
    facts.mac?.isOnEthernet != true && facts.mac?.wifi != nil
}

/// The sound part: how they hear a way that plays in Vision Captain's viewer,
/// whose sound visionOS doesn't pass on. Chosen from four ways; the Mac's relay
/// counts as chosen while it plays.
private func soundDraft(_ facts: SetupFacts, macIsLive: Bool, _ catalogue: Catalogue) -> Draft {
    let chosen = facts.soundWay
    let options = SoundWay.allCases.map { SoundChoice.Option(way: $0, title: catalogue.text($0.titleKey), detail: catalogue.text($0.detailKey)) }
    let row: ComponentRow
    switch chosen {
    case nil:
        row = ComponentRow("sound.way", "", catalogue.text(.soundChoose), .unknown, detail: catalogue.text(.soundExplainer))
    case .fromMac where !macIsLive:
        // In the Vision Pro, with Vision Captain not open on the Mac: there is
        // no sound at all, whatever the Mac last said it had. Red, so the
        // picture shows what's wrong (found in play, 21 Nov 2026: the Mac's app had
        // quit and nothing on the picture said so).
        row = ComponentRow("sound.macAway", "", catalogue.text(.soundFromMac), .holdingBack, detail: catalogue.text(.soundFromMacAway))
    case .fromMac where soundLagsBehindDesktop(facts, catalogue):
        // Measured 20 Nov 2026: with Mac Virtual Display open the sound came
        // in gulps and settled about 70 ms behind the picture; with it closed,
        // within 10 ms. Its own row, so the picture can tell it from waiting.
        row = ComponentRow("sound.desktop", "", catalogue.text(.soundFromMac), .couldBeBetter, detail: catalogue.text(.soundFromMacDesktopOpen))
    case .fromMac where macWifiDisturbsSound(facts) && (facts.headset?.soundFromMac == true || macHasCaptureSound(facts, catalogue)):
        // Measured 22 Nov 2026: with the Mac on a cable and its Wi-Fi also on,
        // the sound reached the Vision Pro in clumps, with pauses of 416 ms
        // whenever the Mac's screen or Wi-Fi changed state, and a steady
        // trickle was lost. With its Wi-Fi off, 31 minutes with nothing lost.
        // The Mac's app can't switch Wi-Fi off, so it says to.
        var wifiRow = ComponentRow("sound.macWifi", "", catalogue.text(.soundFromMac), .couldBeBetter, detail: catalogue.text(.soundFromMacWifiOn))
        #if os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension") {
            wifiRow.link = RowLink(title: catalogue.text(.soundFromMacWifiButton), url: url)
        }
        #endif
        row = wifiRow
    case .fromMac where macSendsSoundOverWifi(facts) && (facts.headset?.soundFromMac == true || macHasCaptureSound(facts, catalogue)):
        // Measured 26 Nov 2026: with the Mac on Wi-Fi alone the sound came
        // in bursts about twice a second (57 to 59 waits over 30 ms in each
        // half minute, up to 93 ms) and played 82 ms after the picture; on
        // a cable, 0 or 1 waits and 20 ms. Nothing was lost either way.
        row = ComponentRow("sound.macOnWifi", "", catalogue.text(.soundFromMac), .couldBeBetter, detail: catalogue.text(.soundFromMacOnWifi))
    case .fromMac where facts.headset?.soundFromMac != true && macHasCaptureSound(facts, catalogue):
        // The stick is in: nothing is missing, it just isn't playing now.
        row = ComponentRow("sound.way", "", catalogue.text(.soundFromMac), .good, detail: catalogue.text(.soundFromMacReady))
    case .fromMac where facts.headset?.soundFromMac != true:
        // A Mac app from before it said whether it has a capture device's sound
        // (1.1 (4) and earlier) never sends it to this Vision Pro, which asks only
        // when it does. Only while the Mac is connected: a copy saved earlier may
        // be from before it was updated.
        let tooOld = macIsLive && facts.mac.map { $0.captureSound == nil } == true
        row = ComponentRow("sound.way", "", catalogue.text(.soundFromMac), .couldBeBetter, detail: catalogue.text(tooOld ? .soundFromMacUpdate : .soundFromMacWaiting))
    case let way?:
        row = ComponentRow("sound.way", "", catalogue.text(way.titleKey), .good, detail: catalogue.text(way.detailKey))
    }
    return Draft(key: .sound, lights: [], badge: .sound, title: catalogue.text(.focusSound), rows: [row], soundChoice: SoundChoice(options: options, chosen: chosen))
}

/// The platform on its own tier's way. When that way can't work right now, the
/// best lower way that can is shown instead, with a verdict that says so and
/// names the better way and what stops it, such as PS5 in Vision Captain while a
/// capture card on the Mac waits for Mac Virtual Display.
///
/// - Parameters:
///   - headsetApp: whether Vision HDMI is open and connected in the Vision Pro.
///     It's shown, but playing doesn't need it, so it never changes the verdict.
///   - testedOn: `networkConnectionKey` when the network result arrived.
public func platformFocus(for target: PlayTarget, facts: SetupFacts, findings: TestFindings, headsetApp: LinkSituation.HeadsetApp = .notSeen, catalogue: Catalogue, testedOn: String? = nil) -> PlatformFocus {
    let routes = wayRoutes(for: target, catalogue: catalogue)
    // The way they chose, while it's still one of this platform's.
    var focus = facts.answers.chosenWays[target.rawValue]
        .flatMap { id in routes.first { $0.id == id } }
        .map { platformFocus(for: target, on: $0, facts: facts, findings: findings, headsetApp: headsetApp, catalogue: catalogue, testedOn: testedOn) }
        ?? bestFocus(for: target, facts: facts, findings: findings, headsetApp: headsetApp, catalogue: catalogue, testedOn: testedOn)
    // Every way, to choose from, when there's more than one (decided 18 Nov 2026).
    if routes.count > 1 {
        // Each way's mark says whether that way works, from its own parts. That a
        // better way exists is the verdict's to say, not the list's (decided 19 Nov 2026).
        func own(_ parts: [FocusPart]) -> ComponentGrade {
            verdict(parts, goFurther: nil, byOwnHardware: facts.answers.judgesByOwnHardware, catalogue: catalogue).grade
        }
        focus.ways = routes.map { route in
            let grade = route.id == focus.routeID ? own(focus.parts)
                : own(platformFocus(for: target, on: route, facts: facts, findings: findings, headsetApp: headsetApp, catalogue: catalogue, testedOn: testedOn).parts)
            return WayChoice(routeID: route.id, title: route.title, startsOn: route.play?.startsOn ?? .mac, grade: grade, isChosen: route.id == focus.routeID, titleSaysWhere: route.play?.remotePlay == true)
        }
    }
    return focus.sayingWhatTheBetterWayNeeds(facts: facts, findings: findings, headsetApp: headsetApp, catalogue: catalogue, testedOn: testedOn)
}

extension PlatformFocus {
    /// When the verdict is "Better still: …" and that better way can't work right
    /// now with what they have, the verdict also says what stops it, so its red
    /// mark in the list of ways is explained (decided 19 Nov 2026).
    func sayingWhatTheBetterWayNeeds(facts: SetupFacts, findings: TestFindings, headsetApp: LinkSituation.HeadsetApp, catalogue: Catalogue, testedOn: String?) -> PlatformFocus {
        guard verdict.part == nil, let reason = verdict.reason, let goFurther, !goFurther.needsNewGear, !goFurther.isPlannedOnly,
              let rungID = goFurther.id.split(separator: ":").last.map(String.init),
              let rung = catalogue.ladder.first(where: { $0.id == rungID }),
              let better = rung.routes.compactMap(catalogue.route).first(where: { $0.kind != .planned })
        else { return self }
        let there = platformFocus(for: target, on: better, facts: facts, findings: findings, headsetApp: headsetApp, catalogue: catalogue, testedOn: testedOn)
        guard there.verdict.grade == .holdingBack, let row = there.worstPart?.rows.first(where: { $0.grade == .holdingBack }) else { return self }
        let why = row.detail.flatMap { $0.isEmpty ? nil : $0 } ?? "\(row.title.isEmpty ? there.worstPart?.title ?? "" : row.title): \(row.value)"
        var copy = PlatformFocus(
            target: target,
            verdict: PlatformVerdict(grade: verdict.grade, headline: verdict.headline, reason: "\(reason) \(why)", part: nil),
            wayTitle: wayTitle,
            routeID: routeID,
            controller: controller,
            parts: parts,
            otherImprovements: otherImprovements,
            goFurther: goFurther,
            play: play
        )
        copy.ways = ways
        return copy
    }
}

/// A platform's ways that are built, best first: those of its highest medal
/// first, on every platform (decided 26 Nov 2026). Only the list's order is
/// set here: which way is chosen by default is still `bestFocus`'s to say.
func wayRoutes(for target: PlayTarget, catalogue: Catalogue) -> [Route] {
    var seen = Set<String>()
    let routes = catalogue.tiers(for: target).reversed()
        .flatMap { $0.routes.compactMap(catalogue.route) }
        .filter { $0.kind != .planned && $0.sources.contains(target) && seen.insert($0.id).inserted }
    return Array(routes)
}

/// One way to play a platform, for the person to choose: where it starts and how it is now.
public struct WayChoice: Sendable, Equatable, Identifiable {
    public let routeID: String
    public let title: String
    public let startsOn: StepPlace
    public let grade: ComponentGrade
    public let isChosen: Bool
    /// The title names the app the way runs in, so it needs no "in the Vision
    /// Pro" after it: "Remote Play in Vision Captain" (decided 26 Nov 2026).
    public var titleSaysWhere = false
    public var id: String { routeID }

    /// Its line in the drop-down: the title, with where it starts added unless
    /// the title already says, as in "Portal, in the Vision Pro" but "Capture
    /// card through your Mac", or names the app it runs in, as "Remote Play in
    /// Vision Captain" does.
    public func menuTitle(_ catalogue: Catalogue) -> String {
        if titleSaysWhere { return title }
        let place: (name: ScreenText, words: ScreenText)
        switch startsOn {
        case .headset: place = (.waysStartsHeadset, .waysInHeadset)
        case .mac: place = (.waysStartsMac, .waysOnMac)
        case .both, .console: return title
        }
        return title.localizedCaseInsensitiveContains(catalogue.text(place.name)) ? title : catalogue.text(place.words, value: title)
    }
}

/// The way this app thinks is best: the medal you're at, or a lower one that
/// works while that one can't.
private func bestFocus(for target: PlayTarget, facts: SetupFacts, findings: TestFindings, headsetApp: LinkSituation.HeadsetApp, catalogue: Catalogue, testedOn: String?) -> PlatformFocus {
    let route = tierRoute(for: target, facts: facts, findings: findings, catalogue: catalogue)
    let best = platformFocus(for: target, on: route, facts: facts, findings: findings, headsetApp: headsetApp, catalogue: catalogue, testedOn: testedOn)
    guard best.verdict.grade == .holdingBack || best.waitsForMac, let route else { return best }
    let below = tierPositions(for: target, facts: facts, findings: findings, catalogue: catalogue)
        .filter { $0.status == .done }
        .reversed()
    for tier in below {
        for lower in tier.rung.routes.compactMap(catalogue.route) where lower.kind != .planned && lower.id != route.id {
            let fallback = platformFocus(for: target, on: lower, facts: facts, findings: findings, headsetApp: headsetApp, catalogue: catalogue, testedOn: testedOn)
            guard fallback.verdict.grade != .holdingBack, !fallback.waitsForMac else { continue }
            return fallback.fallingBack(from: best, better: route, way: lower, catalogue: catalogue)
        }
    }
    return best
}

extension PlatformFocus {
    /// This lower way's focus, with a verdict that says it's for now, and why
    /// the better way can't work yet.
    func fallingBack(from best: PlatformFocus, better: Route, way: Route, catalogue: Catalogue) -> PlatformFocus {
        let blocked = best.worstPart?.rows.first { $0.grade == .holdingBack }
        let why = best.waitsForMac ? catalogue.text(.focusOpenMacApp) : blocked.map { row in
            row.detail.flatMap { $0.isEmpty ? nil : $0 } ?? "\(row.title.isEmpty ? best.worstPart?.title ?? "" : row.title): \(row.value)"
        } ?? ""
        let fill = ["way": way.title, "better": better.title, "why": why]
        let checked = verdict.grade != .unknown
        let grade: ComponentGrade = checked ? .couldBeBetter : .unknown
        let reason = catalogue.text(checked ? .verdictFallback : .verdictFallbackCheck, fill: fill)
        let headline = catalogue.text(checked ? .verdictCompromise : .verdictUnknown)
        return PlatformFocus(
            target: target,
            verdict: PlatformVerdict(grade: grade, headline: headline, reason: reason.trimmingCharacters(in: .whitespaces), part: verdict.part),
            wayTitle: wayTitle,
            routeID: routeID,
            controller: controller,
            parts: parts,
            otherImprovements: otherImprovements,
            goFurther: goFurther,
            play: play
        )
    }
}

/// One way to play, as the panel shows it.
private func platformFocus(for target: PlayTarget, on route: Route?, facts: SetupFacts, findings: TestFindings, headsetApp: LinkSituation.HeadsetApp, catalogue: Catalogue, testedOn: String?) -> PlatformFocus {
    let path = route.flatMap { route in
        wayTier(route: route.id, target: target, facts: facts, findings: findings, catalogue: catalogue)
            .flatMap { makeWayDiagram(route, on: $0, facts: facts, findings: findings, catalogue: catalogue, testedOn: testedOn) }
            .flatMap(wayPath)
    }
    // A next medal none of whose ways is built isn't offered at all (decided 18 Nov 2026).
    let all = improvements(for: target, on: route, facts: facts, findings: findings, catalogue: catalogue, testedOn: testedOn)
        .filter { !$0.isPlannedOnly }
    var leftOver = all.filter { $0.kind == .fix || $0.kind == .setting }

    var drafts: [Draft] = []

    // Devices and links in the order the game travels. A device this app can't
    // see anything about, such as the router or a console, isn't a part.
    let strapHelps = strapCanHelp(target, catalogue: catalogue)
    let least = catalogue.tiers(for: target).compactMap { $0.diagram?.needMbps }.min()
    if let path {
        // A way from the internet, such as GeForce NOW, never touches this Mac.
        let overInternet = path.legs.contains { $0.link.kind == .internet }
        for (index, device) in path.devices.enumerated() {
            let rows = deviceRows(device.node.kind, wayUsesMac: route.map(\.usesMac), facts: facts, headsetApp: headsetApp, catalogue: catalogue)
            if !rows.isEmpty {
                let part = PicturePart.device(device.spot)
                // A capture card's setup is this way's own steps, from the HDCP
                // setting to where the card plugs in (decided 18 Nov 2026).
                let setup = device.node.kind == .captureCard ? route.map { route in
                    PartGuide(title: catalogue.text(.cardSetupTitle), steps: route.steps.filter { $0.place != nil }.map { PartGuide.Step(text: $0.text) }, opensBluetooth: false)
                } : nil
                drafts.append(Draft(key: .part(part), lights: [part], badge: .device(device.node.kind), title: device.node.name, rows: rows, setup: setup))
            }
            guard path.legs.indices.contains(index) else { continue }
            let leg = path.legs[index]
            let part = PicturePart.between(leg.from, leg.to)
            // A strap joins the Vision Pro to the rest, so its switch is on the
            // link into the Vision Pro, whichever way that link goes now.
            let toggle = strapHelps && leg.to == .headset ? strapToggle(facts, catalogue) : nil
            var (title, note) = legTitle(leg.link, facts: facts, catalogue: catalogue)
            // The console's own link, named for the console, such as "PS5's connection".
            if leg.link.kind == .consoleNetwork {
                (title, note) = (catalogue.text(.focusConsoleConnection, value: device.node.name), leg.link.title)
            }
            drafts.append(Draft(key: .part(part), lights: [part], badge: .link(linkIcon(leg.link, facts: facts, catalogue: catalogue)), title: title, note: note, strapToggle: toggle, rows: legRows(leg, least: least, overInternet: overInternet, remotePlay: route?.play?.remotePlay == true, macAlone: findings.macIsLive && headsetApp != .connected, facts: facts, findings: findings, catalogue: catalogue, testedOn: testedOn)))
        }
    }

    // The game controller, on the device this way connects it to, when this app
    // can see that device: the Mac or the Vision Pro. Playing needs one.
    if let link = route?.controller, link.to != .console {
        drafts.append(controllerDraft(link, facts: facts, findings: findings, catalogue: catalogue))
    }
    // A way that plays in Vision Captain's viewer has no sound in the Vision Pro
    // unless the Mac relays it, so how it's heard is a part of its own.
    if route?.play?.viewer == true {
        drafts.append(soundDraft(facts, macIsLive: findings.macIsLive, catalogue))
    }

    // Mac Virtual Display's settings, last, since it's what you look at in the
    // Vision Pro. Its settings there are here and with no other part.
    var displaySettings: [Improvement] = []
    if let into = path?.legs.last(where: { $0.to == .headset }), [.virtualDisplay, .strapCable].contains(into.link.kind) {
        let rows = [displaySizeRow(facts, catalogue)]
        let settings = leftOver.filter { $0.kind == .setting && $0.parts == [.device(.headset)] }
        leftOver.removeAll { settings.contains($0) }
        // A size that's already Standard needs no setting saying to choose it.
        let isStandard = rows.contains { $0.id == "display.size" && $0.grade == .good }
        displaySettings = isStandard ? [] : settings
        drafts.append(Draft(key: .virtualDisplay, lights: [.device(.headset)], badge: .virtualDisplay, title: catalogue.text(.focusDisplaySettings), rows: rows))
    }

    // Multiplayer Mac games play over this Mac's own internet connection,
    // through the router. Nothing else on Mac games does, so it's last, under
    // its own heading, and never decides the verdict.
    if target == .macGames {
        let link = PicturePart.between(.mac, .router)
        drafts.append(Draft(key: .part(link), lights: [link], badge: .multiplayer, title: catalogue.text(.focusMultiplayer), isOptional: true, rows: [macConnectionRow(facts, catalogue, testedOn, forMultiplayer: true), internetRow(facts, catalogue)]))
    } else if target.console != nil {
        // A console plays online over its own link to the router, which this app
        // can't see, and the home's internet, as this Mac measured it (decided
        // 18 Nov 2026). Keyed by the router, so it never clashes with a way that
        // uses the console's link itself, such as Remote Play.
        let link = PicturePart.between(.source, .router)
        let name = catalogue.wording.label(for: target)
        let console = consoleLinkRow("multiplayer.console", title: catalogue.text(.focusConsoleConnection, value: name), facts: facts, catalogue: catalogue)
        // The internet test runs on this Mac. Over its Wi-Fi it adds delay a
        // console on a cable doesn't see, so say so, and how to test the console.
        var internet = internetRow(facts, catalogue)
        if facts.mac?.isOnEthernet != true {
            let more = catalogue.text(.consoleInternetFromMac, value: name)
            internet = ComponentRow(internet.id, internet.title, internet.value, internet.grade, detail: [internet.detail, more].compactMap { $0 }.joined(separator: " "), test: internet.test)
        }
        drafts.append(Draft(key: .part(.device(.router)), lights: [link], badge: .multiplayer, title: catalogue.text(.focusConsoleOnline, value: name), isOptional: true, rows: [console, internet]))
    }

    // While the Mac app isn't connected, what it last said may have changed, so
    // a part that touches the Mac says so instead, and has no fixes. Tests keep
    // their results, which don't change with the Mac. A way played with the
    // Vision Pro alone, such as a card on its strap, is judged from what the
    // Vision Pro sees (decided 19 Nov 2026).
    if !findings.macIsLive, route?.usesMac ?? true {
        for index in drafts.indices where touchesMac(drafts[index]) {
            let tests = drafts[index].rows.filter { $0.test != nil }
            drafts[index].rows = [ComponentRow(macAwayRowID, catalogue.text(.compMacAway), catalogue.text(.compNoValue), .unknown, detail: catalogue.text(.focusOpenMacApp))] + tests
            leftOver.removeAll { $0.kind == .fix && !$0.parts.isDisjoint(with: drafts[index].lights) }
        }
    }

    // Each other fix and setting goes with the first part it's about.
    let parts = drafts.map { draft in
        let mine: [Improvement]
        if draft.key == .virtualDisplay {
            mine = displaySettings
        } else {
            mine = leftOver.filter { !$0.parts.isDisjoint(with: draft.lights) }
            leftOver.removeAll { !$0.parts.isDisjoint(with: draft.lights) }
        }
        return FocusPart(key: draft.key, lights: draft.lights, badge: draft.badge, title: draft.title, note: draft.note, isOptional: draft.isOptional, strapToggle: draft.strapToggle, rows: draft.rows, improvements: mine, guide: draft.guide, setup: draft.setup, soundChoice: draft.soundChoice)
    }
    let goFurther = all.first { $0.kind == .nextTier }
    return PlatformFocus(
        target: target,
        verdict: verdict(parts, goFurther: goFurther, byOwnHardware: facts.answers.judgesByOwnHardware, catalogue: catalogue),
        wayTitle: route?.title,
        routeID: route?.id,
        controller: route?.controller,
        parts: parts,
        otherImprovements: leftOver,
        goFurther: goFurther,
        play: route?.play
    )
}

/// Red if anything stops you playing; grey if the network test is needed and
/// hasn't been run on this connection, or a stream comes over the internet and
/// no internet test has measured it; yellow for a compromise, or a better way
/// that needs something you don't have; otherwise green. Parts that matter only
/// for some games don't count.
///
/// - Parameter byOwnHardware: green is the best with your own hardware, so a
///   better way that needs new gear leaves it green, still saying "Better
///   still: …". A better way you could take with what you have, and a
///   compromise in your own setup, stay yellow.
private func verdict(_ parts: [FocusPart], goFurther: Improvement?, byOwnHardware: Bool, catalogue: Catalogue) -> PlatformVerdict {
    let needed = parts.filter { !$0.isOptional }
    // Of the parts with such a row, one with something to do comes first.
    func first(where test: (ComponentRow) -> Bool) -> (part: FocusPart, row: ComponentRow)? {
        let these = needed.filter { $0.rows.contains(where: test) }
        guard let part = these.first(where: { !$0.improvements.isEmpty }) ?? these.first,
              let row = part.rows.first(where: test) else { return nil }
        return (part, row)
    }
    // What, in short. Why is in the part, which opens below.
    func because(_ found: (part: FocusPart, row: ComponentRow)) -> String {
        "\(found.row.title.isEmpty ? found.part.title : found.row.title): \(found.row.value)"
    }
    if let found = first(where: { $0.grade == .holdingBack }) {
        return PlatformVerdict(grade: .holdingBack, headline: catalogue.text(.verdictCant), reason: because(found), part: found.part.key)
    }
    // Waiting for the Mac app: the verdict says so, and no part needs opening.
    if first(where: { $0.id == macAwayRowID }) != nil {
        return PlatformVerdict(grade: .unknown, headline: catalogue.text(.verdictUnknown), reason: catalogue.text(.focusOpenMacApp), part: nil)
    }
    if let found = first(where: { $0.grade == .unknown && $0.test?.test == .network }) {
        return PlatformVerdict(grade: .unknown, headline: catalogue.text(.verdictUnknown), reason: catalogue.text(.verdictCheckFirst), part: found.part.key)
    }
    // A stream from the internet, such as GeForce NOW's, with the internet never
    // measured by either device: not known to carry it yet (decided 18 Nov 2026).
    if let found = first(where: { $0.grade == .unknown && $0.id.hasPrefix("leg.") && ($0.test?.test == .headsetInternet || $0.test?.test == .internet) }) {
        return PlatformVerdict(grade: .unknown, headline: catalogue.text(.verdictUnknown), reason: catalogue.text(.verdictCheckInternetFirst), part: found.part.key)
    }
    if let found = first(where: { $0.grade == .couldBeBetter }) {
        return PlatformVerdict(grade: .couldBeBetter, headline: catalogue.text(.verdictCompromise), reason: because(found), part: found.part.key)
    }
    if let goFurther {
        let better = catalogue.text(.verdictBetterStill, value: goFurther.tierName ?? goFurther.title)
        if byOwnHardware, goFurther.needsNewGear {
            return PlatformVerdict(grade: .good, headline: catalogue.text(.verdictBestYours), reason: better, part: nil)
        }
        return PlatformVerdict(grade: .couldBeBetter, headline: catalogue.text(.verdictCompromise), reason: better, part: nil)
    }
    return PlatformVerdict(grade: .good, headline: catalogue.text(.verdictBest), reason: nil, part: nil)
}

/// The internet as online games feel it: its delay while busy. Green at or under
/// the catalogue's limit, otherwise a compromise that a cable or a quieter
/// network helps. Speeds are shown, but games online need little of them.
private func internetRow(_ facts: SetupFacts, _ catalogue: Catalogue) -> ComponentRow {
    let title = catalogue.text(.compMacInternet)
    let test = rowTest(.internet, hasRun: facts.testResults.internet != nil, catalogue: catalogue)
    guard let result = facts.currentInternet else {
        let stale = facts.testResults.internet != nil
        return ComponentRow("mac.internet", title, catalogue.text(.compNotTested), .unknown, detail: stale ? catalogue.text(.netTestStale) : nil, test: test)
    }
    let good = result.busyDelayMs <= catalogue.thresholds.internetGoodBusyDelayMs
    let speeds = catalogue.text(.testInternetDetail, fill: [
        "down": speedWords(Int(result.downloadMbps.rounded())),
        "up": speedWords(Int(result.uploadMbps.rounded())),
        "idle": plainNumber(result.idleDelayMs.rounded()),
    ])
    let detail = good ? speeds : "\(speeds) \(catalogue.text(.testInternetBusy))"
    return ComponentRow("mac.internet", title, catalogue.text(.testInternetValue, value: plainNumber(result.busyDelayMs.rounded())), good ? .good : .couldBeBetter, detail: detail, test: test)
}

/// How the internet test came out, for the picture's line to the internet.
public func internetStatus(facts: SetupFacts, catalogue: Catalogue) -> ComponentRow {
    internetRow(facts, catalogue)
}

/// A row that says this part waits for the Mac app.
let macAwayRowID = "mac.away"

/// A part whose state comes from the Mac: the Mac, a link to it, a capture
/// card it reads, or Mac Virtual Display's settings.
/// The controller: connected and named, or not connected, with the steps to
/// pair a PS5 controller with the device this way needs it on. Grey while the
/// app on that device isn't there to say.
private func controllerDraft(_ link: ControllerLink, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue) -> Draft {
    let onMac = link.to == .mac
    let title = catalogue.text(.compController)
    let fromHeadset = facts.headset.flatMap { $0.isFromEarlier == true ? nil : $0.controllers }
    let fromMac = findings.macIsLive ? facts.mac?.controllers : nil
    let seen = onMac ? fromMac : fromHeadset
    var guide: PartGuide?
    let row: ComponentRow
    if let seen {
        if let first = seen.first {
            row = ComponentRow("controller", title, first.name, .good, detail: catalogue.text(onMac ? .controllerOnMac : .controllerOnHeadset))
        } else if let off = (onMac ? facts.mac?.knownControllers : facts.headset?.knownControllers)?.first,
                  (onMac ? fromHeadset : fromMac)?.isEmpty != false {
            // Paired with this device, and off or asleep: turning it on is all it takes.
            row = ComponentRow("controller", title, catalogue.text(.controllerOff), .holdingBack, detail: catalogue.text(onMac ? .controllerKnownOffMac : .controllerKnownOffHeadset, value: off.name))
            var steps = [PartGuide.Step(text: catalogue.text(onMac ? .controllerStepTurnOnMac : .controllerStepTurnOnHeadset), picture: .controllerPairButtons)]
            steps += [.controllerStepRepair, .controllerStepTurnOff, .controllerStepPairModeNext, onMac ? .controllerStepMac : .controllerStepHeadset, .controllerStepDone].map { PartGuide.Step(text: catalogue.text($0)) }
            guide = PartGuide(title: catalogue.text(.controllerTurnOn), steps: steps, opensBluetooth: onMac)
        } else {
            // Connected to the other device: pair it with this one instead.
            let elsewhere = (onMac ? fromHeadset : fromMac)?.isEmpty == false
            let why: ScreenText = elsewhere ? (onMac ? .controllerElsewhereHeadset : .controllerElsewhereMac) : (onMac ? .controllerNeedMac : .controllerNeedHeadset)
            row = ComponentRow("controller", title, catalogue.text(.controllerNotConnected), .holdingBack, detail: catalogue.text(why))
            let steps: [ScreenText] = onMac
                // Off first: one connected to a PS5 or another device won't pair (found 18 Nov 2026).
                ? [.controllerStepTurnOff, .controllerStepPairModeNext, .controllerStepMac, .controllerStepCable, .controllerStepPS5, .controllerStepDone]
                : [.controllerStepTurnOff, .controllerStepPairModeNext, .controllerStepHeadset, .controllerStepPS5, .controllerStepDone]
            // The first step names two buttons and a light, so it shows where they are.
            let guideSteps = steps.map { key in
                PartGuide.Step(text: catalogue.text(key), picture: key == .controllerStepPairModeNext ? .controllerPairButtons : nil)
            }
            guide = PartGuide(title: catalogue.text(onMac ? .controllerPairMac : .controllerPairHeadset), steps: guideSteps, opensBluetooth: onMac)
        }
    } else {
        row = ComponentRow("controller", title, catalogue.text(.compNoValue), .unknown, detail: catalogue.text(onMac ? .focusOpenMacApp : .controllerOpenHeadsetApp))
    }
    return Draft(key: .controller, lights: [], badge: .controller, title: catalogue.text(.focusController), rows: [row], guide: guide)
}

private func touchesMac(_ draft: Draft) -> Bool {
    draft.key == .virtualDisplay || draft.lights.contains { $0.devices.contains(.mac) || $0.devices.contains(.captureCard) }
}

// MARK: - The strap

/// True when some way to play this platform uses a Developer Strap.
private func strapCanHelp(_ target: PlayTarget, catalogue: Catalogue) -> Bool {
    catalogue.tiers(for: target)
        .flatMap(\.routes)
        .compactMap(catalogue.route)
        .contains { $0.needs.contains(.strapGen2) }
}

/// On when the person said they have one, or this Mac can see it in use.
private func strapToggle(_ facts: SetupFacts, _ catalogue: Catalogue) -> StrapToggle {
    let seen = facts.hasStrapInUse(catalogue: catalogue)
    return StrapToggle(isOn: seen || facts.answers.strap != .none, isSeen: seen)
}

// MARK: - Tests

/// A test, with the question it answers and what it finds out. Before its first
/// run it also says how it works.
private func rowTest(_ test: SetupTest, hasRun: Bool, catalogue: Catalogue) -> RowTest {
    let (question, purpose, how): (ScreenText, ScreenText, String) = switch test {
    case .network: (.testNetworkTitle, .testNetworkPurpose, catalogue.text(.oneTestText, value: plainNumber(catalogue.networkTest.durationSeconds)))
    case .encode: (.checkEncodeTitle, .testEncodePurpose, catalogue.text(.checkEncodeText))
    case .sharpness: (.checkSharpnessTitle, .testSharpnessPurpose, catalogue.text(.checkSharpnessText))
    case .smoothness: (.checkSmoothnessTitle, .testSmoothnessPurpose, catalogue.text(.checkSmoothnessText))
    case .internet: (.testInternetTitle, .testInternetPurpose, catalogue.text(.testInternetHow))
    case .headsetInternet: (.testHeadsetInternetTitle, .testHeadsetInternetPurpose, catalogue.text(.testHeadsetInternetHow))
    }
    let about = hasRun ? catalogue.text(purpose) : "\(catalogue.text(purpose)) \(how)"
    return RowTest(test: test, question: catalogue.text(question), about: about, hasRun: hasRun)
}

// MARK: - Devices

/// - Parameter wayUsesMac: whether this way goes through the Mac, so its capture
///   card is in the Mac rather than the Vision Pro's strap, and the Vision Pro
///   needs the Mac connected. Nil when no way is known.
private func deviceRows(_ kind: TierDiagram.NodeKind, wayUsesMac: Bool?, facts: SetupFacts, headsetApp: LinkSituation.HeadsetApp, catalogue: Catalogue) -> [ComponentRow] {
    switch kind {
    case .mac:
        return [encodingRow(facts, catalogue)]
    case .headset:
        return [headsetAppRow(headsetApp, macNeeded: wayUsesMac ?? true, catalogue), sharpnessRow(facts, catalogue), smoothnessRow(facts, catalogue)]
    case .captureCard:
        return [cardRow(facts, onMac: wayUsesMac, catalogue)] + knownCardRows(catalogue)
    case .ps5, .xbox, .router, .cloud:
        return []
    }
}

private func encodingRow(_ facts: SetupFacts, _ catalogue: Catalogue) -> ComponentRow {
    let title = catalogue.text(.compEncoding)
    let test = rowTest(.encode, hasRun: facts.testResults.encode != nil, catalogue: catalogue)
    guard let encode = facts.testResults.encode else {
        return ComponentRow("mac.encoding", title, catalogue.text(.compNotTested), .unknown, test: test)
    }
    let levels = encodeLevels(encode, catalogue: catalogue)
    guard let best = levels.last(where: \.passed) else {
        return ComponentRow("mac.encoding", title, catalogue.text(.compTooSlowFor, value: levels.first?.name ?? ""), .couldBeBetter, test: test)
    }
    let value = catalogue.text(.compUpTo, value: best.name)
    if best.name == levels.last?.name {
        return ComponentRow("mac.encoding", title, value, .good, test: test)
    }
    // Short of the top size, it's enough only once the person's sharpness test
    // says they can't see more; until then it's a compromise.
    guard let sharpness = facts.testResults.sharpness else {
        return ComponentRow("mac.encoding", title, value, .couldBeBetter, detail: catalogue.text(.compEncodeCheck, value: best.name), test: test)
    }
    let need = sharpness.lowestSameAs4K
    if let height = best.height, height >= need.rawValue {
        let needName = levels.first { $0.height == need.rawValue }?.name ?? best.name
        return ComponentRow("mac.encoding", title, value, .good, detail: catalogue.text(.compEncodeEnough, value: needName), test: test)
    }
    return ComponentRow("mac.encoding", title, value, .couldBeBetter, detail: catalogue.text(.compEncodeShort, value: best.name), test: test)
}

/// - Parameter macNeeded: false for a way played with the Vision Pro alone, which
///   only needs Vision Captain open there.
private func headsetAppRow(_ app: LinkSituation.HeadsetApp, macNeeded: Bool, _ catalogue: Catalogue) -> ComponentRow {
    let title = catalogue.text(.compApp)
    switch app {
    case .connected: return ComponentRow("headset.app", title, catalogue.text(.compConnected), .good)
    case .seen where !macNeeded: return ComponentRow("headset.app", title, catalogue.text(.compOpenMacNotNeeded), .good)
    case .seen: return ComponentRow("headset.app", title, catalogue.text(.compOpenNotConnected), .unknown)
    case .notSeen: return ComponentRow("headset.app", title, catalogue.text(.compNotOpen), .unknown)
    }
}

/// Its result says how sharp a picture the person needs.
private func sharpnessRow(_ facts: SetupFacts, _ catalogue: Catalogue) -> ComponentRow {
    let title = catalogue.text(.compSharpness)
    let test = rowTest(.sharpness, hasRun: facts.testResults.sharpness != nil, catalogue: catalogue)
    guard let result = facts.testResults.sharpness else {
        return ComponentRow("headset.sharpness", title, catalogue.text(.compNotTested), .unknown, test: test)
    }
    let (need, seen): (ScreenText, ScreenText) = switch result.lowestSameAs4K {
    case .p1080: (.testSharpNeed1080, .histSharp1080)
    case .p1440: (.testSharpNeed1440, .histSharp1440)
    case .p2160: (.testSharpNeed4K, .histSharp4K)
    }
    return ComponentRow("headset.sharpness", title, catalogue.text(need), .good, detail: catalogue.text(seen), test: test)
}

private func smoothnessRow(_ facts: SetupFacts, _ catalogue: Catalogue) -> ComponentRow {
    let title = catalogue.text(.compSmoothness)
    let test = rowTest(.smoothness, hasRun: facts.testResults.smoothness != nil, catalogue: catalogue)
    guard let result = facts.testResults.smoothness else {
        return ComponentRow("headset.smoothness", title, catalogue.text(.compNotTested), .unknown, test: test)
    }
    let rate = result.measuredRateAfterHz ?? result.measuredRateBeforeHz
    let value = result.reached120Hz ? catalogue.text(.compHz, value: "120") : rate.map { catalogue.text(.compHz, value: plainNumber($0.rounded())) } ?? catalogue.text(.compTested)
    // You said how smooth it looked, and that counts: smooth is as good as it
    // gets for you. Otherwise the rate it ran at is what it is.
    let grade: ComponentGrade = result.personRating == .smooth || (result.reached120Hz && result.personRating != .poor) ? .good : .info
    let measured = result.reached120Hz ? catalogue.text(.histSmooth120) : rate.map { catalogue.text(.histSmoothRate, value: plainNumber($0.rounded())) } ?? catalogue.text(.histSmoothNoRate)
    let said: String? = result.personRating.map { rating in
        switch rating {
        case .smooth: catalogue.text(.testSmoothSaidSmooth)
        case .slightStutter: catalogue.text(.testSmoothSaidStutter)
        case .poor: catalogue.text(.testSmoothSaidPoor)
        }
    }
    let detail = [measured, said].compactMap { $0 }.joined(separator: " ")
    return ComponentRow("headset.smoothness", title, value, grade, detail: detail, test: test)
}

/// The card in the device this way has it in: one in the other device isn't plugged in for this way.
private func cardRow(_ facts: SetupFacts, onMac: Bool?, _ catalogue: Catalogue) -> ComponentRow {
    let title = catalogue.text(.compCardRow)
    let found: CaptureDeviceFact? = switch onMac {
    case true?: facts.captureCardsOnMac(catalogue: catalogue).first
    case false?: facts.captureCardsOnHeadset(catalogue: catalogue).first
    case nil: facts.captureCardsOnMac(catalogue: catalogue).first ?? facts.captureCardsOnHeadset(catalogue: catalogue).first
    }
    guard let card = found else {
        let owned = facts.ownsCaptureCard(catalogue: catalogue)
        return ComponentRow("card.card", title, catalogue.text(owned ? .compNotPlugged : .compNone), owned ? .couldBeBetter : .holdingBack, detail: catalogue.text(.captureCardExplainer))
    }
    // On the strap, with a picture shown: it's known to work here.
    let works = onMac != true && facts.captureSignalOnHeadset(catalogue: catalogue) && facts.captureCardsOnHeadset(catalogue: catalogue).contains(card)
    var row = ComponentRow("card.card", title, card.name, .good, detail: works ? catalogue.text(.cardWorksHere) : nil)
    if works, let link = cardTellLink(card, catalogue) {
        row = ComponentRow("card.card", title, card.name, .good, detail: catalogue.text(.cardWorksHere) + " " + catalogue.text(.cardTellAbout))
        row.link = link
    }
    return row
}

/// For a card that worked and isn't on the list of those known to: an email
/// to Chendoom, filled in, for the person to send, so it can be added for
/// others (decided 21 Nov 2026). Nil for a card already on the list. Nothing
/// leaves the device unless they send it.
func cardTellLink(_ card: CaptureDeviceFact, _ catalogue: Catalogue) -> RowLink? {
    guard catalogue.knownCard(for: card)?.testedBy == nil else { return nil }
    var mail = URLComponents()
    mail.scheme = "mailto"
    mail.path = catalogue.text(.cardTellAddress)
    mail.queryItems = [
        URLQueryItem(name: "subject", value: catalogue.text(.cardTellSubject)),
        URLQueryItem(name: "body", value: catalogue.text(.cardTellBody, fill: ["name": card.name, "model": card.modelID])),
    ]
    guard !mail.path.isEmpty, let url = mail.url else { return nil }
    return RowLink(title: catalogue.text(.cardTellButton), url: url)
}

/// The cards and sound sticks someone has run with this app, so others know
/// what worked (decided 21 Nov 2026). As they are: none counts toward the verdict.
private func knownCardRows(_ catalogue: Catalogue) -> [ComponentRow] {
    func words(_ by: String, _ note: String?) -> String {
        [catalogue.text(.cardTestedBy, value: by), note].compactMap { $0 }.joined(separator: " ")
    }
    let cards = catalogue.captureCards.known.compactMap { card in
        card.testedBy.map { ComponentRow("card.known.\(card.id)", catalogue.text(.cardKnownStrap), card.name, .info, detail: words($0, card.testedNote)) }
    }
    let sticks = (catalogue.captureCards.soundSticks ?? []).map { stick in
        ComponentRow("card.sound.\(stick.id)", catalogue.text(.cardKnownSound), stick.name, .info, detail: words(stick.testedBy, stick.testedNote))
    }
    return cards + sticks
}

// MARK: - Links

/// A link's name in the panel, saying whose it is where that matters, such as
/// "Vision Pro's connection", with what it is now under it, such as Ethernet.
private func legTitle(_ link: DiagramPicture.Link, facts: SetupFacts, catalogue: Catalogue) -> (title: String, note: String?) {
    switch link.kind {
    case .virtualDisplay:
        return (catalogue.text(.focusOverWifi), nil)
    case .headsetWifi, .headsetEthernet:
        return (catalogue.text(.focusHeadsetConnection), link.title)
    case .macNetwork:
        return (catalogue.text(.focusMacConnection), link.title)
    case .internet:
        let fromMac = facts.visionProInternet(catalogue: catalogue)?.fromMac == true
        return (link.title, fromMac ? catalogue.text(.focusMeasuredFromMac) : nil)
    default:
        return (link.title, nil)
    }
}

/// What a link's badge shows: what it is now, so the Vision Pro's link shows a
/// cable once it's on Ethernet, whichever way the tier draws it.
private func linkIcon(_ link: DiagramPicture.Link, facts: SetupFacts, catalogue: Catalogue) -> LinkIcon {
    switch link.kind {
    case .internet: .internet
    case .headsetWifi, .headsetEthernet: facts.headsetOnEthernet(catalogue: catalogue) || link.kind == .headsetEthernet ? .ethernet : .wifi
    case .macNetwork: facts.mac?.isOnEthernet == true ? .ethernet : .wifi
    case .virtualDisplay: .wifi
    case .strapCable, .strapUSB, .usbToMac, .hdmi: .cable
    case .consoleNetwork, nil: .network
    }
}

/// True when the Vision Pro's link on a way from the internet is judged
/// without the network test from the Mac: on its cable, or by its own internet test.
private func judgedInHeadset(overInternet: Bool, facts: SetupFacts, catalogue: Catalogue) -> Bool {
    overInternet && (facts.headsetOnEthernet(catalogue: catalogue) || facts.currentHeadsetInternet(catalogue: catalogue) != nil)
}

/// - Parameters:
///   - least: the least the platform's lowest tier needs over the network, in Mbps.
///   - overInternet: the way comes from the internet, such as GeForce NOW's.
///   - remotePlay: Vision Captain plays the way itself, by Remote Play, in the Vision Pro.
///   - macAlone: this is the Mac app with no Vision Pro connected, so a test
///     that runs in the Vision Pro can't be asked for.
private func legRows(_ leg: WayPath.Leg, least: Double?, overInternet: Bool, remotePlay: Bool, macAlone: Bool, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue, testedOn: String?) -> [ComponentRow] {
    switch leg.link.kind {
    case .macNetwork:
        return [macConnectionRow(facts, catalogue, testedOn, inItsOwnPart: true)]
    case .headsetWifi, .headsetEthernet:
        if judgedInHeadset(overInternet: overInternet, facts: facts, catalogue: catalogue) {
            return [headsetOwnRow(leg.link, least: least, facts: facts, catalogue: catalogue)]
        }
        return [headsetConnectionRow(leg.link, least: least, remotePlay: remotePlay, facts: facts, findings: findings, catalogue: catalogue)] + delayRow(findings, catalogue) + streamRow(facts, findings, catalogue)
    case .virtualDisplay:
        return [displayConnectionRow(facts, onCable: false, catalogue)]
    case .strapCable:
        return [displayConnectionRow(facts, onCable: true, catalogue)] + strapRows(facts, catalogue)
    case .strapUSB:
        return strapRows(facts, catalogue)
    case .usbToMac:
        return [cardUSBRow(leg.link, facts: facts, catalogue: catalogue)]
    case .internet:
        // A game streamed over the internet, such as GeForce NOW's, comes the
        // Vision Pro's way, so the Vision Pro's own internet test measures it.
        // On the Mac with no Vision Pro connected, its own internet test can
        // run, and stands in: it measures the same internet.
        let test = macAlone
            ? rowTest(.internet, hasRun: facts.testResults.internet != nil, catalogue: catalogue)
            : rowTest(.headsetInternet, hasRun: facts.testResults.headsetInternet != nil, catalogue: catalogue)
        var detail: String?
        if let (result, _) = facts.visionProInternet(catalogue: catalogue) {
            detail = catalogue.text(.testInternetDetail, fill: [
                "down": speedWords(Int(result.downloadMbps.rounded())),
                "up": speedWords(Int(result.uploadMbps.rounded())),
                "idle": plainNumber(result.idleDelayMs.rounded()),
            ]) + " " + catalogue.text(.testInternetValue, value: plainNumber(result.busyDelayMs.rounded())) + "."
        }
        // Short of what this platform's lowest tier needs, it can't be played,
        // as with the Vision Pro's own link.
        // Only by the Vision Pro's own measurement: the Mac's stands in, and
        // over the Mac's Wi-Fi it can only read lower, so it never says can't.
        var grade = grade(leg.link)
        if grade == .couldBeBetter, let least, let measured = facts.visionProInternet(catalogue: catalogue), !measured.fromMac, measured.result.downloadMbps < least {
            grade = .holdingBack
        }
        return [ComponentRow("leg.\(leg.number)", "", leg.link.detail, grade, detail: detail, test: test)]
    case .consoleNetwork:
        return [consoleLinkRow("leg.\(leg.number)", facts: facts, catalogue: catalogue)]
    case .hdmi:
        // Until a picture proves it, the person can say it's ready.
        let ask = facts.captureSignalOnHeadset(catalogue: catalogue) || !facts.ownsCaptureCard(catalogue: catalogue) ? nil
            : RowAsk(key: SaidSo.hdmi, options: [RowAsk.Option(value: "ready", title: catalogue.text(.askHDMIReady))], chosen: facts.answers.saidSo[SaidSo.hdmi])
        return [ComponentRow("leg.\(leg.number)", "", leg.link.detail, grade(leg.link), ask: ask)]
    case nil:
        return [ComponentRow("leg.\(leg.number)", "", leg.link.detail, grade(leg.link))]
    }
}

/// A link as judged for this platform's tier.
private func grade(_ link: DiagramPicture.Link) -> ComponentGrade {
    switch link.state {
    case .good: link.warning == nil ? .good : .couldBeBetter
    case .couldBeBetter: .couldBeBetter
    case .unknown: .unknown
    case .needsBuying: .holdingBack
    }
}

/// How this Mac reaches the router. Wi-Fi or a slow cable works, so it could be better, not red.
///
/// - Parameter inItsOwnPart: the part is this link, and its name says whose it is.
private func macConnectionRow(_ facts: SetupFacts, _ catalogue: Catalogue, _ testedOn: String?, forMultiplayer: Bool = false, inItsOwnPart: Bool = false) -> ComponentRow {
    let title = inItsOwnPart ? "" : catalogue.text(.compMacConnection)
    guard facts.mac != nil else { return ComponentRow("mac.connection", title, catalogue.text(.compNoValue), .unknown) }
    let link = makeNetworkPicture(facts: facts, catalogue: catalogue, testedOn: testedOn).macToRouter
    let grade: ComponentGrade = link.isPerfect && link.warning == nil ? .good : .couldBeBetter
    let detail = forMultiplayer ? multiplayerWords(link, mac: facts.mac, catalogue: catalogue) : [link.detail, link.warning].compactMap { $0 }.joined(separator: " ")
    return ComponentRow("mac.connection", title, link.title, grade, detail: detail)
}

/// What this Mac's link to the router means for multiplayer games. The
/// picture's words for Wi-Fi are about streaming to the Vision Pro, which
/// multiplayer games don't do.
func multiplayerWords(_ link: NetworkPicture.Link, mac: MacFacts?, catalogue: Catalogue) -> String {
    if let mac, !mac.isOnEthernet, mac.wifi != nil { return catalogue.text(.focusMultiplayerWifi) }
    return [link.detail, link.warning].compactMap { $0 }.joined(separator: " ")
}

/// The Vision Pro's link to the router, graded by what the test measured: short
/// of what this platform's tier needs is a compromise, and short of what its
/// lowest tier needs means you can't play.
///
/// The test runs from the Mac. A way Vision Captain plays itself by Remote Play
/// needs no Mac, so with no result its row isn't grey, which would hide Let's
/// play until a Mac had tested: it's an "i" that says it isn't tested and what
/// Remote Play needs, and never counts toward the verdict. It still offers the
/// test, and once there's a result that judges it as for any other way
/// (decided 25 Nov 2026).
private func headsetConnectionRow(_ link: DiagramPicture.Link, least: Double?, remotePlay: Bool = false, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue) -> ComponentRow {
    // The part's name says whose connection it is.
    let title = ""
    let wired = facts.headsetOnEthernet(catalogue: catalogue)
    let test = rowTest(.network, hasRun: facts.testResults.network != nil, catalogue: catalogue)
    guard let network = findings.network else {
        // Not tested, tested on a connection this Mac no longer uses, or a cable still to plug in.
        let grade: ComponentGrade = link.state == .needsBuying ? .holdingBack : .unknown
        let detail = link.state == .needsBuying ? link.detail : facts.testResults.network != nil ? catalogue.text(.netTestStale) : nil
        if remotePlay, grade == .unknown {
            return ComponentRow("headset.connection", title, catalogue.text(wired ? .compCableUntested : .compWifiUntested), .info, detail: catalogue.text(.remotePlayUntested), test: test)
        }
        return ComponentRow("headset.connection", title, catalogue.text(wired ? .compCableUntested : .compWifiUntested), grade, detail: detail, test: test)
    }
    // A stream from the internet names the cable, whose speed the test doesn't
    // measure; a stream from the Mac shows the speed measured on its way.
    let namesCable = wired && link.title == catalogue.text(.netHeadsetWired) && link.state == .good
    let value = namesCable ? catalogue.text(.netHeadsetWired) : catalogue.text(wired ? .compCableSlowest : .compWifiSlowest, value: plainNumber(network.worstSecondMbps))
    let grade: ComponentGrade = switch link.state {
    case .good: .good
    case .couldBeBetter: least.map { network.worstSecondMbps < $0 } == true ? .holdingBack : .couldBeBetter
    case .needsBuying: .holdingBack
    case .unknown: .unknown
    }
    let measured = measuredPath(facts, catalogue: catalogue)
    return ComponentRow("headset.connection", title, value, grade, detail: [link.detail, measured].compactMap { $0 }.joined(separator: " "), test: test)
}

/// The Vision Pro's link on a way from the internet, judged in the Vision Pro:
/// its cable, which isn't the slow part, or its Wi-Fi, by what its own internet
/// test carried. Neither needs the Mac, so neither goes grey when the Mac's own
/// connection changes, and the network test from the Mac has no say.
private func headsetOwnRow(_ link: DiagramPicture.Link, least: Double?, facts: SetupFacts, catalogue: Catalogue) -> ComponentRow {
    let wired = facts.headsetOnEthernet(catalogue: catalogue)
    let carried = facts.currentHeadsetInternet(catalogue: catalogue)?.downloadMbps ?? 0
    let value = wired ? catalogue.text(.netHeadsetWired) : catalogue.text(.compWifiFromInternet, value: plainNumber(carried.rounded()))
    let grade: ComponentGrade = switch link.state {
    case .good: .good
    case .couldBeBetter: !wired && least.map { carried < $0 } == true ? .holdingBack : .couldBeBetter
    case .needsBuying: .holdingBack
    case .unknown: .unknown
    }
    return ComponentRow("headset.connection", "", value, grade, detail: link.detail)
}

/// What the network test measured: from this Mac, on its link, to the Vision
/// Pro, on its, such as "Measured from your Mac on Wi-Fi to your Vision Pro on Ethernet."
private func measuredPath(_ facts: SetupFacts, catalogue: Catalogue) -> String? {
    guard let mac = facts.mac else { return nil }
    let macLink = catalogue.text(mac.isOnEthernet ? .measuredEthernet : .measuredWifi)
    let headsetLink = catalogue.text(facts.headsetOnEthernet(catalogue: catalogue) ? .measuredEthernet : .measuredWifi)
    return catalogue.text(.measuredPath, fill: ["mac": macLink, "headset": headsetLink])
}

/// The network test's delay, its ping, and how much it varies, in a line of its
/// own so it's easy to find. Shown, but it doesn't change the colour yet.
private func delayRow(_ findings: TestFindings, _ catalogue: Catalogue) -> [ComponentRow] {
    guard let network = findings.network else { return [] }
    return [ComponentRow(
        "headset.delay",
        catalogue.text(.compDelay),
        catalogue.text(.compDelayValue, value: plainNumber(network.medianRoundTripMs.rounded())),
        .info,
        detail: catalogue.text(.compDelayJitter, value: plainNumber(network.jitterMs.rounded()))
    )]
}

/// How steadily the connection carried a stream, from the stream test that
/// follows the network test: the highest rate that arrived on time, and what
/// was found when it didn't, with its picture. It says what was measured and
/// not yet what to do about it: the first runs on Wi-Fi found stalls every
/// half second whose cause isn't settled, so advice waits until it is (measured
/// 18 Nov 2026). Shown, but it doesn't change the colour yet. Only beside the network result it followed, so it's never said
/// of another connection.
private func streamRow(_ facts: SetupFacts, _ findings: TestFindings, _ catalogue: Catalogue) -> [ComponentRow] {
    guard let network = findings.network, let stream = facts.testResults.stream, !stream.steps.isEmpty else { return [] }
    let after = stream.measuredOn.timeIntervalSince(network.measuredOn)
    guard after >= 0, after < 120 else { return [] }
    let title = catalogue.text(.compStream)
    // Stalls that come round regularly are their own finding, whatever the rate.
    if let gap = stream.regularStallSeconds {
        let seconds = plainNumber((gap * 10).rounded() / 10)
        return [ComponentRow("headset.stream", title, catalogue.text(.compStreamStalls, value: seconds), .info, stream: StreamChart(stream, catalogue))]
    }
    guard let unsteady = stream.firstUnsteady else {
        let top = stream.steps.last?.rateMbps ?? 0
        return [ComponentRow("headset.stream", title, catalogue.text(.compStreamAll, value: plainNumber(top)), .info, stream: StreamChart(stream, catalogue))]
    }
    let late = catalogue.text(.compStreamLate, fill: ["rate": plainNumber(unsteady.rateMbps), "late": String(unsteady.lateInAHundred)])
    let value = stream.steadyMbps.map { catalogue.text(.compStreamSteady, value: plainNumber($0)) }
        ?? catalogue.text(.compStreamUneven, value: plainNumber(unsteady.rateMbps))
    return [ComponentRow("headset.stream", title, value, .info, detail: late, stream: StreamChart(stream, catalogue))]
}

/// How Mac Virtual Display joins this Mac and the Vision Pro now. Not showing,
/// nothing does, so it's red. Over Wi-Fi is a compromise: a cable is better.
private func displayConnectionRow(_ facts: SetupFacts, onCable: Bool, _ catalogue: Catalogue) -> ComponentRow {
    let title = catalogue.text(.compConnection)
    guard let mac = facts.mac, mac.visionVirtualDisplayActive else {
        return ComponentRow("link.connection", title, catalogue.text(.netDirectDown), .holdingBack, detail: catalogue.text(.netDirectDownText))
    }
    switch (mac.virtualDisplayOverCable, onCable) {
    case (true?, _):
        return ComponentRow("link.connection", title, catalogue.text(.compShowingCable), .good)
    case (nil, true):
        return ComponentRow("link.connection", title, catalogue.text(.oneShowingMac), .unknown, detail: catalogue.text(.netDirectVDOff))
    case (_, true):
        return ComponentRow("link.connection", title, catalogue.text(.compShowingWifi), .couldBeBetter, detail: catalogue.text(.focusShowingNotCable))
    case (_, false):
        return ComponentRow("link.connection", title, catalogue.text(.focusWifiValue), .couldBeBetter, detail: catalogue.text(.compShowingWifiDetail))
    }
}

/// Mac Virtual Display's size: Standard suits most games. Its setting says why.
private func displaySizeRow(_ facts: SetupFacts, _ catalogue: Catalogue) -> ComponentRow {
    let title = catalogue.text(.compDisplaySize)
    guard let mac = facts.mac, mac.visionVirtualDisplayActive else {
        // Not showing, so its size can't be read: the person can say it.
        let said = facts.answers.saidSo[SaidSo.displaySize]
        let ask = RowAsk(key: SaidSo.displaySize, options: [
            RowAsk.Option(value: "standard", title: catalogue.text(.compStandard)),
            RowAsk.Option(value: "wider", title: catalogue.text(.compWider)),
        ], chosen: said)
        switch said {
        case "standard": return ComponentRow("display.size", title, catalogue.text(.compStandard), .good, detail: catalogue.text(.saidSoDetail), ask: ask)
        case "wider": return ComponentRow("display.size", title, catalogue.text(.compWider), .couldBeBetter, detail: catalogue.text(.saidSoDetail), ask: ask)
        default: return ComponentRow("display.size", title, catalogue.text(.compNoValue), .unknown, detail: catalogue.text(.compSizeNotShowing), ask: ask)
        }
    }
    guard let shape = mac.virtualDisplaySize else {
        return ComponentRow("display.size", title, catalogue.text(.compNoValue), .unknown)
    }
    return shape.aspect < 1.9
        ? ComponentRow("display.size", title, catalogue.text(.compStandard), .good)
        : ComponentRow("display.size", title, catalogue.text(.compWider), .couldBeBetter)
}

/// The strap, its port, its cable and the speed they make. Not plugged into
/// this Mac, the way that uses it could be better.
private func strapRows(_ facts: SetupFacts, _ catalogue: Catalogue) -> [ComponentRow] {
    let strapTitle = catalogue.text(.compStrapRow)
    guard let link = facts.strapLink(catalogue: catalogue) else {
        if facts.headsetOnEthernet(catalogue: catalogue) {
            return [ComponentRow("strap.strap", strapTitle, catalogue.text(.compStrapEthernet), .couldBeBetter, detail: catalogue.text(.linkStrapNotPlugged))]
        }
        // A card the Vision Pro sees can only be on the strap.
        if !facts.captureCardsOnHeadset(catalogue: catalogue).isEmpty {
            return [ComponentRow("strap.strap", strapTitle, catalogue.text(.compStrapCard), .good)]
        }
        let owned = facts.meetsStrapNeed(catalogue: catalogue)
        return [ComponentRow("strap.strap", strapTitle, catalogue.text(.compNotPlugged), owned ? .couldBeBetter : .holdingBack, detail: owned ? nil : catalogue.text(.strapExplainer))]
    }
    var rows: [ComponentRow] = []
    switch facts.strapKind(catalogue: catalogue) {
    case .gen2: rows.append(ComponentRow("strap.strap", strapTitle, catalogue.text(.compGen2), .good))
    case .gen1: rows.append(ComponentRow("strap.strap", strapTitle, catalogue.text(.compGen1), .couldBeBetter))
    case .none: rows.append(ComponentRow("strap.strap", strapTitle, catalogue.text(.compPluggedIn), .unknown))
    }

    let slow = catalogue.strap.slowLinkMbps
    if let port = facts.mac?.strapPort {
        if let number = port.portNumber {
            let kind: ScreenText = port.portTransports.contains("CIO") ? .netPortThunderbolt : port.portIsFast ? .netPortUSB3 : .netPortUSB2
            let grade: ComponentGrade = port.portTransports.isEmpty ? .unknown : port.portIsFast ? .good : .couldBeBetter
            rows.append(ComponentRow("strap.port", catalogue.text(.compPort), catalogue.text(.netPort, fill: ["value": String(number), "kind": catalogue.text(kind)]), grade))
        }
        let cableTitle = catalogue.text(.compCable)
        if let cable = port.cable {
            let maker = cable.vendorID.flatMap { catalogue.strap.cableMakers[String($0)] }
            if let speed = cable.highestSpeedMbps {
                let words = speed <= slow ? catalogue.text(.netCableSpeed480) : catalogue.text(.compUpTo, value: speedWords(speed))
                let value = maker.map { catalogue.text(.netCable, fill: ["maker": $0, "speed": words]) } ?? words
                rows.append(ComponentRow("strap.cable", cableTitle, value, speed <= slow ? .couldBeBetter : .good))
            } else {
                rows.append(ComponentRow("strap.cable", cableTitle, catalogue.text(.compNoValue), .unknown, detail: maker))
            }
        } else if port.portNumber != nil {
            rows.append(ComponentRow("strap.cable", cableTitle, catalogue.text(.compNoChip), .couldBeBetter, detail: catalogue.text(.netCableNoChip)))
        }
    }

    let linkTitle = catalogue.text(.compLinkSpeed)
    if let speed = link.speedMbps {
        let warning = facts.strapWarning(catalogue: catalogue)
        rows.append(ComponentRow("strap.link", linkTitle, speedWords(speed), warning == nil ? .good : .couldBeBetter, detail: warning?.text))
    } else {
        rows.append(ComponentRow("strap.link", linkTitle, catalogue.text(.compNoValue), .unknown))
    }
    return rows
}

/// The capture card's USB link into this Mac, as judged for 4K at 60. Short of
/// that it still plays, at 1080p or 1440p at 60 or 4K at 30, so it's yellow;
/// only a USB 2 link, too slow to carry a picture, is red.
private func cardUSBRow(_ link: DiagramPicture.Link, facts: SetupFacts, catalogue: Catalogue) -> ComponentRow {
    let title = catalogue.text(.compCardUSB)
    guard let speed = facts.captureCardsOnMac(catalogue: catalogue).first?.usbSpeedMbps else {
        return ComponentRow("card.usb", title, catalogue.text(.compNoValue), grade(link), detail: link.detail)
    }
    let grade: ComponentGrade = link.state == .good ? .good : speed <= catalogue.strap.slowLinkMbps ? .holdingBack : .couldBeBetter
    return ComponentRow("card.usb", title, speedWords(speed), grade, detail: link.detail)
}
