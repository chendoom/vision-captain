// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// What each tier uses, drawn as a chain from the source to the headset, with
// every link judged from what's known: the network test, the Mac's own facts,
// and what the person owns. Green when it's good enough to play, with a
// warning when something could still be better, yellow when it falls short,
// grey when it can't be seen, and dotted when it still needs buying. The chain is catalogue data; what each kind of link checks is code.

/// A tier's chain, as written in the catalogue.
public struct TierDiagram: Decodable, Sendable, Equatable {
    public enum NodeKind: String, Sendable {
        case ps5, xbox, mac, router, headset, captureCard, cloud
    }

    public enum LinkKind: String, Sendable {
        /// The console to the router. This app can't see it.
        case consoleNetwork
        /// The Mac to the router, from the Mac's own facts.
        case macNetwork
        /// The router to the headset, from the network test.
        case headsetWifi
        /// The router to the headset by a network cable, through a USB Ethernet
        /// adapter in the strap, from the network test.
        case headsetEthernet
        case virtualDisplay
        /// The console into the capture card.
        case hdmi
        /// The capture card into the Mac, with its USB speed.
        case usbToMac
        /// The capture card into the headset, through the strap.
        case strapUSB
        /// The Mac to the headset, by the strap's cable.
        case strapCable
        /// NVIDIA's servers to the router.
        case internet
    }

    public struct Node: Sendable, Equatable {
        public let kind: NodeKind
        /// The app this tier uses on that device, such as "Vision Captain".
        public let app: String?
    }

    public let nodes: [Node]
    /// One between each pair of nodes, in order.
    public let links: [LinkKind]
    /// What this tier needs over the network, for the Wi-Fi and internet links.
    public let needMbps: Double?

    private struct RawNode: Decodable {
        let kind: String
        let app: String?
    }

    private enum CodingKeys: String, CodingKey {
        case nodes, links, needMbps
    }

    private struct UnreadableDiagram: Error {}

    /// Throws for a kind this build doesn't know, or links that don't join the nodes.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nodes = try c.decode([RawNode].self, forKey: .nodes).map { raw in
            guard let kind = NodeKind(rawValue: raw.kind) else { throw UnreadableDiagram() }
            return Node(kind: kind, app: raw.app)
        }
        links = try c.decode([String].self, forKey: .links).map { raw in
            guard let kind = LinkKind(rawValue: raw) else { throw UnreadableDiagram() }
            return kind
        }
        needMbps = try c.decodeIfPresent(Double.self, forKey: .needMbps)
        guard nodes.count >= 2, links.count == nodes.count - 1 else { throw UnreadableDiagram() }
    }
}

/// A tier's chain, ready to draw.
public struct DiagramPicture: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case good, couldBeBetter
        /// Can't be seen from here.
        case unknown
        /// Needs something the person doesn't own yet, such as a capture card.
        case needsBuying
    }

    public struct Node: Sendable, Equatable, Identifiable {
        public let id: Int
        public let kind: TierDiagram.NodeKind
        public let name: String
        public let app: String?
    }

    public struct Link: Sendable, Equatable, Identifiable {
        public let id: Int
        public let title: String
        public let detail: String
        public let state: State
        /// Something that could be better on a link that's good enough, such as
        /// a strap on a USB 2 cable. The link stays green, with this as a "!" line.
        public let warning: String?
        /// What would make it better at no cost, such as "Swap the strap's cable
        /// for a faster one". Its reason is `warning`, or `detail` when there's none.
        public let fix: String?
        /// What kind of link it is, such as the strap's cable.
        public let kind: TierDiagram.LinkKind?

        public init(id: Int, title: String, detail: String, state: State, warning: String? = nil, fix: String? = nil, kind: TierDiagram.LinkKind? = nil) {
            self.id = id
            self.title = title
            self.detail = detail
            self.state = state
            self.warning = warning
            self.fix = fix
            self.kind = kind
        }
    }

    public let nodes: [Node]
    public let links: [Link]
}

/// - Parameter testedOn: `networkConnectionKey` when the network result arrived,
///   so a result from another connection doesn't count.
public func makeTierDiagram(_ rung: LadderRung, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue, testedOn: String? = nil) -> DiagramPicture? {
    guard let diagram = rung.diagram else { return nil }
    return makeDiagram(diagram, need: diagram.needMbps, facts: facts, findings: findings, catalogue: catalogue, testedOn: testedOn)
}

/// A way on a tier: the way's own chain when it has one, such as a cable where
/// the tier draws Wi-Fi, judged against what the tier needs.
public func makeWayDiagram(_ route: Route, on rung: LadderRung, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue, testedOn: String? = nil) -> DiagramPicture? {
    guard let diagram = route.diagram ?? rung.diagram else { return nil }
    let need = rung.diagram?.needMbps ?? diagram.needMbps
    return makeDiagram(diagram, need: need, facts: facts, findings: findings, catalogue: catalogue, testedOn: testedOn, way: route)
}

/// A tier's app label can name each of its apps, joined by " or ", such as
/// "This app or That app". A way that is one of them shows only its own name
/// (decided 19 Nov 2026). A label with one app, such as "Vision Captain", is itself.
func appLabel(_ app: String?, for way: Route?) -> String? {
    guard let app, let way, app.components(separatedBy: " or ").contains(way.title) else { return app }
    return way.title
}

private func makeDiagram(_ diagram: TierDiagram, need: Double?, facts: SetupFacts, findings: TestFindings, catalogue: Catalogue, testedOn: String?, way: Route? = nil) -> DiagramPicture {
    let nodes = diagram.nodes.enumerated().map { index, node in
        DiagramPicture.Node(id: index, kind: node.kind, name: nodeName(node.kind, facts: facts, catalogue: catalogue), app: appLabel(node.app, for: way))
    }
    // A way that comes over the internet, such as GeForce NOW, never touches this Mac.
    let overInternet = diagram.links.contains(.internet)
    let links = diagram.links.enumerated().map { index, kind in
        let judged = judge(kind, need: need, facts: facts, findings: findings, catalogue: catalogue, testedOn: testedOn, overInternet: overInternet)
        return DiagramPicture.Link(id: index, title: judged.title, detail: judged.detail, state: judged.state, warning: judged.warning, fix: judged.fix, kind: kind)
    }
    return DiagramPicture(nodes: nodes, links: links)
}

private func nodeName(_ kind: TierDiagram.NodeKind, facts: SetupFacts, catalogue: Catalogue) -> String {
    switch kind {
    case .ps5: return catalogue.text(.nodePS5)
    case .xbox: return catalogue.text(.nodeXbox)
    case .mac: return facts.mac.map { catalogue.macTitle(forIdentifier: $0.modelIdentifier) } ?? catalogue.text(.yourMac)
    case .router: return catalogue.text(.netRouter)
    case .headset: return facts.headset.map(catalogue.headsetTitle(for:)) ?? "Vision Pro"
    case .captureCard:
        let card = facts.detectedCaptureCards(catalogue: catalogue).first.flatMap(catalogue.knownCard(for:))
        return card?.name ?? catalogue.text(.nodeCaptureCard)
    case .cloud: return catalogue.text(.nodeCloud)
    }
}

/// What a link was found to be.
private struct Judged {
    let title: String
    let detail: String
    let state: DiagramPicture.State
    var warning: String?
    var fix: String?

    init(_ title: String, _ detail: String, _ state: DiagramPicture.State, warning: String? = nil, fix: String? = nil) {
        self.title = title
        self.detail = detail
        self.state = state
        self.warning = warning
        self.fix = fix
    }
}

private func judge(
    _ kind: TierDiagram.LinkKind,
    need: Double?,
    facts: SetupFacts,
    findings: TestFindings,
    catalogue: Catalogue,
    testedOn: String?,
    overInternet: Bool = false
) -> Judged {
    let needWords = need.map(plainNumber) ?? ""
    let ownsCard = facts.ownsCaptureCard(catalogue: catalogue)
    let ownsStrap = facts.meetsStrapNeed(catalogue: catalogue)
    switch kind {
    case .consoleNetwork:
        // This app can't see it; the person can say (decided 18 Nov 2026).
        switch facts.answers.saidSo[SaidSo.console] {
        case "cable": return Judged(catalogue.text(.askCable), catalogue.text(.consoleSaidCable), .good)
        case "wifi": return Judged(catalogue.text(.askWifi), catalogue.text(.consoleSaidWifi), .couldBeBetter)
        default: return Judged(catalogue.text(.linkConsoleTitle), catalogue.text(.linkConsoleDetail), .unknown)
        }

    case .macNetwork:
        let link = makeNetworkPicture(facts: facts, catalogue: catalogue, testedOn: testedOn).macToRouter
        let fix: ScreenText? = link.warning != nil ? .fixEthernetUSB3 : link.isPerfect ? nil : .fixMacNetwork
        return Judged(link.title, link.detail, link.isPerfect ? .good : .couldBeBetter, warning: link.warning, fix: fix.map(catalogue.text))

    case .headsetWifi:
        // A stream from the internet on a Vision Pro that's on Ethernet: its own
        // link isn't the slow part, and the network test, sent from this Mac,
        // measures this Mac's side, which that stream never touches. A stream
        // from the Mac does travel that way, so the test judges it as measured.
        if overInternet, facts.headsetOnEthernet(catalogue: catalogue) {
            return Judged(catalogue.text(.netHeadsetWired), catalogue.text(.linkEthernetGood), .good)
        }
        let picture = makeNetworkPicture(facts: facts, catalogue: catalogue, testedOn: testedOn).routerToHeadset
        // A stream from the internet that the Vision Pro measured itself, on
        // this Wi-Fi, came the same way, so its download judges the Wi-Fi.
        // Otherwise the network test from the Mac stands in.
        let worst: Double
        let shown: Double
        let words: (good: ScreenText, short: ScreenText)
        if overInternet, let own = facts.currentHeadsetInternet(catalogue: catalogue) {
            worst = own.downloadMbps
            shown = own.downloadMbps.rounded()
            words = (.linkWifiFromInternetGood, .linkWifiFromInternetShort)
        } else if let network = findings.network {
            worst = network.worstSecondMbps
            shown = worst
            words = (.linkWifiGood, .linkWifiShort)
        } else {
            // Not tested, or tested on a connection the Mac no longer uses.
            return Judged(picture.title, picture.detail, .unknown)
        }
        let enough = need ?? catalogue.thresholds.mbpsFor4K
        let fill = ["value": plainNumber(shown), "need": plainNumber(enough)]
        let speed = catalogue.text(worst >= enough ? words.good : words.short, fill: fill)
        // A cable beats Wi-Fi even when Wi-Fi is fast enough: none of its dropouts
        // and spikes. With a strap you can plug one in, so Wi-Fi is a compromise.
        // Without one it takes new gear, so judged by your own hardware, Wi-Fi
        // that's fast enough is the best you can do.
        let cable: String?
        if facts.headsetOnEthernet(catalogue: catalogue) {
            cable = nil
        } else if ownsStrap {
            cable = catalogue.text(.linkWifiCable)
        } else if !facts.answers.judgesByOwnHardware {
            cable = catalogue.text(.linkWifiCableNeedsStrap)
        } else {
            cable = nil
        }
        let detail = [speed, cable].compactMap { $0 }.joined(separator: " ")
        if worst < enough {
            // On Ethernet already, it's the cable's way to the router that's slow, not the Wi-Fi.
            let onEthernet = facts.headsetOnEthernet(catalogue: catalogue)
            let fix = onEthernet ? ScreenText.fixHeadsetEthernet : ownsStrap && cable != nil ? .fixHeadsetCable : .fixHeadsetWifi
            return Judged(picture.title, detail, .couldBeBetter, fix: catalogue.text(fix))
        }
        guard let cable else { return Judged(picture.title, detail, .good) }
        return Judged(picture.title, detail, .couldBeBetter, warning: cable, fix: ownsStrap ? catalogue.text(.fixHeadsetCable) : nil)

    case .headsetEthernet:
        let title = catalogue.text(.netHeadsetWired)
        guard ownsStrap else { return Judged(title, catalogue.text(.linkNeedsStrap), .needsBuying) }
        guard facts.headsetOnEthernet(catalogue: catalogue) else { return Judged(title, catalogue.text(.linkEthernetPlugIn), .needsBuying) }
        // Plugged in, the Vision Pro's own link isn't the slow part. The network
        // test, sent from this Mac, measures this Mac's side more than it, so
        // it doesn't judge the cable; the internet test judges the stream.
        return Judged(title, catalogue.text(.linkEthernetGood), .good)

    case .virtualDisplay:
        let showing = findings.virtualDisplayShowing
        return Judged(catalogue.text(.netVirtualDisplay), catalogue.text(showing ? .netVirtualDisplayOn : .netVirtualDisplayOff), showing ? .good : .couldBeBetter)

    case .hdmi:
        // Nothing can see the HDMI link itself, but a picture from the card in
        // the Vision Pro's viewer proves it works, HDCP and all.
        if facts.captureSignalOnHeadset(catalogue: catalogue) {
            return Judged(catalogue.text(.linkHDMITitle), catalogue.text(.linkHDMISeen), .good)
        }
        if ownsCard, facts.answers.saidSo[SaidSo.hdmi] == "ready" {
            return Judged(catalogue.text(.linkHDMITitle), catalogue.text(.linkHDMISaid), .good)
        }
        return Judged(catalogue.text(.linkHDMITitle), catalogue.text(ownsCard ? .linkHDMIOwned : .linkNeedsCard), ownsCard ? .unknown : .needsBuying)

    case .usbToMac:
        let title = catalogue.text(.linkUSBTitle)
        guard let card = facts.captureCardsOnMac(catalogue: catalogue).first else {
            return Judged(title, catalogue.text(ownsCard ? .linkUSBPlugIn : .linkNeedsCard), ownsCard ? .unknown : .needsBuying)
        }
        guard let speed = card.usbSpeedMbps else { return Judged(title, catalogue.text(.linkUSBUnknown), .unknown) }
        let fill = ["value": speedWords(speed), "need": speedWords(catalogue.thresholds.captureUsbMbpsFor4K60)]
        if speed >= catalogue.thresholds.captureUsbMbpsFor4K60 {
            return Judged(title, catalogue.text(.linkUSBFast, fill: fill), .good)
        }
        return speed >= catalogue.thresholds.captureUsbMbpsGood
            ? Judged(title, catalogue.text(.linkUSBSlow, fill: fill), .good)
            : Judged(title, catalogue.text(.linkUSBTooSlow, fill: fill), .couldBeBetter, fix: catalogue.text(.fixCaptureUSB))

    case .strapUSB:
        return Judged(catalogue.text(.linkStrapUSBTitle), catalogue.text(ownsStrap ? .linkStrapOwned : .linkNeedsStrap), ownsStrap ? .good : .needsBuying)

    case .strapCable:
        let title = catalogue.text(.linkStrapCableTitle)
        // Plugged in, the cable's own speed says how fast it is. USB 2 is a
        // warning on a green link, as in the setup status: Mac Virtual Display was
        // measured using far less than USB 2 carries.
        if ownsStrap, let link = facts.strapLink(catalogue: catalogue) {
            guard let speed = link.speedMbps else { return Judged(title, catalogue.text(.linkStrapOwned), .good) }
            let warning = facts.strapWarning(catalogue: catalogue)
            return Judged(title, catalogue.text(.linkStrapConnected, value: speedWords(speed)), .good, warning: warning?.text, fix: warning?.fix)
        }
        // Owned but not on this Mac: this way needs it plugged in here.
        if ownsStrap {
            return Judged(title, catalogue.text(.linkStrapNotPlugged), .couldBeBetter, fix: catalogue.text(.fixStrapPlugIn))
        }
        return Judged(title, catalogue.text(.linkNeedsStrap), .needsBuying)

    case .internet:
        // The Vision Pro's internet: measured in the Vision Pro, or until then,
        // from the Mac, through the same router and internet.
        let title = catalogue.text(.focusHeadsetInternet)
        guard let (internet, fromMac) = facts.visionProInternet(catalogue: catalogue), let need else {
            return Judged(title, catalogue.text(.linkInternetDetail, value: needWords), .unknown)
        }
        let words = catalogue.text(fromMac ? .linkInternetMeasured : .linkInternetMeasuredHere, fill: ["value": speedWords(Int(internet.downloadMbps.rounded())), "need": needWords])
        return Judged(title, words, internet.downloadMbps >= need ? .good : .couldBeBetter)
    }
}
