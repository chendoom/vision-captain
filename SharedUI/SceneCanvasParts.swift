// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

extension SceneCanvas {
    // MARK: Parts

    enum CardState { case none, owned, detected }

    var cardState: CardState {
        let facts = screen.source.facts
        if !facts.detectedCaptureCards(catalogue: catalogue).isEmpty { return .detected }
        return facts.answers.ownsCaptureCard ? .owned : .none
    }

    /// True when the open way has its capture card in the Vision Pro's strap,
    /// not in the Mac, so the empty tile says where to plug one in.
    private var cardGoesOnStrap: Bool {
        guard let route = screen.focus.routeID.flatMap(catalogue.route) else { return false }
        return route.needs.contains(.captureCard) && !route.needs.contains(.mac)
    }

    var macName: String {
        screen.source.facts.mac.map { catalogue.macTitle(forIdentifier: $0.modelIdentifier) } ?? catalogue.text(.yourMac)
    }

    var headsetName: String {
        screen.source.facts.headset.map(catalogue.headsetTitle(for:)) ?? "Vision Pro"
    }

    var headsetSubtitle: String {
        switch screen.source.headsetApp {
        case .connected:
            screen.source.findings.virtualDisplayShowing ? catalogue.text(.oneShowingMac) : catalogue.text(.netHeadsetLinked)
        // Played with the Vision Pro alone, there's no code to wait for (decided 19 Nov 2026).
        case .seen: catalogue.text(screen.focus.usesMac(catalogue) ? .oneHeadsetOpenToPair : .oneHeadsetOpenAlone)
        case .notSeen: catalogue.text(.oneHeadsetNotOpen)
        }
    }

    var headsetStyle: NodeStyle {
        switch screen.source.headsetApp {
        case .connected: .normal
        case .seen: screen.focus.usesMac(catalogue) ? .pending : .normal
        case .notSeen: .waiting
        }
    }

    /// The open platform's part for a line on the picture, by the line's id, if
    /// it has one: the first of the parts it could be that the panel shows.
    /// A line badge for VoiceOver: its part's name, then how it's doing.
    func badgeWords(for key: FocusPart.Key?, grade: ComponentGrade) -> String {
        let how = GradeIcon.words(grade)
        guard let key, let part = screen.focus.parts.first(where: { $0.key == key }) else { return how }
        return "\(part.title), \(how)"
    }

    func partKey(for line: String) -> FocusPart.Key? {
        // A console's link to the router is its own part on a way that uses it,
        // such as Remote Play, so the internet beyond the router is its online part.
        let isConsole = screen.focusedPlatform.console != nil
        let candidates: [PicturePart] = switch line {
        case let id where id.hasPrefix("source."): [.between(.source, .router), .device(.router)]
        case "internet": isConsole ? [.device(.router), .between(.source, .router), .between(.mac, .router)] : [.between(.source, .router), .device(.router), .between(.mac, .router)]
        case let id where id.hasPrefix("hdmi."): [.between(.source, .captureCard)]
        case "strap": [.between(.captureCard, .headset)]
        case "usb": [.between(.captureCard, .mac)]
        case "macRouter": [.between(.mac, .router)]
        case "routerHeadset": [.between(.router, .headset)]
        case "macHeadset": [.between(.mac, .headset)]
        default: []
        }
        let keys = Set(screen.focus.parts.map(\.key))
        return candidates.map(FocusPart.Key.part).first(where: keys.contains)
    }

    /// What plays the game's sound, as its node's symbol.
    func soundSymbol(_ way: SoundWay?) -> String {
        switch way {
        case .tv: "tv"
        case .consoleHeadphones: "headphones"
        case .fromMac: "speaker.wave.2"
        case .consoleBluetooth: "airpods"
        case nil: "speaker.slash"
        }
    }

    /// A console reaches the router by cable or Wi-Fi; GeForce NOW by the internet.
    func trunkTitle(_ target: PlayTarget) -> String {
        guard target != .geforceNow else { return catalogue.text(.linkInternetTitle) }
        // What the person said about it, since this app can't see it.
        switch screen.source.answers.saidSo[SaidSo.console] {
        case "cable": return catalogue.text(.askCable)
        case "wifi": return catalogue.text(.askWifi)
        default: return catalogue.text(.askConsoleWhich)
        }
    }

    private func toggle(_ part: ScenePart) {
        screen.openPart(part.picturePart)
    }

    /// The app a platform's way uses on this device, as a tag above its tile,
    /// or under its name in the line of "Only what's used", where the lines' words are above.
    @ViewBuilder
    func appTag(_ app: String?, below: Bool = false) -> some View {
        if let app {
            AppTag(name: app)
                .offset(y: below ? Spot.tile + 44 : -36)
        }
    }

    @ViewBuilder
    func sourceTile(_ target: PlayTarget, isPlayed: Bool, isOnPath: Bool, faded: Bool, spotlit: Bool, compact: Bool) -> some View {
        let name = target == .geforceNow ? catalogue.wording.label(for: target) : catalogue.text(target == .ps5 ? .nodePS5 : .nodeXbox)
        // GeForce NOW is a game running far away, so a server, not the internet's cloud.
        let symbol = target == .geforceNow ? "server.rack" : target.symbol
        if catalogue.comingSoon.contains(target) {
            SceneNode(symbol: symbol, title: name, subtitle: catalogue.text(.oneComingSoon), style: .ghost, outlined: false, faded: faded, spotlit: false, compact: compact)
                .help(catalogue.text(.oneComingSoonHelp, value: name))
        } else if isPlayed {
            Button {
                screen.choose(target)
            } label: {
                SceneNode(symbol: symbol, title: name, subtitle: nil, style: .normal, outlined: isOnPath, faded: faded, spotlit: spotlit, compact: compact)
            }
            .buttonStyle(.plain)
            .help(catalogue.text(.oneStepsHelp, value: name))
        } else {
            Button {
                screen.addPlatform(target)
            } label: {
                SceneNode(symbol: symbol, title: name, subtitle: "+ " + catalogue.text(.oneAdd), style: .ghost, outlined: false, faded: faded, spotlit: spotlit, compact: compact)
            }
            .buttonStyle(.plain)
            .help(catalogue.text(.oneAddHelp, value: name))
        }
    }

    @ViewBuilder
    func cardNode(_ state: CardState, faded: Bool, spotlit: Bool, compact: Bool) -> some View {
        let symbol = TierDiagram.NodeKind.captureCard.symbol
        let title = catalogue.text(.nodeCaptureCard)
        switch state {
        case .detected:
            // On the Mac or on the strap, wherever it's plugged in.
            let facts = screen.source.facts
            let name = facts.mac?.captureDevices.first(where: catalogue.isCaptureCard)?.name
                ?? facts.captureCardsOnHeadset(catalogue: catalogue).first.map { card in
                    // A tick once it has shown a picture here: it works.
                    catalogue.text(.oneCardOnStrap, value: catalogue.knownCard(for: card)?.name ?? card.name)
                        + (facts.captureSignalOnHeadset(catalogue: catalogue) ? " ✓" : "")
                }
            Button { toggle(.card) } label: {
                SceneNode(symbol: symbol, title: title, subtitle: name, style: .normal, outlined: false, faded: faded, spotlit: spotlit, compact: compact)
            }
            .buttonStyle(.plain)
        case .owned:
            Button { toggle(.card) } label: {
                SceneNode(symbol: symbol, title: title, subtitle: catalogue.text(.oneCardNotPlugged), style: .waiting, outlined: false, faded: faded, spotlit: spotlit, compact: compact)
            }
            .buttonStyle(.plain)
        case .none:
            Button { toggle(.card) } label: {
                SceneNode(symbol: symbol, title: title, subtitle: catalogue.text(cardGoesOnStrap ? .oneCardSpotStrap : .oneCardSpot), style: .ghost, outlined: false, faded: faded, spotlit: spotlit, compact: compact)
            }
            .buttonStyle(.plain)
            .help(catalogue.text(.captureCardExplainer))
        }
    }

    func deviceButton(_ part: ScenePart, symbol: String, title: String, subtitle: String?, style: NodeStyle, outlined: Bool, faded: Bool, spotlit: Bool, compact: Bool = false) -> some View {
        Button { toggle(part) } label: {
            SceneNode(symbol: symbol, title: title, subtitle: subtitle, style: style, outlined: outlined, faded: faded, spotlit: spotlit, compact: compact)
        }
        .buttonStyle(.plain)
        .help(screen.catalogue.text(.oneTestsHelp))
    }

    /// - Parameters:
    ///   - detail: in place of the link's own, such as when it matters.
    ///   - optional: it matters only for some games, so its words show lighter.
    /// - Parameters:
    ///   - title: whose link it is, such as "Vision Pro's connection", in place of the link's own name.
    ///   - detail: what it is now, such as "Wi-Fi", in place of its detail's first sentence.
    func linkButton(_ part: ScenePart, link: NetworkPicture.Link, title: String? = nil, detail: String? = nil, parts: Set<ChangedPart>, changed: SetupChange?, faded: Bool, optional: Bool = false, spotlit: Bool, warning: String?) -> some View {
        let changedPart: ChangedPart = switch part {
        case .macRouter: .macRouter
        case .routerHeadset: .routerHeadset
        default: .macHeadset
        }
        return Button { toggle(part) } label: {
            LineWords(title: title ?? link.title, detail: detail ?? Self.shortDetail(link.detail), warning: warning, isChanged: parts.contains(changedPart), changed: changed, isFaded: faded, isSpotlit: spotlit)
        }
        .buttonStyle(.plain)
        .opacity(optional && !spotlit ? 0.8 : 1)
        .modifier(LabelWidth(width: spotlit ? 220 : nil))
        .help(screen.catalogue.text(.oneTestsHelp))
    }

    /// A link's detail cut to its first sentence when that's a short value,
    /// such as "Carries 4K". A longer explanation stays in the panel, so the
    /// picture says each thing once and its words stay a name and a value.
    static func shortDetail(_ detail: String) -> String? {
        let first = detail.split(separator: ".", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return !first.isEmpty && first.count <= 22 ? first : nil
    }

    /// The change dot, on a tile's rim.
    @ViewBuilder
    func dot(_ part: ChangedPart, at center: CGPoint, parts: Set<ChangedPart>, changed: SetupChange?) -> some View {
        if let changed, parts.contains(part) {
            ChangeDot(change: changed)
                .position(x: center.x + Spot.rim.width / 2, y: center.y - Spot.rim.height / 2)
        }
    }
}
