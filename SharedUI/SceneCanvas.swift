// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

struct SceneCanvas: View {
    @Environment(PlatformScreen.self) var screen
    @Environment(\.pictureFade) private var fade
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The picture's size now: all the space there is, at the zoom there is.
    let size: CGSize

    var catalogue: Catalogue { screen.catalogue }

    var body: some View {
        let simple = screen.simple
        let at = simple.map { SceneLayout(simple: $0, bounds: size, sound: screen.focus.parts.first { $0.key == .sound }?.soundChoice) } ?? .full(screen, bounds: size)
        // With "Only what's used" on, what the way doesn't use: small and dim, under the line.
        let soundInLine = simple.map { SceneLayout.soundHasItsOwnWay($0, sound: screen.focus.parts.first { $0.key == .sound }?.soundChoice) } ?? false
        let others = Set(simple?.others ?? []).subtracting(soundInLine ? [.mac, .router] : [])
        let picture = screen.networkPicture
        let played = Set(playedPlatforms(screen.source.answers))
        // The screen is always about one platform.
        let selected: PlayTarget? = screen.focusedPlatform
        let path = selected.flatMap(screen.platformPath)
        let changed = screen.source.latestChange
        let parts = changed?.parts ?? []
        let card = cardState
        let consoles = [PlayTarget.ps5, .xbox].filter(played.contains)
        let lit = screen.spotlightParts
        let isSpotlit = !lit.isEmpty
        // A lit line keeps its two ends, so it reads as joining them.
        let kept = lit.union(lit.flatMap(\.devices).map(PicturePart.device))
        // The console in the card: the open one if its path uses the card, else the first.
        let hdmiSource = selected.flatMap { target in path?.joins(.source, .captureCard) == true ? target : nil } ?? consoles.first
        // Mac games' multiplayer part: this Mac's link to the router, and the
        // router, matter only for those games, so they stay clear but dashed,
        // and only for someone who plays them. Otherwise they fade like the rest.
        let multiplayer = selected?.hasMultiplayer == true && screen.source.answers.playsMultiplayer
        // A console's own link to the router; the Mac's for Mac games.
        let consoleOnline = multiplayer && selected != .macGames
        let multiplayerLink = consoleOnline ? PicturePart.between(.source, .router) : PicturePart.between(.mac, .router)
        let focusParts = screen.focus.parts
        // The internet: on GeForce NOW's path, and multiplayer Mac games'.
        let internet = internetStatus(facts: screen.source.facts, catalogue: catalogue)
        let internetLit = selected.map(Spot.viaInternet) == true
        let internetOnPath = internetLit || multiplayer
        let internetPart = internetLit ? PicturePart.between(.source, .router) : multiplayerLink
        // Where the open platform's way connects the game controller.
        let controllerLink = screen.focus.controller
        let controllerEnd: CGPoint? = switch controllerLink?.to {
        case .headset: at.headset
        case .mac: at.mac
        case .console: selected.flatMap { [.ps5, .xbox].contains($0) ? at.source($0) : nil }
        case nil: nil
        }
        // With "Only what's used" on and nowhere in the line for it, the controller waits with the rest.
        let controllerTarget = others.contains(.controller) ? nil : controllerEnd
        // Lit only on a platform whose way goes through the internet.
        let internetSpotlit = internetOnPath && lit.contains(internetPart)
        // Whose internet it is, and its test in a few words beside it: its delay
        // when busy and its download. On GeForce NOW's way it's the Vision
        // Pro's, measured there or, until then, from the Mac; otherwise the Mac's.
        let internetTitle = catalogue.text(internetLit ? .focusHeadsetInternet : multiplayer ? .compMacInternet : .linkInternetTitle)
        let internetWords: String = {
            let facts = screen.source.facts
            let result = internetLit ? facts.visionProInternet(catalogue: catalogue)?.result : facts.currentInternet
            if let result {
                return catalogue.text(.oneInternetCloud, fill: ["delay": String(Int(result.busyDelayMs.rounded())), "down": String(Int(result.downloadMbps.rounded()))])
            }
            return catalogue.text(internetLit || facts.testResults.internet == nil ? .compNotTested : .oneInternetStale)
        }()

        func point(_ spot: HomeSpot, toward other: HomeSpot? = nil) -> CGPoint {
            switch spot {
            case .source: at.source(selected ?? .ps5)
            case .captureCard: at.card
            case .router: at.router
            case .mac: at.mac
            case .headset: at.headset
            }
        }
        /// A line on the picture: straight, except a source's line to the router
        /// that comes over the internet, which goes through the internet.
        func segments(_ a: HomeSpot, _ b: HomeSpot) -> [(CGPoint, CGPoint)] {
            if Set([a, b]) == [.source, .router], let selected, Spot.viaInternet(selected) {
                return [(at.source(selected), at.internet), (at.internet, at.router)]
            }
            return [(point(a, toward: b), point(b, toward: a))]
        }
        func leg(_ a: HomeSpot, _ b: HomeSpot) -> WayPath.Leg? {
            path?.legs.first { ($0.from == a && $0.to == b) || ($0.from == b && $0.to == a) }
        }
        func faded(_ onPath: Bool) -> Bool { path != nil && !onPath }
        /// Faded behind a spotlight unless it's lit, otherwise faded off the open path.
        func dim(_ part: PicturePart, onPath: Bool) -> Bool {
            isSpotlit ? !kept.contains(part) : faded(onPath)
        }
        /// A line the open platform's panel has a part for takes that part's
        /// grade, so the picture never disagrees with the panel. Others keep their own.
        func grade(_ a: HomeSpot, _ b: HomeSpot, else other: ComponentGrade) -> ComponentGrade {
            focusParts.first(where: { $0.key == .part(.between(a, b)) })?.grade ?? other
        }
        /// A fix's reason, in full on its lit line's words, else the line's own warning there.
        func spotWords(_ part: PicturePart, warning: String?) -> String? {
            guard lit.contains(part) else { return nil }
            return screen.spotlightWords ?? warning
        }
        func role(_ onPath: Bool, optional: Bool = false) -> LineRole {
            onPath ? .path : optional ? .optional : .off
        }

        // The sound's own way, when the Mac relays it: from the card's HDMI out to
        // the stick on the Mac, then over the home network to the Vision Pro.
        // Dashed, where the picture's way is solid (decided 20 Nov 2026).
        let relayPart = screen.focus.parts.first { $0.key == .sound }
        let soundRelayed = relayPart?.soundChoice?.chosen == .fromMac && (simple == nil || soundInLine)
        // The stick's leg is as good as the sound's row says, except when that
        // row is yellow for Mac Virtual Display or the Mac's Wi-Fi, which are
        // no fault of the stick.
        let relayRow = relayPart?.rows.first
        let relayGrade = ["sound.desktop", "sound.macWifi", "sound.macOnWifi"].contains(relayRow?.id ?? "") ? .good : relayRow?.grade ?? .unknown
        /// A line that's off the picture's way carries the sound instead.
        func withSound(_ line: SceneLine, grade: ComponentGrade, words: ScreenText) -> SceneLine {
            guard soundRelayed, line.role == .off else { return line }
            return SceneLine(id: line.id, from: line.from, to: line.to, role: .path, grade: grade, badge: true, dimmed: isSpotlit && line.dimmed, sound: true, soundWords: catalogue.text(words))
        }

        // Every line, in its role. With no platform open, the home network's links show their own state.
        let macRouterOnPath = leg(.mac, .router) != nil || path == nil
        let routerHeadsetOnPath = leg(.router, .headset) != nil || path == nil
        let macHeadsetOnPath = leg(.mac, .headset) != nil || path == nil
        let strapLeg = leg(.captureCard, .headset)
        var lines: [SceneLine] = []
        // Each source has its own line down: a console's to the router, GeForce
        // NOW's to the internet, whose line to the router carries its state.
        // A source that's coming soon isn't in the picture at all.
        for target in Spot.sources where !catalogue.comingSoon.contains(target) {
            let onPath = selected == target && leg(.source, .router) != nil
            let viaInternet = Spot.viaInternet(target)
            let online = consoleOnline && selected == target
            // Off the way's path, a console's link is what the person said it is.
            let said: ComponentGrade = switch screen.source.answers.saidSo[SaidSo.console] {
            case "cable": .good
            case "wifi": .couldBeBetter
            default: .unknown
            }
            lines.append(SceneLine(id: "source.\(target.rawValue)", from: at.source(target), to: viaInternet ? at.internet : at.router, role: role(onPath, optional: online), grade: grade(.source, .router, else: viaInternet ? .unknown : said), badge: !viaInternet, dimmed: dim(.between(.source, .router), onPath: onPath || online)))
        }
        // The other players' line has no state of its own: it takes the internet's.
        lines.append(SceneLine(id: "multiplayer", from: at.multiplayer, to: at.internet, role: role(false, optional: multiplayer), grade: internet.grade, badge: false, dimmed: isSpotlit && !lit.contains(multiplayerLink)))
        // The router's line to the internet: GeForce NOW's own judgement of it while that's open, else the internet test's.
        lines.append(SceneLine(id: "internet", from: at.router, to: at.internet, role: role(internetLit, optional: multiplayer), grade: internetLit ? grade(.source, .router, else: internet.grade) : internet.grade, dimmed: isSpotlit && !lit.contains(internetPart)))
        // The capture card's three lines, always: HDMI from each console, USB to the Mac, and the strap to the Vision Pro.
        for console in [PlayTarget.ps5, .xbox] where !catalogue.comingSoon.contains(console) {
            let onPath = selected == console && leg(.source, .captureCard) != nil
            lines.append(SceneLine(id: "hdmi.\(console.rawValue)", from: at.source(console), to: at.card, role: role(onPath), grade: grade(.source, .captureCard, else: .unknown), dimmed: dim(.between(.source, .captureCard), onPath: onPath)))
        }
        // For the sound this is the stick on the card's HDMI out: as good as the sound's own row says.
        lines.append(withSound(SceneLine(id: "usb", from: at.card, to: at.mac, role: role(leg(.captureCard, .mac) != nil), grade: grade(.captureCard, .mac, else: .unknown), dimmed: dim(.between(.captureCard, .mac), onPath: true)), grade: relayGrade, words: .soundLegStick))
        lines.append(SceneLine(id: "strap", from: at.card, to: at.headset, role: role(strapLeg != nil), grade: grade(.captureCard, .headset, else: strapLeg?.link.state.grade ?? .unknown), dimmed: dim(.between(.captureCard, .headset), onPath: true)))
        // For the sound, the Mac's leg is judged by what carries it, and says
        // which: green by cable, yellow on Wi-Fi, where a cable is steadier
        // (measured 20 Nov 2026). The Vision Pro's leg is always Wi-Fi on this
        // way, as the card has the strap's port, so Wi-Fi is as good as it gets
        // there and is green (decided 20 Nov 2026).
        let soundFacts = screen.source.facts
        let macWired = soundFacts.mac?.isOnEthernet
        let headsetWired = soundFacts.headsetOnEthernet(catalogue: catalogue)
        lines.append(withSound(SceneLine(id: "macRouter", from: at.mac, to: at.router, role: role(macRouterOnPath, optional: multiplayer && !consoleOnline), grade: grade(.mac, .router, else: picture.macToRouter.grade), dimmed: dim(.between(.mac, .router), onPath: true)), grade: macWired.map { $0 ? .good : .couldBeBetter } ?? .unknown, words: macWired == false ? .soundLegWifiMac : .soundLegCable))
        lines.append(withSound(SceneLine(id: "routerHeadset", from: at.router, to: at.headset, role: role(routerHeadsetOnPath), grade: grade(.router, .headset, else: picture.routerToHeadset.grade), dimmed: dim(.between(.router, .headset), onPath: true)), grade: .good, words: headsetWired ? .soundLegCable : .soundLegWifi))
        // Mac Virtual Display open while the Mac relays the sound: its line from
        // the Mac to the Vision Pro shows yellow, with a chip saying it adds lag
        // and to close it first (decided 20 Nov 2026).
        let desktopLags = soundRelayed && soundLagsBehindDesktop(soundFacts, catalogue)
        if desktopLags {
            lines.append(SceneLine(id: "macHeadset", from: at.mac, to: at.headset, role: .path, grade: .couldBeBetter, dimmed: isSpotlit))
        } else {
    lines.append(SceneLine(id: "macHeadset", from: at.mac, to: at.headset, role: role(macHeadsetOnPath), grade: grade(.mac, .headset, else: picture.macToHeadset.grade), dimmed: dim(.between(.mac, .headset), onPath: true)))
        }

        let marked = screen.chosenPart ?? screen.markedPart
        let markColor: Color = screen.chosenPart != nil ? .accentColor : marked.map { GradeIcon.color($0.grade) } ?? .clear
        let markLights = marked?.lights ?? []
        // The controller isn't a part of the picture's home, so it glows on its own.
        let markController = marked?.key == .controller
        let controllerPart = screen.focus.parts.first { $0.key == .controller }
        let controllerRow = controllerPart?.rows.first
        // How the game is heard, on a way whose sound doesn't reach the Vision Pro.
        let soundPart = screen.focus.parts.first { $0.key == .sound }
        let soundWay = soundPart?.soundChoice?.chosen
        let soundRow = soundPart?.rows.first
        // What plays it, joined to its node by a dotted line: the card's HDMI out
        // for a TV, the controller for headphones, the console for Bluetooth, and
        // the Mac and the Vision Pro for the Mac's relay.
        let soundEnds: [CGPoint] = switch soundWay {
        case .tv: [at.card]
        case .consoleHeadphones: controllerTarget == nil ? [] : [at.controller]
        case .consoleBluetooth: selected.flatMap { [.ps5, .xbox].contains($0) ? [at.source($0)] : nil } ?? []
        case .fromMac: soundRelayed || others.contains(.mac) ? [at.headset] : [at.mac, at.headset]
        case nil: []
        }

        return ZStack(alignment: .topLeading) {
            // Where games come from: a new one has the change dot by multiplayer.
            if let changed, parts.contains(.sources) {
                ChangeDot(change: changed)
                    .position(x: at.multiplayer.x + Spot.rim.width / 2 + 4, y: at.multiplayer.y - Spot.rim.height / 2)
            }

            // Under everything: the chosen part glows blue, or with nothing chosen
            // the part the verdict comes from glows in its colour.
            ForEach(Array(markLights), id: \.self) { part in
                switch part {
                case .link(let a, let b):
                    ForEach(Array(segments(a, b).enumerated()), id: \.offset) { _, segment in
                        Glow(from: segment.0, to: segment.1, color: markColor, width: 16)
                    }
                case .device(let place):
                    Circle()
                        .fill(markColor.opacity(0.22))
                        .frame(width: Spot.tile + 30, height: Spot.tile + 30)
                        .position(point(place))
                        .accessibilityHidden(true)
                }
            }
            // A lit line glows blue.
            ForEach(Array(lit), id: \.self) { part in
                if case .link(let a, let b) = part {
                    ForEach(Array(segments(a, b).enumerated()), id: \.offset) { _, segment in
                        Glow(from: segment.0, to: segment.1)
                    }
                }
            }

            // The lines: quiet hairlines, the open path's in colour. With
            // "Only what's used" on, only the way's: the rest have moved.
            ForEach(simple == nil ? lines : lines.filter { $0.role != .off }) { line in
                Line(from: line.from, to: line.to, color: line.color, width: line.sound ? 3 : line.width, dashed: line.sound)
                    .opacity(line.role != .off && line.dimmed ? fade : 1)
            }
            // The controller's line, to where the open platform's way connects it: dotted when wireless.
            if markController {
                if let controllerTarget {
                    Glow(from: at.controller, to: controllerTarget, color: markColor, width: 14)
                }
                Circle()
                    .fill(markColor.opacity(0.22))
                    .frame(width: Spot.smallTile + 30, height: Spot.smallTile + 30)
                    .position(at.controller)
                    .accessibilityHidden(true)
            }
            if let controllerTarget {
                // Its state's colour once the app can see it: green connected, red not.
                Line(from: at.controller, to: controllerTarget, color: controllerPart.map { $0.grade == .unknown ? Color.secondary : GradeIcon.color($0.grade) } ?? .secondary, width: 1.8, dotted: controllerLink?.by != "USB")
                    .opacity(isSpotlit ? fade : 1)
            }
            if soundPart != nil {
                ForEach(Array(soundEnds.enumerated()), id: \.offset) { _, end in
                    Line(from: at.sound, to: end, color: soundRow.map { $0.grade == .unknown ? Color.secondary : GradeIcon.color($0.grade) } ?? .secondary, width: 1.8, dotted: true)
                        .opacity(isSpotlit ? fade : 1)
                }
            }
            // Which lines are which, while the sound has a way of its own.
            if soundRelayed {
                HStack(spacing: 16) {
                    ForEach([false, true], id: \.self) { isSound in
                        HStack(spacing: 6) {
                            Line(from: CGPoint(x: 0, y: 6), to: CGPoint(x: 34, y: 6), color: .secondary, width: 3, dashed: isSound)
                                .frame(width: 34, height: 12)
                            Text(catalogue.text(isSound ? .legSound : .legVideo))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isSound ? Color.soundWord : Color.videoWord)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.nodeFill))
                .opacity(isSpotlit ? fade : 1)
                .position(x: 120, y: size.height - 26)
                .accessibilityHidden(true)
            }
            // Each coloured line's state, as a badge at its middle. Clicking it
            // opens that line's part, as its words do (decided 18 Nov 2026).
            ForEach(lines.filter { $0.role != .off && $0.badge }) { line in
                // A line carrying the sound opens the sound's part.
                let key = line.sound ? FocusPart.Key.sound : partKey(for: line.id)
                Button {
                    guard let key else { return }
                    screen.choosePart(screen.chosenPart?.key == key ? nil : key)
                } label: {
                    LineBadge(grade: line.grade, isSound: line.sound)
                }
                .buttonStyle(.plain)
                // Which line it is, not only how it's doing.
                .accessibilityLabel(line.sound ? "\(catalogue.text(.focusSound)): \(GradeIcon.words(line.grade))" : badgeWords(for: key, grade: line.grade))
                .disabled(key == nil)
                .opacity(line.role == .optional ? 0.8 : line.dimmed ? fade : 1)
                .position(line.middle)
                // What carries the sound here, under its speaker, as HDMI is
                // said by its tick (decided 20 Nov 2026).
                if let words = line.soundWords {
                    // Under a line that runs across; beside one that runs up,
                    // where under would sit on the line itself.
                    let steep = abs(line.to.y - line.from.y) > abs(line.to.x - line.from.x)
                    // Beside a steep line, on the side with more room. Under a
                    // flatter one, toward the end it rises to, clear of the line.
                    let onLeft = line.middle.x > size.width / 2
                    let fallsRight = (line.to.y - line.from.y) * (line.to.x - line.from.x) > 0
                    Color.clear
                        .frame(width: 0, height: 0)
                        .overlay(alignment: steep ? (onLeft ? .trailing : .leading) : (fallsRight ? .topTrailing : .topLeading)) {
                            LineWords(title: catalogue.text(.legSound), detail: words, warning: nil, isFaded: line.dimmed, isSpotlit: false, carries: .sound)
                                .fixedSize()
                                .offset(x: steep ? (onLeft ? -18 : 18) : (fallsRight ? 8 : -8), y: steep ? 0 : 16)
                        }
                        .position(line.middle)
                        .accessibilityHidden(true)
                }
            }
            if desktopLags, let desktop = lines.first(where: { $0.id == "macHeadset" }) {
                LineWords(title: catalogue.text(.desktopLagTitle), detail: catalogue.text(.desktopLagDetail), warning: nil, isFaded: desktop.dimmed, isSpotlit: false)
                    .frame(width: 220)
                    .position(x: desktop.middle.x, y: desktop.middle.y + 44)
                    .accessibilityHidden(true)
            }
            // The strap's leg says what it is too, like HDMI's.
            if let strap = lines.first(where: { $0.id == "strap" && $0.role == .path }) {
                LineWords(title: catalogue.text(soundRelayed ? .legVideo : .linkUSBTitle), detail: soundRelayed ? catalogue.text(.linkUSBTitle) : nil, warning: nil, isFaded: strap.dimmed, isSpotlit: false, carries: soundRelayed ? .video : nil)
                    .fixedSize()
                    .position(x: strap.middle.x, y: strap.middle.y + 30)
                    .accessibilityHidden(true)
            }

            // The devices, each in the same round tile.
            ForEach(Spot.sources.filter { !catalogue.comingSoon.contains($0) }, id: \.self) { target in
                let isOpen = selected == target
                sourceTile(
                    target,
                    isPlayed: played.contains(target),
                    isOnPath: isOpen && path?.device(at: .source) != nil,
                    faded: isSpotlit ? !(isOpen && kept.contains(.device(.source))) : path != nil && !isOpen,
                    spotlit: isOpen && lit.contains(.device(.source)),
                    compact: PicturePiece(rawValue: target.rawValue).map(others.contains) == true
                )
                .position(at.source(target))
            }
            Button {
                screen.openMultiplayer()
            } label: {
                SceneNode(symbol: "person.2", title: catalogue.text(.oneMultiplayer), subtitle: nil, style: .normal, outlined: false, faded: multiplayer ? isSpotlit && !lit.contains(multiplayerLink) : path != nil, spotlit: multiplayer && lit.contains(multiplayerLink), compact: others.contains(.multiplayer))
            }
            .buttonStyle(.plain)
            .help(screen.focusedPlatform.console != nil ? screen.multiplayerPart?.title ?? catalogue.text(.oneMultiplayerHelp) : catalogue.text(.oneMultiplayerHelp))
            .position(at.multiplayer)
            Button {
                if internetLit {
                    screen.openPart(.between(.source, .router))
                } else {
                    screen.openMultiplayer()
                }
            } label: {
                // Its name and the internet test beside it, clear of the line down to the router.
                SceneNode(symbol: "cloud", title: internetTitle, subtitle: internetWords, style: .normal, outlined: internetLit, faded: internetOnPath ? isSpotlit && !lit.contains(internetPart) : path != nil, spotlit: internetSpotlit, wordsBeside: simple == nil, compact: others.contains(.internet))
            }
            .buttonStyle(.plain)
            .position(at.internet)
            // Clicking the controller opens its part, where this way can see it.
            Button {
                guard controllerPart != nil else { return }
                screen.choosePart(screen.chosenPart?.key == .controller ? nil : .controller)
            } label: {
                SceneNode(
                    symbol: "gamecontroller",
                    title: catalogue.text(.oneController),
                    subtitle: controllerRow.flatMap { $0.grade == .unknown ? nil : $0.value },
                    diameter: Spot.smallTile,
                    style: controllerRow?.grade == .holdingBack ? .waiting : .normal,
                    outlined: controllerTarget != nil && controllerRow?.grade != .holdingBack,
                    faded: isSpotlit || controllerTarget == nil,
                    spotlit: false,
                    compact: others.contains(.controller)
                )
            }
            .buttonStyle(.plain)
                .position(at.controller)
            // The sound's node, like the controller's: clicking it opens its part.
            if soundPart != nil {
                Button {
                    screen.choosePart(screen.chosenPart?.key == .sound ? nil : .sound)
                } label: {
                    SceneNode(
                        symbol: soundSymbol(soundWay),
                        title: soundWay.map { $0.shortTitle(catalogue) } ?? catalogue.text(.focusSound),
                        subtitle: soundWay == nil ? catalogue.text(.soundChoose) : soundRow?.id == "sound.macAway" ? catalogue.text(.soundFromMacAwayShort) : soundRow?.grade == .couldBeBetter && soundRow?.id == "sound.way" ? catalogue.text(.soundFromMacWaitingShort) : nil,
                        diameter: Spot.smallTile,
                        style: soundWay == nil ? .waiting : .normal,
                        outlined: soundWay != nil,
                        faded: isSpotlit,
                        spotlit: screen.chosenPart?.key == .sound,
                        compact: false
                    )
                }
                .buttonStyle(.plain)
                .position(at.sound)
            }
            Group {
                cardNode(card, faded: dim(.device(.captureCard), onPath: path?.device(at: .captureCard) != nil), spotlit: lit.contains(.device(.captureCard)), compact: others.contains(.card))
                    .position(at.card)
                    .overlay(alignment: .topLeading) { dot(.captureCard, at: at.card, parts: parts, changed: changed) }
                deviceButton(.router, symbol: "wifi.router", title: catalogue.text(.netRouter), subtitle: nil, style: .normal, outlined: path?.device(at: .router) != nil, faded: dim(.device(.router), onPath: soundRelayed || multiplayer || path?.device(at: .router) != nil || leg(.router, .headset) != nil), spotlit: lit.contains(.device(.router)), compact: others.contains(.router))
                    .position(at.router)
                deviceButton(.mac, symbol: "laptopcomputer", title: macName, subtitle: nil, style: .normal, outlined: path?.device(at: .mac) != nil, faded: dim(.device(.mac), onPath: soundRelayed || path?.device(at: .mac) != nil || leg(.mac, .headset) != nil), spotlit: lit.contains(.device(.mac)), compact: others.contains(.mac))
                    .overlay(alignment: .top) { appTag(path?.device(at: .mac)?.node.app, below: simple != nil) }
                    .position(at.mac)
                    .overlay(alignment: .topLeading) { dot(.mac, at: at.mac, parts: parts, changed: changed) }
                deviceButton(.headset, symbol: "visionpro", title: headsetName, subtitle: headsetSubtitle, style: headsetStyle, outlined: path?.device(at: .headset) != nil, faded: dim(.device(.headset), onPath: true), spotlit: lit.contains(.device(.headset)))
                    .overlay(alignment: .top) { appTag(path?.device(at: .headset)?.node.app, below: simple != nil) }
                    .position(at.headset)
                    .overlay(alignment: .topLeading) { dot(.headset, at: at.headset, parts: parts, changed: changed) }
            }

            // Over the dimmed row, what it is.
            if let caption = at.othersCaption, let selected {
                Text(catalogue.text(.oneSimpleOthers, value: catalogue.wording.label(for: selected)))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .position(x: caption.x + at.shift.width, y: caption.y + at.shift.height)
            }

            // What joins them, in a few words beside each coloured line's badge:
            // the open path's, and multiplayer's while it matters. Of the sources'
            // lines, only the open one's has words.
            let trunk = PicturePart.between(.source, .router)
            if let selected, Spot.sources.contains(selected), !Spot.viaInternet(selected), leg(.source, .router) != nil || consoleOnline {
                // Clicking them opens the part where the person says which it is.
                let trunkKey: FocusPart.Key = leg(.source, .router) != nil ? .part(trunk) : .part(.device(.router))
                Button {
                    screen.choosePart(screen.chosenPart?.key == trunkKey ? nil : trunkKey)
                } label: {
                    LineWords(title: catalogue.text(.focusConsoleConnection, value: catalogue.wording.label(for: selected)), detail: trunkTitle(selected), warning: spotWords(trunk, warning: nil), isFaded: dim(trunk, onPath: true), isSpotlit: lit.contains(trunk))
                }
                .buttonStyle(.plain)
                .modifier(LabelWidth(width: lit.contains(trunk) ? 220 : nil))
                .modifier(Anchored(edge: at.edge("label.trunk")))
                .position(at.trunkLabel(selected))
            }
            if let hdmiSource, leg(.source, .captureCard) != nil {
                let hdmi = PicturePart.between(.source, .captureCard)
                LineWords(title: catalogue.text(.linkHDMITitle), detail: soundRelayed ? catalogue.text(.linkHDMITitle) : nil, warning: spotWords(hdmi, warning: nil), isFaded: dim(hdmi, onPath: true), isSpotlit: lit.contains(hdmi), carries: soundRelayed ? .both : nil)
                    .modifier(LabelWidth(width: lit.contains(hdmi) ? 220 : nil))
                    .modifier(Anchored(edge: at.edge("label.hdmi", mirrored: at.source(hdmiSource).x < at.card.x)))
                    .position(at.hdmiLabel(hdmiSource))
            }
            if leg(.captureCard, .mac) != nil {
                let usb = PicturePart.between(.captureCard, .mac)
                LineWords(title: catalogue.text(.linkUSBTitle), detail: nil, warning: spotWords(usb, warning: nil), isFaded: dim(usb, onPath: true), isSpotlit: lit.contains(usb))
                    .modifier(LabelWidth(width: lit.contains(usb) ? 220 : nil))
                    .modifier(Anchored(edge: at.edge("label.usb")))
                    .position(at.usbLabel)
            }
            if macRouterOnPath || (multiplayer && !consoleOnline) {
                linkButton(.macRouter, link: picture.macToRouter, title: catalogue.text(.focusMacConnection), detail: picture.macToRouter.title, parts: parts, changed: changed, faded: dim(multiplayerLink, onPath: true), optional: !macRouterOnPath, spotlit: lit.contains(multiplayerLink), warning: spotWords(multiplayerLink, warning: picture.macToRouter.warning))
                    .modifier(Anchored(edge: at.edge("label.macRouter")))
                    .position(at.macRouterLabel)
                    .zIndex(lit.contains(multiplayerLink) ? 1 : 0)
            }
            if routerHeadsetOnPath {
                linkButton(.routerHeadset, link: picture.routerToHeadset, title: catalogue.text(.focusHeadsetConnection), detail: picture.routerToHeadset.title, parts: parts, changed: changed, faded: dim(.between(.router, .headset), onPath: true), spotlit: lit.contains(.between(.router, .headset)), warning: spotWords(.between(.router, .headset), warning: picture.routerToHeadset.warning))
                    .modifier(Anchored(edge: at.edge("label.routerHeadset")))
                    .position(at.routerHeadsetLabel)
                    .zIndex(lit.contains(.between(.router, .headset)) ? 1 : 0)
            }
            if macHeadsetOnPath, !desktopLags {
                linkButton(.macHeadset, link: picture.macToHeadset, parts: parts, changed: changed, faded: dim(.between(.mac, .headset), onPath: true), spotlit: lit.contains(.between(.mac, .headset)), warning: spotWords(.between(.mac, .headset), warning: picture.macToHeadset.warning))
                    .modifier(Anchored(edge: at.edge("label.macHeadset")))
                    .position(at.macHeadsetLabel)
                    .zIndex(lit.contains(.between(.mac, .headset)) ? 1 : 0)
            }
            // How the controller connects, in small words by its line.
            if let controllerLink, let controllerTarget {
                Text(controllerLink.by)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .modifier(Halo())
                    .fixedSize()
                    .opacity(isSpotlit ? fade : 1)
                    .modifier(Anchored(edge: at.edge("label.controller")))
                    .position(at.controllerLabel(to: controllerTarget))
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: selected)
        // Switching "Only what's used", in either app, moves the pieces rather than jumping.
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: simple)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: lit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your setup")
    }
}
