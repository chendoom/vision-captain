// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// The rule engine. A pure function of the facts and the catalogue: no I/O, no
// clock, nothing remembered. The rules live here and all the wording and limits
// live in the catalogue, so anyone can read why it said something.

public struct GuidanceNote: Sendable, Equatable, Identifiable {
    /// The stable id from the catalogue, such as `mac-on-6ghz`.
    public let id: String
    public let severity: NoteSeverity
    public let title: String
    public let explanation: String
    /// Secondary text. This is where numbers go.
    public let detail: String?
    /// Set when the note isn't confirmed, such as "Reported by other users, not tested yet".
    public let evidenceLabel: String?
}

public enum StepState: Sendable, Equatable {
    /// Nothing to check.
    case noCheck
    /// The check passed. Show a tick.
    case passed
    /// The check hasn't passed yet.
    case notYet
}

public struct StepAdvice: Sendable, Equatable {
    public let step: Route.Step
    /// Add this to `PersonAnswers.confirmedSteps` when the person ticks an `askPerson` step.
    public let key: String
    public let state: StepState
    /// What the automatic check found, in plain words. Nil for a step with no check.
    public let checkNote: String?
    /// Something the check found that could be better, such as a strap on a
    /// USB 2 cable. Shown as a yellow "!" under the note.
    public var checkWarning: String? = nil
}

public struct RouteAdvice: Sendable, Equatable, Identifiable {
    public let route: Route
    /// What's missing, in plain words. Empty when the route is ready.
    public let missing: [String]
    /// The same, as needs, so a screen can offer "I have one" beside each.
    public let missingNeeds: [Route.Need]
    /// Such as "Reported by other users, not tested yet".
    public let evidenceLabel: String
    public let steps: [StepAdvice]

    public var id: String { route.id }
}

public enum NextStepKind: Sendable, Equatable {
    /// Try something that costs nothing more. `NextStep.routeIDs` says what.
    case tryFree
    /// Buy this. `NextStep.purchase` says what and why.
    case buy
    case allSet
    /// Nothing is selected to play yet.
    case chooseWhatToPlay
    /// Asks if they own a console. See `NextStep.unconfirmed`.
    case confirmOwnership
}

public struct NextStep: Sendable, Equatable {
    public let kind: NextStepKind
    public let title: String
    public let explanation: String
    public let routeIDs: [String]
    public let purchase: Purchase?
    /// Consoles this step needs that the person hasn't said they own. Show "I have
    /// one" and "I don't have one" beside the step.
    public var unconfirmed: [Route.Need] = []
    /// Free routes that don't need that console, and the line that introduces them.
    public var alsoRouteIDs: [String] = []
    public var alsoExplanation: String?
}

public enum LadderStatus: String, Sendable, Equatable {
    case done, youAreHere, next, later
}

public struct LadderPosition: Sendable, Equatable, Identifiable {
    public let rung: LadderRung
    public let status: LadderStatus
    public let statusLabel: String
    public let evidenceLabel: String
    /// False for a rung behind the person that they skipped. Show no tick for it.
    public let wasTried: Bool

    public var id: String { rung.id }
}

public struct Guidance: Sendable, Equatable {
    /// Goes in the report.
    public let catalogueVersion: Int
    public let readyNow: [RouteAdvice]
    public let needsSomething: [RouteAdvice]
    public let notes: [GuidanceNote]
    public let nextStep: NextStep
    public let ladder: [LadderPosition]
}

/// Works out what this person can do and what to do next.
public func makeGuidance(facts: SetupFacts, catalogue: Catalogue) -> Guidance {
    let rules = GuidanceRules(facts: facts, catalogue: catalogue)
    let (ready, needsSomething) = rules.routeAdvice()
    let here = rules.ladderIndex()
    return Guidance(
        catalogueVersion: catalogue.catalogueVersion,
        readyNow: ready,
        needsSomething: needsSomething,
        notes: rules.notes(),
        nextStep: rules.nextStep(ladderIndex: here),
        ladder: rules.ladder(here: here)
    )
}

struct GuidanceRules {
    let facts: SetupFacts
    let catalogue: Catalogue
    /// The ladder to place the person on. Nil means PS5's.
    var ladderSource: [LadderRung]? = nil

    private var answers: PersonAnswers { facts.answers }
    private var thresholds: Thresholds { catalogue.thresholds }
    private var words: Wording { catalogue.wording }

    /// Wanted things, in the order the rules look at them.
    private var wanted: [PlayTarget] {
        PlayTarget.allCases.filter(answers.wants.contains)
    }

    // MARK: Routes

    private func isMet(_ need: Route.Need) -> Bool {
        switch need {
        // Owning a device is enough. Most routes never use this app's pairing.
        case .mac: facts.mac != nil || answers.ownsMac
        case .headset: facts.headset != nil || answers.ownsHeadset
        case .ps5: answers.ownsPS5
        case .xbox: answers.ownsXbox
        case .captureCard: facts.ownsCaptureCard(catalogue: catalogue)
        case .strapGen2: facts.meetsStrapNeed(catalogue: catalogue)
        }
    }

    private func isWanted(_ route: Route) -> Bool {
        route.sources.contains(where: answers.wants.contains)
    }

    /// A route with a Mac plugs its card into the Mac. A route with no Mac plugs it
    /// into the headset, so a card on the Mac doesn't tick that step.
    private func hasCard(for route: Route) -> Bool {
        let cards = route.needs.contains(.mac) ? facts.captureCardsOnMac(catalogue: catalogue) : facts.captureCardsOnHeadset(catalogue: catalogue)
        return !cards.isEmpty
    }

    private func stepState(_ check: Route.Check?, key: String, route: Route) -> StepState {
        let passed: Bool
        switch check {
        case nil: return .noCheck
        case .macVirtualDisplayActive: passed = facts.mac?.visionVirtualDisplayActive == true
        case .captureCardPresent: passed = hasCard(for: route)
        case .headsetPaired: passed = facts.mac != nil && facts.headset != nil
        case .askPerson: passed = answers.confirmedSteps.contains(key)
        case .strapConnected: passed = facts.strapLink(catalogue: catalogue) != nil
        case .virtualDisplayOverCable: passed = facts.strapLink(catalogue: catalogue) != nil && facts.mac?.virtualDisplayOverCable == true
        case .headsetOnEthernet: passed = facts.headsetOnEthernet(catalogue: catalogue)
        }
        return passed ? .passed : .notYet
    }

    private func checkNote(_ check: Route.Check?, state: StepState) -> String? {
        let notes = words.checkNotes
        switch (check, state) {
        case (.macVirtualDisplayActive, .passed): return notes.macDisplayPassed
        case (.macVirtualDisplayActive, .notYet): return facts.mac == nil ? notes.macDisplayNoMac : notes.macDisplayNotYet
        case (.captureCardPresent, .passed): return notes.cardPassed
        case (.captureCardPresent, .notYet): return notes.cardNotYet
        case (.headsetPaired, .passed): return notes.pairedPassed
        case (.headsetPaired, .notYet): return notes.pairedNotYet
        case (.strapConnected, .passed): return catalogue.text(.checkStrapConnected)
        case (.strapConnected, .notYet): return catalogue.text(.checkStrapNotYet)
        case (.virtualDisplayOverCable, .passed): return catalogue.text(.checkCablePassed)
        case (.virtualDisplayOverCable, .notYet):
            if facts.strapLink(catalogue: catalogue) == nil { return catalogue.text(.checkCableNoStrap) }
            if facts.strapMissingUSBLink(catalogue: catalogue) { return catalogue.text(.checkCableNoUSBLink) }
            if facts.mac?.visionVirtualDisplayActive == true, facts.mac?.virtualDisplayOverCable == false { return catalogue.text(.checkCableOnWifi) }
            return catalogue.text(.checkCableNotYet)
        case (.headsetOnEthernet, .passed): return catalogue.text(.checkEthernetPassed)
        case (.headsetOnEthernet, .notYet):
            // The strap has one port: still cabled to this Mac, it can't hold the adapter.
            return catalogue.text(facts.strapLink(catalogue: catalogue) != nil ? .checkEthernetStrapOnMac : .checkEthernetNotYet)
        default: return nil
        }
    }

    /// A strap on USB 2 works, but a faster cable could carry far more. A fast
    /// link without the USB link leaves Mac Virtual Display on Wi-Fi.
    private func checkWarning(_ check: Route.Check?) -> String? {
        guard check == .strapConnected || check == .virtualDisplayOverCable else { return nil }
        return facts.strapWarningWords(catalogue: catalogue)
    }

    private func advice(for route: Route) -> RouteAdvice {
        let missingNeeds = route.needs.filter { !isMet($0) }
        var missing = missingNeeds.map(words.label(for:))
        if route.kind == .planned {
            missing.append(words.notBuiltYet)
        }
        let steps = route.steps.enumerated().map { index, step in
            let key = route.stepKey(index)
            let state = stepState(step.check, key: key, route: route)
            return StepAdvice(step: step, key: key, state: state, checkNote: checkNote(step.check, state: state), checkWarning: checkWarning(step.check))
        }
        return RouteAdvice(
            route: route,
            missing: missing,
            missingNeeds: missingNeeds,
            evidenceLabel: route.evidenceNote ?? words.label(for: route.evidence),
            steps: steps
        )
    }

    func routeAdvice() -> (ready: [RouteAdvice], needsSomething: [RouteAdvice]) {
        var ready: [RouteAdvice] = []
        var needsSomething: [RouteAdvice] = []
        let routes = catalogue.routes.filter(isWanted).sorted { $0.level < $1.level }
        for route in routes {
            let entry = advice(for: route)
            // A planned route always has "isn't built yet" in `missing`, so it can never land in `ready`.
            if entry.missing.isEmpty {
                ready.append(entry)
            } else {
                needsSomething.append(entry)
            }
        }
        return (ready, needsSomething)
    }

    // MARK: Notes

    private func number(_ value: Double) -> String {
        if value.rounded() == value, let whole = Int(exactly: value) { return String(whole) }
        return String(format: "%.1f", value)
    }

    private func note(_ id: String, value: Double? = nil) -> GuidanceNote? {
        // A note missing from the catalogue has been retired, so it stays silent.
        guard let text = catalogue.note(id) else { return nil }
        let fill: (String) -> String = { line in
            guard let value else { return line }
            return line.replacingOccurrences(of: "{value}", with: number(value))
        }
        // With no number to show, a detail line that wants one is left out.
        let detail = text.detail.flatMap { value == nil && $0.contains("{value}") ? nil : fill($0) }
        return GuidanceNote(
            id: text.id,
            severity: text.severity,
            title: fill(text.title),
            explanation: fill(text.explanation),
            detail: detail,
            evidenceLabel: text.evidence.map(words.label(for:))
        )
    }

    private func macNetworkNotes() -> [GuidanceNote?] {
        guard let mac = facts.mac else { return [] }
        if mac.isOnEthernet { return [note("mac-on-ethernet")] }
        guard let wifi = mac.wifi else { return [] }
        let rate = wifi.rateMbps.map(Double.init)
        switch wifi.band {
        case .ghz6: return [note("mac-on-6ghz", value: rate)]
        case .ghz5: return [note("mac-on-5ghz", value: rate)]
        case .ghz2_4: return [note("mac-on-2ghz", value: rate)]
        case .unknown: return []
        }
    }

    private func headsetNotes() -> [GuidanceNote?] {
        guard let headset = facts.headset else { return [] }
        var found: [GuidanceNote?] = []
        switch headset.model {
        case .m2: found.append(note("headset-m2"))
        case .m5 where facts.testResults.smoothness == nil: found.append(note("headset-m5"))
        case .m5: break
        case .simulator: found.append(note("headset-simulator"))
        case .unknown: found.append(note("headset-unknown"))
        }
        // A saved copy can't say how the headset is doing now.
        guard headset.isFromEarlier != true else { return found }
        if headset.thermalState == .serious || headset.thermalState == .critical {
            found.append(note("thermal-hot"))
        }
        let measuredRate = headset.measuredDisplayRateHz ?? facts.testResults.smoothness?.measuredRateBeforeHz
        if let measuredRate, abs(measuredRate - thresholds.forcedDisplayRateHz) <= thresholds.displayRateToleranceHz {
            found.append(note("display-100hz", value: measuredRate))
        }
        return found
    }

    private func runMeetsFrameTime(_ run: EncodeRun) -> Bool {
        run.p95Ms <= thresholds.frameTimeMs && run.framesDropped <= thresholds.encodeDroppedFramesAllowed
    }

    private func failed4K(_ runs: [EncodeRun]?) -> Bool {
        guard let run = runs?.first(where: { $0.height >= 2160 }) else { return false }
        return !runMeetsFrameTime(run)
    }

    /// One bad pass can be a passing background task, so this takes two in a row.
    /// It says nothing when 1080p failed too, because then the likelier cause is
    /// something else keeping the Mac busy.
    private var encodeFailedTwice: Bool {
        let encode = facts.testResults.encode
        guard failed4K(encode?.runs), failed4K(encode?.previousRuns) else { return false }
        return encode?.runs.first { $0.height == 1080 }.map(runMeetsFrameTime) ?? true
    }

    private func encodeNotes() -> [GuidanceNote?] {
        guard let runs = facts.testResults.encode?.runs else { return [] }
        var found: [GuidanceNote?] = []
        if let run = runs.first(where: { $0.height == 1080 }), !runMeetsFrameTime(run) {
            // 1440p is no help to a Mac that can't manage 1080p.
            found.append(note("encode-failing-1080", value: run.p95Ms))
        } else if let run = runs.first(where: { $0.height >= 2160 }) {
            found.append(note(runMeetsFrameTime(run) ? "encode-good" : "encode-failing", value: run.p95Ms))
        }
        return found
    }

    private func networkNotes() -> [GuidanceNote?] {
        guard let result = facts.testResults.network else { return [] }
        // Always the worst second, never the average.
        let worst = result.worstSecondMbps
        if worst >= thresholds.mbpsFor4K { return [note("network-4k", value: worst)] }
        if worst >= thresholds.mbpsFor1080p { return [note("network-1080p", value: worst)] }
        return [note(facts.mac?.isOnEthernet == true ? "network-too-slow-wired" : "network-too-slow", value: worst)]
    }

    private func captureNotes() -> [GuidanceNote?] {
        var found: [GuidanceNote?] = []
        for device in facts.detectedCaptureCards(catalogue: catalogue) {
            if let speed = device.usbSpeedMbps, speed < thresholds.captureUsbMbpsGood {
                found.append(note("capture-slow-usb", value: Double(speed)))
            }
            guard let card = catalogue.knownCard(for: device) else { continue }
            found += card.quirks.enumerated().map { index, quirk in
                GuidanceNote(
                    id: "capture-card-\(card.id)-\(index)",
                    severity: .info,
                    title: card.name,
                    explanation: quirk,
                    detail: nil,
                    evidenceLabel: words.label(for: card.evidence)
                )
            }
        }
        return found
    }

    private func sharpnessNotes() -> [GuidanceNote?] {
        guard let result = facts.testResults.sharpness else { return [] }
        if result.lowestSameAs4K == .p2160 { return [note("sharpness-4k-better")] }
        return [note("sharpness-lower-same", value: Double(result.lowestSameAs4K.rawValue))]
    }

    private func smoothnessNotes() -> [GuidanceNote?] {
        guard facts.headset?.model == .m5, let result = facts.testResults.smoothness else { return [] }
        return [note(result.reached120Hz ? "smoothness-120-worked" : "smoothness-120-not-worked", value: result.measuredRateAfterHz)]
    }

    func notes() -> [GuidanceNote] {
        let groups = [macNetworkNotes(), headsetNotes(), encodeNotes(), networkNotes(), captureNotes(), sharpnessNotes(), smoothnessNotes()]
        return groups.flatMap { $0 }.compactMap { $0 }
    }

    // MARK: Trying and buying

    /// Needs that money can meet, such as a capture card.
    private var purchasableNeeds: Set<Route.Need> {
        Set(catalogue.purchases.flatMap(\.provides))
    }

    /// Costs this person no more hardware: anything it needs to buy, they already
    /// own. That says nothing about what another app costs. See `Route.cost`.
    private func isFreeForThisPerson(_ route: Route) -> Bool {
        route.kind != .planned && route.needs.allSatisfy { !purchasableNeeds.contains($0) || isMet($0) }
    }

    /// False while a route needs a console the person hasn't said they own.
    private func hasItsConsole(_ route: Route) -> Bool {
        route.needs.allSatisfy { !$0.isConsole || isMet($0) }
    }

    private func wasTried(_ routeID: String) -> Bool {
        answers.pathTrials[routeID]?.tried == true
    }

    private func wasGoodEnough(_ routeID: String) -> Bool {
        let trial = answers.pathTrials[routeID]
        return trial?.tried == true && trial?.goodEnough == true
    }

    private func isSatisfied(_ target: PlayTarget) -> Bool {
        catalogue.routes.contains { $0.sources.contains(target) && wasGoodEnough($0.id) }
    }

    private func purchaseApplies(_ purchase: Purchase) -> Bool {
        switch purchase.when {
        case .always:
            true
        case .encodeTestFailed:
            // Only if something they want really depends on this Mac's encoder.
            encodeFailedTwice && purchase.helpsRoutes.compactMap(catalogue.route).contains { $0.kind != .planned && isWanted($0) }
        }
    }

    // MARK: Ladder

    private func routes(of rung: LadderRung) -> [Route] {
        rung.routes.compactMap(catalogue.route)
    }

    /// Rungs that have at least one route this build can read.
    private var rungs: [LadderRung] {
        (ladderSource ?? catalogue.ladder).filter { !routes(of: $0).isEmpty }
    }

    /// Where the capture card is plugged in says which capture way is set up:
    /// on the Mac for a way through the Mac, on the strap for one straight into
    /// the Vision Pro (decided 18 Nov 2026).
    private func hasItsCardPluggedIn(_ route: Route) -> Bool {
        guard route.needs.contains(.captureCard), route.kind != .planned else { return false }
        return route.needs.contains(.mac)
            ? !facts.captureCardsOnMac(catalogue: catalogue).isEmpty
            : !facts.captureCardsOnHeadset(catalogue: catalogue).isEmpty
    }

    private func needsPurchase(_ rung: LadderRung) -> Bool {
        routes(of: rung).contains { $0.needs.contains(where: purchasableNeeds.contains) }
    }

    private func isBuilt(_ rung: LadderRung) -> Bool {
        routes(of: rung).contains { $0.kind != .planned }
    }

    /// True when every built route on the rung has been tried and none was good enough.
    private func isExhausted(_ rung: LadderRung) -> Bool {
        routes(of: rung).filter { $0.kind != .planned }.allSatisfy { wasTried($0.id) && !wasGoodEnough($0.id) }
    }

    /// Where the person stands. Owning the hardware for a rung puts them there,
    /// lowest rung first, so the route with sound comes before the direct one. So
    /// does finding a path good enough. Otherwise they're on the best free path,
    /// tried or not: a free path below it is a step down, never the next step
    /// up (decided 25 Nov 2026).
    func ladderIndex() -> Int? {
        let rungs = rungs
        guard !rungs.isEmpty else { return nil }
        let ownedRungs = rungs.indices.filter { index in
            isBuilt(rungs[index]) && needsPurchase(rungs[index]) && routes(of: rungs[index]).contains(where: isFreeForThisPerson)
        }
        let owned = ownedRungs.first { !isExhausted(rungs[$0]) } ?? ownedRungs.last
        let goodEnough = rungs.lastIndex { rung in routes(of: rung).contains { wasGoodEnough($0.id) } }
        let pluggedIn = rungs.lastIndex { rung in isBuilt(rung) && routes(of: rung).contains(where: hasItsCardPluggedIn) }
        if let settled = [owned, goodEnough, pluggedIn].compactMap({ $0 }).max() {
            return settled
        }
        let free = rungs.indices.filter { !needsPurchase(rungs[$0]) && isBuilt(rungs[$0]) }
        return free.last ?? 0
    }

    func ladder(here: Int?) -> [LadderPosition] {
        let rungs = rungs
        guard let here else { return [] }
        let finished = rungs.contains { rung in routes(of: rung).contains { wasGoodEnough($0.id) } }
        return rungs.enumerated().map { index, rung in
            let status: LadderStatus
            let label: String
            let tried = routes(of: rung).contains { wasTried($0.id) }
            if index < here {
                (status, label) = (.done, tried ? words.ladderStatus.done : words.ladderStatus.notTried)
            } else if index == here {
                (status, label) = (.youAreHere, words.ladderStatus.youAreHere)
            } else if index == here + 1, !finished {
                (status, label) = (.next, words.ladderStatus.next)
            } else {
                (status, label) = (.later, words.ladderStatus.later)
            }
            return LadderPosition(rung: rung, status: status, statusLabel: label, evidenceLabel: words.label(for: rung.evidence), wasTried: tried)
        }
    }

    // MARK: Next step

    /// Routes to try for one thing they want, best first. Paths that cost nothing
    /// come before any path that took buying something, even if they own that
    /// hardware, because a free path may be good enough. The free paths go best
    /// first, since trying the best one costs nothing. The rest keep ladder order,
    /// which puts the route with sound before the one without.
    private func tryList(for target: PlayTarget) -> [Route] {
        var ordered: [Route] = []
        if target == .ps5 {
            let rungs = rungs
            ordered += rungs.filter { !needsPurchase($0) }.reversed().flatMap(routes(of:))
            ordered += rungs.filter(needsPurchase).flatMap(routes(of:))
        }
        ordered += catalogue.routes.filter { $0.sources.contains(target) }.sorted { $0.level < $1.level }
        var seen = Set<String>()
        return ordered.filter { route in
            seen.insert(route.id).inserted && route.sources.contains(target) && isFreeForThisPerson(route) && !wasTried(route.id)
        }
    }

    func nextStep(ladderIndex here: Int?) -> NextStep {
        let text = words.nextStep
        guard !wanted.isEmpty else {
            return NextStep(kind: .chooseWhatToPlay, title: text.chooseTitle, explanation: text.chooseExplanation, routeIDs: [], purchase: nil)
        }
        let open = wanted.filter { !isSatisfied($0) }

        // Someone new hasn't said what they own. The first suggestion stands, with
        // a way to say they have no PS5 and something they can do without one.
        if open.contains(.ps5), isAtTheFreeStart(ladderIndex: here) {
            let candidates = tryList(for: .ps5)
            if !candidates.isEmpty {
                var step = NextStep(kind: .tryFree, title: text.tryFirstTitle, explanation: text.tryFirstExplanation, routeIDs: candidates.map(\.id), purchase: nil)
                if !answers.ownsPS5 {
                    step.unconfirmed = [.ps5]
                    step.alsoRouteIDs = open.filter { $0 != .ps5 }.compactMap { tryList(for: $0).first(where: hasItsConsole)?.id }
                    if !step.alsoRouteIDs.isEmpty { step.alsoExplanation = text.alsoTry }
                }
                return step
            }
        }

        // A free thing to try comes first.
        for target in open {
            guard let first = tryList(for: target).first(where: hasItsConsole) else { continue }
            return NextStep(
                kind: .tryFree,
                title: text.tryRouteTitle.replacingOccurrences(of: "{value}", with: first.title),
                explanation: text.tryRouteExplanation.replacingOccurrences(of: "{value}", with: first.cost),
                routeIDs: [first.id],
                purchase: nil
            )
        }

        // Asking costs nothing, so it comes before anything to buy.
        if let target = open.first(where: { $0.console.map { !isMet($0) } ?? false }), let console = target.console {
            let name = words.label(for: target)
            var step = NextStep(
                kind: .confirmOwnership,
                title: text.askOwnTitle.replacingOccurrences(of: "{value}", with: name),
                explanation: text.askOwnExplanation.replacingOccurrences(of: "{value}", with: name),
                routeIDs: [],
                purchase: nil
            )
            step.unconfirmed = [console]
            return step
        }

        // Then the next purchase that would open something they still want.
        let stillNeeded = Set(catalogue.routes.filter { route in
            route.sources.contains(where: open.contains) && hasItsConsole(route)
        }.flatMap(\.needs))
        for purchase in catalogue.purchases where purchaseApplies(purchase) {
            let owned = !purchase.provides.isEmpty && purchase.provides.allSatisfy(isMet)
            let useful = purchase.provides.isEmpty || purchase.provides.contains(where: stillNeeded.contains)
            guard !owned, useful, !open.isEmpty else { continue }
            return NextStep(
                kind: .buy,
                title: text.buyTitle.replacingOccurrences(of: "{value}", with: purchase.title),
                explanation: purchase.reason,
                routeIDs: [],
                purchase: purchase
            )
        }

        return NextStep(kind: .allSet, title: text.allSetTitle, explanation: text.allSetExplanation, routeIDs: [], purchase: nil)
    }

    /// True while nothing on the PS5 ladder has been tried and no hardware has
    /// moved the person past the free paths. Without a PS5, it ends once they've
    /// tried anything at all, because that shows they've moved past the first step.
    private func isAtTheFreeStart(ladderIndex here: Int?) -> Bool {
        guard let here else { return false }
        let rungs = rungs
        guard !needsPurchase(rungs[here]) else { return false }
        guard !rungs.contains(where: { rung in routes(of: rung).contains { wasTried($0.id) } }) else { return false }
        return answers.ownsPS5 || !answers.pathTrials.values.contains(where: \.tried)
    }
}
