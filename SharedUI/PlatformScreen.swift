// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Observation
import SwiftUI
import VisionHDMICore

// The platform screen both apps show: a tab for each platform you play, the
// picture of the home with the open platform's path, and its panel. The Mac
// app and the Vision Pro app each feed it through `PlatformScreenSource`; what
// it shows and how it behaves is the same in both.

/// How far along the encode test is, for the screen.
struct EncodeProgress: Sendable, Equatable {
    var fraction: Double
    var label: String
}

/// What the platform screen needs from the app it's in.
@MainActor
protocol PlatformScreenSource: AnyObject {
    var catalogue: Catalogue { get }
    var facts: SetupFacts { get }
    var findings: TestFindings { get }
    /// `networkConnectionKey` when the network result arrived, if known.
    var networkTestedOn: String? { get }
    var headsetApp: LinkSituation.HeadsetApp { get }
    /// True while the two apps are connected.
    var isConnected: Bool { get }
    /// What the last change touched, for its blue dot. Nil where there's no change log.
    var latestChange: SetupChange? { get }
    var answers: PersonAnswers { get set }
    /// The platform chosen and the parts open, the same in both apps and kept
    /// between launches. A change here is sent to the other app.
    var screenState: ScreenState { get set }

    var isNetworkTestRunning: Bool { get }
    var networkTestFailure: LinkFailure? { get }
    /// The encode test's progress while it runs. It runs only on the Mac.
    var encodeProgress: EncodeProgress? { get }
    /// A test asked of the Vision Pro and still running there.
    var headsetTest: SetupTest? { get }
    /// True in the Vision Pro, where its own tests run in place.
    var isHeadset: Bool { get }
    /// The Mac's internet test, which runs only on the Mac.
    var isInternetTestRunning: Bool { get }
    var internetTestFailed: Bool { get }
    /// The Vision Pro's internet test: running in place there, or on the Mac,
    /// asked of the Vision Pro and still waiting for its result.
    var isHeadsetInternetTestRunning: Bool { get }
    var headsetInternetTestFailed: Bool { get }
    /// What the sync test measures at the Mac's capture device, while it runs.
    var syncAtMac: SyncReading? { get }
    func runTest(_ test: SetupTest)
    func stopHeadsetTest()
}

/// What's open, pointed at and lit on the platform screen, and what it shows.
@MainActor
@Observable
final class PlatformScreen {
    @ObservationIgnored unowned let source: any PlatformScreenSource

    /// The part the pointer is over in the panel. It lights on the picture.
    private(set) var hoveredSection: FocusPart?
    /// The way to improve the pointer is over. It lights its part of the
    /// picture while the pointer stays.
    var hoveredImprovement: String?
    /// The way to improve clicked. It keeps its part lit.
    var keptImprovement: String?

    /// `--open-all`: a part always chosen, so its card shows, for screenshots.
    @ObservationIgnored private let opensAll: Bool
    /// `--guide platform:<id>:<n>`: way n kept lit, for screenshots.
    @ObservationIgnored private let keptIndex: Int?
    /// `--scroll-bottom`: the panel scrolled to its end, for screenshots.
    @ObservationIgnored let scrollsToEnd: Bool
    /// `--lets-play`: the Let's play dialog open, for screenshots.
    @ObservationIgnored let opensPlay: Bool
    /// `--lets-test`: the Let's test dialog open, for screenshots.
    @ObservationIgnored let opensTest: Bool

    init(source: any PlatformScreenSource, opensAll: Bool = false, keptIndex: Int? = nil, scrollsToEnd: Bool = false, opensPlay: Bool = false, opensTest: Bool = false) {
        self.source = source
        self.opensTest = opensTest
        self.opensAll = opensAll
        self.opensPlay = opensPlay
        self.keptIndex = keptIndex
        self.scrollsToEnd = scrollsToEnd
    }

    var catalogue: Catalogue { source.catalogue }

    // MARK: The platform

    /// The platform the screen is about: the one chosen, while you play it,
    /// otherwise Mac games, which is always there.
    var focusedPlatform: PlayTarget {
        if let chosen = source.screenState.platform, playedPlatforms(source.answers).contains(chosen), !catalogue.comingSoon.contains(chosen) { return chosen }
        return .macGames
    }

    /// Opens a platform's tab, in both apps.
    func choose(_ target: PlayTarget?) {
        guard source.screenState.platform != target else { return }
        source.screenState.change { $0.platform = target }
        hoveredImprovement = nil
        keptImprovement = nil
        hoveredSection = nil
    }

    /// Everything about getting the open platform as good as it can be.
    var focus: PlatformFocus { focus(for: focusedPlatform) }

    /// Everything about one platform, such as for its tab's verdict.
    func focus(for target: PlayTarget) -> PlatformFocus {
        let known = knownNow()
        if let kept = worked.focus[target] { return kept }
        let focus = platformFocus(for: target, facts: known.facts, findings: known.findings, headsetApp: known.headsetApp, catalogue: known.catalogue, testedOn: known.testedOn)
        worked.focus[target] = focus
        return focus
    }

    /// The path of the way the platform's panel shows: its own tier's, or a
    /// lower one that works now.
    func platformPath(_ target: PlayTarget) -> WayPath? {
        let known = knownNow()
        if let kept = worked.path[target] { return kept }
        var path: WayPath?
        if let id = focus(for: target).routeID, let route = known.catalogue.route(id) {
            path = wayTier(route: id, target: target, facts: known.facts, findings: known.findings, catalogue: known.catalogue)
                .flatMap { makeWayDiagram(route, on: $0, facts: known.facts, findings: known.findings, catalogue: known.catalogue, testedOn: known.testedOn) }
                .flatMap(wayPath)
        }
        worked.path[target] = .some(path)
        return path
    }

    // MARK: Worked out once

    /// Everything a platform's focus and path are worked out from.
    private struct Known: Equatable {
        var facts: SetupFacts
        var findings: TestFindings
        var headsetApp: LinkSituation.HeadsetApp
        var catalogue: Catalogue
        var testedOn: String?
    }

    /// What was worked out from `known`, kept until any of it changes. The views
    /// ask for the focus and the path many times in one redraw, and working
    /// them out is the costly part, so each is worked out once.
    private struct Worked {
        var known: Known?
        var focus: [PlayTarget: PlatformFocus] = [:]
        var path: [PlayTarget: WayPath?] = [:]
        var networkPicture: NetworkPicture?
    }

    @ObservationIgnored private var worked = Worked()

    /// What the app knows now. Reading it here keeps the views watching the
    /// app's facts; what was kept is dropped when any of them differs.
    private func knownNow() -> Known {
        let known = Known(facts: source.facts, findings: source.findings, headsetApp: source.headsetApp, catalogue: source.catalogue, testedOn: source.networkTestedOn)
        if worked.known != known { worked = Worked(known: known) }
        return known
    }

    /// True while the app on the other device is connected and too old to open
    /// the open platform, so Let's play can't send the person there.
    var otherAppNeedsUpdate: Bool {
        guard source.isConnected else { return false }
        let facts = source.facts
        let version = source.isHeadset ? facts.mac?.appVersion : facts.headset?.appVersion
        return !catalogue.offers(focusedPlatform, toAppVersion: version)
    }

    /// Whether Mac Virtual Display is showing. The Vision Pro knows only while the Mac is connected.
    var virtualDisplay: VirtualDisplayState {
        if source.isHeadset, !source.isConnected { return .unknown }
        return source.facts.mac?.visionVirtualDisplayActive == true ? .open : .closed
    }

    var networkPicture: NetworkPicture {
        let known = knownNow()
        if let kept = worked.networkPicture { return kept }
        let picture = makeNetworkPicture(facts: known.facts, catalogue: known.catalogue, testedOn: known.testedOn, macIsLive: known.findings.macIsLive)
        worked.networkPicture = picture
        return picture
    }

    func addPlatform(_ target: PlayTarget) {
        source.answers.wants.insert(target)
        if let console = target.console { source.answers.markOwned(console) }
    }

    func removePlatform(_ target: PlayTarget) {
        guard target != .macGames else { return }
        source.answers.wants.remove(target)
        if source.screenState.platform == target { choose(nil) }
    }

    /// The "I play multiplayer games" switch. Off, what only those games need
    /// shows faint, and its details put away.
    /// Signs off something this app can't see, such as the console being on a
    /// cable. A single answer that's ticked again is taken back.
    func say(_ ask: RowAsk, _ value: String) {
        if ask.options.count == 1, ask.chosen == value {
            source.answers.saidSo[ask.key] = nil
        } else {
            source.answers.saidSo[ask.key] = value
        }
    }

    /// The way they choose to play a platform, from its ways list.
    func chooseWay(_ target: PlayTarget, _ routeID: String) {
        source.answers.chosenWays[target.rawValue] = routeID
    }

    /// How they hear a way whose sound doesn't reach the Vision Pro.
    func setSoundWay(_ way: SoundWay) {
        source.answers.soundWay = way
    }

    func setPlaysMultiplayer(_ plays: Bool) {
        // Whichever part is only for multiplayer: Mac games' is the Mac's
        // connection and a console's is its own. A way's own part that happens
        // to be the Mac's connection, such as Remote Play's, stays open.
        let wasOpen = chosenPart?.isOptional == true
        source.answers.playsMultiplayer = plays
        if !plays, wasOpen { choosePart(nil) }
    }

    /// The "Best with my hardware" switch: what green means, in both apps.
    func setJudgesByOwnHardware(_ yours: Bool) {
        source.answers.judgesByOwnHardware = yours
    }

    /// The "I have a Developer Strap" switch. Plugged in, the Mac sees it anyway.
    func setHasStrap(_ has: Bool) {
        if has {
            if source.answers.strap == .none { source.answers.strap = .gen2 }
        } else {
            source.answers.strap = .none
        }
    }

    // MARK: The chosen part

    /// The parts open in the open platform's panel, the same in both apps: at
    /// most one now, the chosen part, kept as a set so saved and sent state
    /// stays as it was.
    private var openParts: Set<FocusPart.Key> {
        get { source.screenState.open(on: focusedPlatform) ?? [] }
        set { source.screenState.setOpen(newValue, on: focusedPlatform) }
    }

    /// The part whose details show under the panel's list, one at a time, the
    /// same in both apps. From older state with several open, the first in the list.
    var chosenPart: FocusPart? {
        let open = openParts
        return focus.parts.first { open.contains($0.key) }
    }

    /// Shows a part's details under the list, or none.
    func choosePart(_ key: FocusPart.Key?) {
        // A part closing under the pointer sends no "pointer left", so it
        // would stay lit, and everything else faded, until another was pointed at.
        if let hovered = hoveredSection, hovered.key != key, chosenPart?.key == hovered.key { hoveredSection = nil }
        openParts = key.map { [$0] } ?? []
    }

    /// Chooses a part in the panel, from the picture. The router isn't a part,
    /// so it chooses the first link in the list that reaches it.
    func openPart(_ part: PicturePart) {
        let keys = focus.keys(opening: part)
        guard let key = focus.parts.first(where: { keys.contains($0.key) })?.key else { return }
        choosePart(key)
    }

    /// The part the verdict comes from, outlined in its colour in the list
    /// and on the picture while no part is chosen.
    var markedPart: FocusPart? {
        chosenPart == nil ? focus.worstPart : nil
    }

    /// The first time a platform opens, in either app, nothing is chosen, so
    /// the picture starts clear and the verdict's part is marked instead.
    /// Nothing is written for that: a platform never opened already reads as
    /// nothing chosen, and writing it would date the screen as changed here,
    /// so a newly installed app would replace the other app's screen.
    /// `--open-all` chooses the verdict's part, for screenshots of its card.
    func openWorstPartIfNew() {
        guard opensAll, chosenPart == nil else { return }
        choosePart((focus.worstPart ?? focus.parts.first)?.key)
    }

    /// The open platform's part that matters only for multiplayer games, if it has one.
    var multiplayerPart: FocusPart? {
        focus.parts.first(where: \.isOptional)
    }

    /// Opens the part that matters only for multiplayer games: the open
    /// platform's own, such as a console's internet connection, or Mac games'
    /// when the open platform has none.
    func openMultiplayer() {
        if let part = multiplayerPart {
            choosePart(part.key)
            return
        }
        choose(.macGames)
        choosePart(.part(.between(.mac, .router)))
    }

    /// Pointing at a part in the panel lights it on the picture.
    func hover(_ part: FocusPart, _ inside: Bool) {
        if inside {
            hoveredSection = part
        } else if hoveredSection?.key == part.key {
            hoveredSection = nil
        }
    }

    // MARK: The picture

    /// How strongly the parts the open platform doesn't use show, 0 to 1.
    /// How faint what isn't used is: fainter than it was (decided 18 Nov 2026).
    var fade: Double { source.screenState.fade ?? 0.15 }

    /// The "Only what's used" switch, the same in both apps.
    var showsOnlyWhatsUsed: Bool { source.screenState.simplePicture == true }

    func setShowsOnlyWhatsUsed(_ on: Bool) {
        source.screenState.change { $0.simplePicture = on ? true : nil }
    }

    /// The open platform's way in a line, while "Only what's used" is on and
    /// the way can be drawn. Nil shows the whole home.
    var simple: SimplePicture? {
        let target = focusedPlatform
        guard showsOnlyWhatsUsed, let path = platformPath(target) else { return nil }
        let hidden = Set(catalogue.comingSoon.compactMap { PicturePiece(rawValue: $0.rawValue) })
        return simplePicture(path, target: target, multiplayer: target.hasMultiplayer && source.answers.playsMultiplayer, controller: focus.controller?.to, hidden: hidden)
    }

    // MARK: The spotlight

    /// Every way to improve the open platform's panel shows.
    private var shownImprovements: [Improvement] {
        let focus = focus
        return focus.parts.flatMap(\.improvements) + focus.otherImprovements + (focus.goFurther.map { [$0] } ?? [])
    }

    /// The kept way to improve, by id.
    var keptImprovementID: String? {
        if keptImprovement == nil, let keptIndex {
            let shown = shownImprovements
            return shown.indices.contains(keptIndex) ? shown[keptIndex].id : nil
        }
        return keptImprovement
    }

    /// The way to improve lit on the picture: the one pointed at, or else the one kept.
    var spotlight: Improvement? {
        guard let id = hoveredImprovement ?? keptImprovementID else { return nil }
        return shownImprovements.first { $0.id == id }
    }

    /// What's lit on the picture: a way to improve's parts, or the part pointed at in the panel.
    var spotlightParts: Set<PicturePart> {
        if let spotlight { return spotlight.parts }
        return hoveredSection?.lights ?? []
    }

    /// A lit fix's reason, said in full on its part of the picture.
    var spotlightWords: String? {
        spotlight?.kind == .fix ? spotlight?.text : nil
    }
}

// MARK: - Colours both apps can draw

extension Color {
    /// The ring or glow on what's selected or pointed at, on the picture and in
    /// the panel. Blue like an open card's border: yellow reads as a problem,
    /// and is kept for "could be better" (decided 20 Nov 2026).
    static let spotlight = Color.accentColor

    /// The words "Sound" and "Video" on the picture, where the two take
    /// different ways: neither a grade's colour nor the selection's blue.
    static let soundWord = Color.purple
    static let videoWord = Color.cyan

    /// A raised panel, such as a part's box.
    static var panelFill: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color.white.opacity(0.07)
        #endif
    }

    /// Solid behind a device or a line's words, so no line shows through.
    static var nodeFill: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(white: 0.16)
        #endif
    }

    static var hairline: Color {
        #if os(macOS)
        Color(nsColor: .separatorColor)
        #else
        Color.white.opacity(0.22)
        #endif
    }
}

/// How strongly faded parts of the picture show, set by its slider.
private struct PictureFadeKey: EnvironmentKey {
    static let defaultValue = 0.15
}

extension EnvironmentValues {
    var pictureFade: Double {
        get { self[PictureFadeKey.self] }
        set { self[PictureFadeKey.self] = newValue }
    }
}

extension View {
    /// A button that reads as a link: the Mac's link style, a plain one elsewhere.
    @ViewBuilder
    func linkButton() -> some View {
        #if os(macOS)
        buttonStyle(.link)
        #else
        buttonStyle(.borderless)
        #endif
    }
}
