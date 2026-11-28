// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import VisionHDMICore

extension AppModel {
    // MARK: History

    /// Each connection's latest network result, from before they were kept by
    /// connection: the current one on the connection it was measured on, and
    /// each earlier run by how this Mac was connected then and whether the
    /// Vision Pro was on Ethernet (Wi-Fi in runs saved before that was kept). A
    /// run over the strap's cable measured the cable, not the network, so it's
    /// left out.
    static func resultsByConnection(_ history: TestHistory, current: NetworkTestResult?, on connection: NetworkResultConnection?, strap: StrapTable) -> [String: NetworkTestResult]? {
        var byKey: [String: NetworkTestResult] = [:]
        if let current, let connection, connection.measuredOn == current.measuredOn {
            byKey[connection.macKey] = current
        }
        for run in history.runs(of: .network) {
            guard let result = run.results.network, run.measuredOn != connection?.measuredOn else { continue }
            if let interface = run.setup.testInterface, strap.isCableInterface(interface) { continue }
            let key: String
            if let ethernet = run.setup.ethernet, (ethernet.linkSpeedMbps ?? 0) > 0 {
                key = "ethernet-\(ethernet.linkSpeedMbps ?? 0)"
            } else if let wifi = run.setup.wifi {
                key = "wifi-\(wifi.band.rawValue)"
            } else {
                continue
            }
            let full = run.setup.headsetOnEthernet == true ? "\(key)+headset-ethernet" : key
            if byKey[full] == nil { byKey[full] = result }
        }
        return byKey.isEmpty ? nil : byKey
    }

    /// A new result is kept with the setup it ran on. Results that arrive long
    /// after they were measured, such as old ones from the headset, aren't.
    func recordHistory() {
        guard testHistory.record(testResults, facts: facts, catalogue: store.catalogue) else { return }
        save()
    }

    // MARK: What changed

    /// Compares what the one screen shows with the last time, a moment after
    /// things settle, because one plug-in or one test changes several facts.
    func scheduleChangeLog() {
        changeLogTask?.cancel()
        changeLogTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.updateChangeLog()
        }
    }

    private func updateChangeLog() {
        // Until this Mac has been read, nothing can be compared.
        guard mac != nil else { return }
        let snapshot = makeSnapshot(facts: facts, findings: findings, catalogue: store.catalogue, testedOn: networkTestedOn)
        if changeLog.update(with: snapshot, date: Date(), catalogue: store.catalogue) { save() }
    }

    // MARK: Answers

    func answersChanged(from old: PersonAnswers) {
        guard answers != old, !isUpdatingAnswers else { return }
        isUpdatingAnswers = true
        answers.changedOn = Date()
        isUpdatingAnswers = false
        save()
        shareFacts()
        scheduleChangeLog()
    }

    /// The person answers once, on either device, and the newest answers win.
    func adoptAnswers(from peer: PersonAnswers, fromOlderApp: Bool) {
        let newest = answers.newest(peer, fromOlderApp: fromOlderApp)
        guard newest != answers else { return }
        isUpdatingAnswers = true
        answers = newest
        isUpdatingAnswers = false
        save()
        shareFacts()
    }

    // MARK: Sharing and saving

    /// What the headset gets. See `MacFacts.sharedWithHeadset`.
    var sharedFacts: SetupFacts {
        var shared = mac?.sharedWithHeadset(catalogue: store.catalogue)
        shared?.syncAtMac = syncAtMac
        shared?.soundStats = soundStats
        shared?.captureSoundFormat = soundRelay.captureFormat
        shared?.desktopLinkUp = desktopLinkUp
        shared?.soundNeedsMicrophone = soundNeedsMicrophone ? true : nil
        return SetupFacts(mac: shared, headset: nil, answers: answers, testResults: testResults, screen: screenState)
    }

    func shareFacts() {
        let shared = sharedFacts
        guard let link, shared != lastSharedFacts else { return }
        lastSharedFacts = shared
        Task { await link.updateFacts(shared) }
    }

    func save() {
        var state = SavedState()
        state.hasFinishedSetup = hasFinishedSetup
        state.changeLog = changeLog
        state.answers = answers
        state.testResults = testResults
        state.lastHeadset = lastHeadset
        state.networkResultConnection = networkResultConnection
        state.testHistory = testHistory
        state.screen = screenState
        state.lastPlatform = screenState.platform?.rawValue
        state.knownControllers = rememberedControllers.isEmpty ? nil : rememberedControllers
        stateFile?.save(state)
    }
}
