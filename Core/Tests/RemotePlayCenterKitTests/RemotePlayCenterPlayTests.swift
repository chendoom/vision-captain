// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import Testing
import VisionHDMICore
@testable import RemotePlayCenterKit
@testable import RemotePlayKit

/// Starting, playing, stopping and ending a game, with a stand-in for the
/// PS5 core. The words expected are the catalogue's own, by their keys.
/// Run under Thread Sanitizer as well: `swift test --sanitize=thread --filter RemotePlayCenter`.
@MainActor
@Suite struct RemotePlayCenterPlayTests {
    private var words: Catalogue { .builtIn }

    // MARK: At home and away

    @Test func aConsoleThatAnswersIsPlayedAtHome() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        center.play(Rig.ps5) { _ in true }
        // What the screen shows at once.
        #expect(center.state == .connecting)
        #expect(center.step == .findingConsole)
        #expect(center.playingConsole == Rig.ps5)
        #expect(center.isBusy)
        #expect(center.playIsOnItsWay)
        #expect(center.ending == nil)
        #expect(center.message == nil)

        try await until("the core is asked to start") { rig.core.startGate.isWaitedOn }
        #expect(rig.core.starts.count == 1)
        #expect(rig.core.starts.first?.consoleID == Rig.ps5.id)
        #expect(rig.core.starts.first?.request.overInternet == false)
        // It answered already, so nothing was waited for.
        #expect(rig.sleeper.count(.milliseconds(200)) == 0)
        #expect(rig.logged.has("Living room PS5 answered on this network"))

        let session = FakeSession(journal: rig.journal)
        rig.core.startGate.open(.success(session))
        try await until("the game has its session") { center.session === session && !center.isBusy }
        // The session is given the volume and the sound's reserve, then the controller, then it is watched.
        #expect(session.calls == ["setVolume(1.0)", "setSoundReserve(60)"])
        #expect(rig.journal.all.suffix(4) == ["session.setVolume(1.0)", "session.setSoundReserve(60)", "controller.start", "network.watch"])
        #expect(!center.playIsOnItsWay)
        #expect(center.playingConsole == Rig.ps5)
    }

    @Test func aRestingConsoleIsShownAsWaking() async throws {
        let rig = Rig()
        var resting = Rig.ps5
        resting.presence = .resting
        try await rig.open(answering: [resting])
        rig.center.play(resting) { _ in true }
        #expect(rig.center.step == .wakingConsole)
    }

    @Test func aConsoleThatDoesNotAnswerIsPlayedThroughPlayStationNetworkWhenSignedIn() async throws {
        let rig = Rig(signedIn: true)
        try await rig.open(answering: [], known: [Rig.ps5])
        let center = rig.center!
        #expect(center.isSignedIn)
        #expect(center.away == [Rig.ps5])
        #expect(!center.isNearby(Rig.ps5))

        center.play(Rig.ps5) { _ in true }
        try await until("the core is asked to start") { rig.core.startGate.isWaitedOn }
        // It was given its three seconds to answer first: fifteen waits of 200 ms.
        #expect(rig.sleeper.count(.milliseconds(200)) == 15)
        #expect(rig.core.starts.first?.request.overInternet == true)
        #expect(rig.logged.has("Living room PS5 didn't answer on this network: going through PlayStation Network"))
        #expect(center.ending == nil)
    }

    @Test func aConsoleThatAnswersWhileWaitedForIsPlayedAtHome() async throws {
        let rig = Rig(signedIn: true)
        try await rig.open(answering: [], known: [Rig.ps5])
        rig.sleeper.hold(.milliseconds(200))
        rig.center.play(Rig.ps5) { _ in true }
        try await until("the start waits for the console") { rig.sleeper.waiting(.milliseconds(200)) == 1 }
        rig.core.show([Rig.ps5])
        try await until("the search sees it") { rig.center.isNearby(Rig.ps5) }
        rig.sleeper.letPass(.milliseconds(200))
        try await until("the core is asked to start") { rig.core.startGate.isWaitedOn }
        #expect(rig.sleeper.count(.milliseconds(200)) == 1)
        #expect(rig.core.starts.first?.request.overInternet == false)
    }

    @Test func aConsoleThatDoesNotAnswerWithNobodySignedInSaysToSignIn() async throws {
        let rig = Rig(signedIn: false)
        try await rig.open(answering: [], known: [Rig.ps5])
        let center = rig.center!
        center.play(Rig.ps5) { _ in true }
        try await until("the start gives up") { !center.isBusy }
        #expect(center.ending == words.text(.rpEndNotAnswering, value: "Living room PS5"))
        #expect(center.ending == "Living room PS5 isn't answering on this network. To play away from home, sign in to PlayStation first.")
        #expect(rig.core.starts.isEmpty)
        #expect(rig.isIdle)
        #expect(!center.playIsOnItsWay)
    }

    @Test func playDoesNothingWithNobodyToPlayOrWhileSomethingIsUnderWay() async throws {
        let nobody = Rig(player: nil)
        try await nobody.open()
        nobody.center.play(Rig.ps5) { _ in true }
        #expect(nobody.center.playingConsole == nil)
        #expect(!nobody.center.isBusy)

        let rig = Rig()
        try await rig.open(answering: [Rig.ps5, Rig.other])
        let session = try await rig.play()
        // A second game while one plays.
        rig.center.play(Rig.other) { _ in true }
        await settle()
        #expect(rig.core.starts.count == 1)
        #expect(rig.center.playingConsole == Rig.ps5)
        #expect(rig.center.session === session)
    }

    // MARK: A start that fails

    @Test(arguments: [
        RemotePlayStartError.notPaired, .unreachable, .remotePlayDisabled, .busy, .failed, .coreClosed, .unknownPlayer,
        .unknownConsole, .invalidRequest,
    ])
    func aStartThatFailsSaysWhy(_ error: RemotePlayStartError) async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        rig.core.startGate.open(.failure(error))
        center.play(Rig.ps5) { _ in true }
        try await until("the start has failed") { !center.isBusy }
        let expected =
            switch error {
            case .notPaired: words.text(.rpStartNotPaired, value: "Living room PS5")
            case .unreachable: words.text(.rpStartNoAnswer, value: "Living room PS5")
            case .remotePlayDisabled: words.text(.rpTurnOnRemotePlay)
            case .busy: words.text(.rpStartBusy)
            default: words.text(.rpStartFailed, value: error.rawValue)
            }
        #expect(!expected.isEmpty)
        #expect(center.ending == expected)
        #expect(rig.isIdle)
        #expect(!center.playIsOnItsWay)
        #expect(rig.logged.has("start: \(error.rawValue)"))
        #expect(!rig.journal.has("controller.start"))
        // Play can be pressed again, and the old words go.
        center.play(Rig.ps5) { _ in true }
        #expect(center.ending == nil)
        #expect(center.isBusy)
    }

    // MARK: Stopping while it starts

    /// The fault of 26 Nov 2026: a stop while the console was waking or
    /// connecting had no session to tell, and the game then played with no viewer.
    @Test func aStopWhileStartingEndsTheSessionThatThenStarts() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        let sink = rig.playWatchingTheSink()
        try await until("the core is asked to start") { rig.core.startGate.isWaitedOn }

        center.stop()
        // Nothing to tell yet: it is still starting.
        #expect(center.isBusy)
        #expect(center.session == nil)

        let session = FakeSession(journal: rig.journal)
        rig.core.startGate.open(.success(session))
        try await until("the session that started is closed") { session.calls.contains("close") && !center.isBusy }
        // Closed before anything used it.
        #expect(session.calls == ["close"])
        #expect(!rig.journal.has("controller.start"))
        #expect(!rig.journal.has("network.watch"))
        #expect(rig.isIdle)
        #expect(center.ending == nil)
        #expect(rig.logged.has("stopped while starting: closing the session that started"))
        try await until("the picture sink is let go") { sink.isLetGo }

        // The stop is not remembered against the next game.
        let next = try await rig.play()
        #expect(center.session === next)
    }

    @Test func aStopWhileWaitingForTheConsoleToAnswerNeverAsksTheCore() async throws {
        let rig = Rig(signedIn: true)
        try await rig.open(answering: [], known: [Rig.ps5])
        rig.sleeper.hold(.milliseconds(200))
        let sink = rig.playWatchingTheSink()
        try await until("the start waits for the console") { rig.sleeper.waiting(.milliseconds(200)) == 1 }
        rig.center.stop()
        rig.sleeper.letPass(.milliseconds(200))
        try await until("the start gives up") { !rig.center.isBusy }
        await settle()
        #expect(rig.core.starts.isEmpty)
        #expect(rig.isIdle)
        #expect(rig.logged.has("Living room PS5: stopped before it started"))
        try await until("the picture sink is let go") { sink.isLetGo }
    }

    // MARK: While playing

    @Test func whatTheSessionSaysIsShown() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        let session = try await rig.play()

        session.emit(.connecting(.openingControl))
        try await until("the step is shown") { center.step == .openingControl }
        session.emit(.state(.playing))
        try await until("playing is shown") { center.state == .playing }
        session.emit(.pictureBlocked(true))
        try await until("the withheld picture is shown") { center.pictureBlocked }
        session.emit(.connectionWaiting(true))
        try await until("the wait is shown") { center.connectionWaiting }
        session.emit(.pictureBlocked(false))
        session.emit(.connectionWaiting(false))
        try await until("both have gone") { !center.pictureBlocked && !center.connectionWaiting }
        #expect(rig.logged.has("state: playing"))
    }

    @Test func theLoginPasscodeIsAskedForAndSent() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        let session = try await rig.play()

        session.emit(.loginPasscodeNeeded(wrongBefore: false))
        try await until("the passcode is asked for") { center.needsPasscode }
        #expect(center.message == words.text(.rpPasscodeAsk))

        // One the console won't take, such as three digits: still asked for.
        session.answers.withLock { $0.takesPasscode = false }
        center.sendPasscode("123")
        #expect(center.needsPasscode)
        #expect(center.message == words.text(.rpPasscodeAsk))

        session.answers.withLock { $0.takesPasscode = true }
        center.sendPasscode("1234")
        #expect(!center.needsPasscode)
        #expect(center.message == nil)
        #expect(session.calls.suffix(2) == ["sendLoginPasscode(123)", "sendLoginPasscode(1234)"])

        // The console says it was wrong.
        session.emit(.loginPasscodeNeeded(wrongBefore: true))
        try await until("the passcode is asked for again") { center.needsPasscode }
        #expect(center.message == words.text(.rpPasscodeWrong))
        #expect(words.text(.rpPasscodeWrong) != words.text(.rpPasscodeAsk))

        // The game ending takes the question away.
        session.end()
        try await until("the game has gone") { rig.isIdle }
        #expect(center.message == nil)
    }

    @Test func theConsolesKeyboardIsShownTypedAndFinished() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        let session = try await rig.play()

        session.emit(.keyboard(text: ""))
        try await until("the keyboard opens") { center.keyboardText == "" }
        session.emit(.keyboard(text: "hel"))
        try await until("its text is shown") { center.keyboardText == "hel" }
        center.typeKeyboard("hello")
        center.finishKeyboard(accept: true)
        center.finishKeyboard(accept: false)
        #expect(session.calls.suffix(3) == ["typeKeyboard(hello)", "finishKeyboard(true)", "finishKeyboard(false)"])
        session.emit(.keyboard(text: nil))
        try await until("the keyboard closes") { center.keyboardText == nil }
    }

    @Test func theMicrophoneIsOnOnlyWhenTheSessionOpenedIt() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        // No game: nothing to open it to.
        center.setMicrophone(true)
        #expect(!center.microphoneOn)

        let session = try await rig.play()
        center.setMicrophone(true)
        #expect(center.microphoneOn)
        center.setMicrophone(false)
        #expect(!center.microphoneOn)
        session.answers.withLock { $0.opensMicrophone = false }
        center.setMicrophone(true)
        #expect(!center.microphoneOn)
        #expect(session.calls.suffix(3) == ["setMicrophone(true)", "setMicrophone(false)", "setMicrophone(true)"])
    }

    @Test func homeAndAFreshFrameGoToTheSession() async throws {
        let rig = Rig()
        try await rig.open()
        let session = try await rig.play()
        rig.center.goHome()
        rig.center.requestKeyframe()
        #expect(session.calls.suffix(2) == ["goHome", "requestKeyframe"])
    }

    @Test func settingsChangedWhilePlayingReachTheSessionAndAreKept() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        let session = try await rig.play()
        var leads: [Double] = []
        center.applyPictureLead = { leads.append($0) }

        center.settings.volume = 0.5
        #expect(session.calls.last == "setVolume(0.5)")
        center.settings.steadierOnWiFi = true
        #expect(session.calls.suffix(2) == ["setSoundReserve(150)", "setVolume(0.5)"])
        #expect(leads == [0.130])
        center.settings.audio3D = true
        #expect(session.calls.suffix(2) == ["setVolume(0.5)", "setAudio3D(true)"])
        center.settings.controllerFeedback = false
        center.settings.controllerMotion = true
        #expect(!rig.controller.feedbackOn)
        #expect(rig.controller.sendsMotion)

        // Setting the same again does nothing.
        let before = session.calls.count
        center.settings.volume = 0.5
        #expect(session.calls.count == before)

        // Kept: a new run of the app starts with them.
        let again = rig.makeCenter()
        #expect(again.settings == center.settings)
        #expect(again.settings.volume == 0.5)
    }

    @Test func troubleWhilePlayingIsWarnedOfAfterTheStreamHasSettled() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        let session = try await rig.play()
        session.answers.withLock { $0.statistics = Self.statistics(lost: 0.05) }
        session.emit(.state(.playing))
        try await until("playing is shown") { center.state == .playing }

        // The first readings are of the stream starting, not of trouble.
        for _ in 0..<6 { try await rig.beat() }
        #expect(center.statistics?.packetLoss == 0.05)
        #expect(center.liveWarnings.isEmpty)
        for _ in 0..<2 { try await rig.beat() }
        #expect(center.liveWarnings.map(\.id) == ["stream.loss"])
        #expect(center.psButton == .deferred)
        #expect(rig.logged.has("PS button setting: the test's"))

        // The core says the game has ended, then gives its ending.
        session.emit(.state(.ended))
        session.end()
        try await until("the game has gone") { rig.isIdle }
        await settle()
        #expect(center.liveWarnings.isEmpty)
    }

    /// When the session ends while the centre still shows it playing, the
    /// measuring's last beat must not put back a warning that was just cleared.
    @Test func noWarningComesBackAfterTheGameEndedWhilePlaying() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        let session = try await rig.play()
        session.answers.withLock { $0.statistics = Self.statistics(lost: 0.05) }
        session.emit(.state(.playing))
        try await until("playing is shown") { center.state == .playing }
        for _ in 0..<9 { try await rig.beat() }
        #expect(center.liveWarnings.map(\.id) == ["stream.loss"])

        session.end()
        try await until("the game has gone") { rig.isIdle }
        await settle()
        #expect(center.liveWarnings.isEmpty)
    }

    private static func statistics(lost: Double) -> RemotePlayStatistics {
        RemotePlayStatistics(
            megabitsPerSecond: 12, packetLoss: lost, roundTripMilliseconds: 20, framesReceived: 600, framesLost: 30,
            jitterMilliseconds: 1, framesRepaired: 0, consoleWidth: 1920, consoleHeight: 1080, controllerPending: 0)
    }

    // MARK: How a game ends

    @Test func aGameThatEndsByItselfIsClosedInOrderAndSaysTheConnectionEnded() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        let sink = rig.playWatchingTheSink()
        let session = FakeSession(journal: rig.journal)
        rig.core.startGate.open(.success(session))
        try await until("the game has its session") { center.session === session }
        session.emit(.state(.playing))
        try await until("playing is shown") { center.state == .playing }

        session.end(cause: 4)
        try await until("the game has gone") { rig.isIdle }
        #expect(center.ending == words.text(.rpEndConnection))
        #expect(center.message == nil)
        // The controller stops and empties before the session closes.
        let stop = try #require(rig.journal.index("controller.stop"))
        let drain = try #require(rig.journal.index("controller.drain"))
        let close = try #require(rig.journal.index("session.close"))
        #expect(stop < drain && drain < close)
        #expect(rig.journal.count("session.close") == 1)
        #expect(rig.journal.has("network.stop"))
        #expect(!session.calls.contains { $0.hasPrefix("leave") })
        #expect(rig.logged.has("remote play ended: the test's ending"))

        // Nothing starts again by itself.
        await settle()
        #expect(rig.core.starts.count == 1)
        #expect(!center.startsAgainSoon)
        // The picture sink is not kept past the game it was for.
        try await until("the picture sink is let go") { sink.isLetGo }
        // The search goes on: a screen still shows Remote Play.
        #expect(center.finder.isSearching)
    }

    @Test func thePersonsStopLeavesAndSaysNothing() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        let session = try await rig.play()
        session.emit(.state(.playing))
        try await until("playing is shown") { center.state == .playing }

        center.stop()
        #expect(session.calls.last == "leave(resting: false)")
        try await until("the game has gone") { rig.isIdle }
        #expect(center.ending == nil)
        #expect(rig.journal.count("session.close") == 1)
        await settle()
        #expect(rig.core.starts.count == 1)
    }

    @Test func stopRestsTheConsoleWhenAskedOrWhenTheSettingsSaySo() async throws {
        let rig = Rig()
        try await rig.open()
        let asked = try await rig.play()
        rig.center.stop(restingConsole: true)
        #expect(asked.calls.last == "leave(resting: true)")
        try await until("the game has gone") { rig.isIdle }

        rig.center.settings.restsOnStop = true
        let bySetting = try await rig.play(session: FakeSession("second", journal: rig.journal))
        rig.center.stop()
        #expect(bySetting.calls.last == "leave(resting: true)")
        try await until("the game has gone") { rig.isIdle }

        let overruled = try await rig.play(session: FakeSession("third", journal: rig.journal))
        rig.center.stop(restingConsole: false)
        #expect(overruled.calls.last == "leave(resting: false)")
    }

    @Test func theSearchStopsWhenTheGameEndsWithNoScreenShowing() async throws {
        let rig = Rig()
        try await rig.open()
        let session = try await rig.play()
        // The screen goes while the game plays: the search is kept for the game.
        rig.center.release()
        #expect(rig.center.finder.isSearching)
        session.end()
        try await until("the game has gone") { rig.isIdle }
        #expect(!rig.center.finder.isSearching)
    }

    // MARK: "In use" after our own stop

    /// Plays and stops one game, so the PS5 may still count it as going.
    private func playAndStop(_ rig: Rig) async throws {
        let first = try await rig.play(session: FakeSession("first", journal: rig.journal))
        first.emit(.state(.playing))
        try await until("playing is shown") { rig.center.state == .playing }
        rig.center.stop()
        try await until("the first game has gone") { rig.isIdle }
        #expect(rig.center.ending == nil)
    }

    @Test func inUseSoonAfterOurOwnStopIsTriedAgainByItself() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        try await playAndStop(rig)

        rig.sleeper.hold(.seconds(2))
        rig.core.startGate.open(.success(FakeSession.refusedInUse("refused", journal: rig.journal)))
        center.play(Rig.ps5) { _ in true }
        try await until("it waits before trying again") { rig.sleeper.waiting(.seconds(2)) == 1 }
        // Between the refusal and the next try.
        #expect(center.ending == words.text(.rpEndFinishingLast))
        #expect(center.startsAgainSoon)
        #expect(center.playIsOnItsWay)
        #expect(!center.isBusy)
        #expect(center.session == nil)
        #expect(rig.core.starts.count == 2)
        #expect(rig.logged.has("the PS5 hadn't let go of the last game: trying again (1)"))

        let third = FakeSession("third", journal: rig.journal)
        rig.core.startGate.open(.success(third))
        rig.sleeper.letPass(.seconds(2))
        try await until("the game starts again by itself") { center.session === third }
        #expect(rig.core.starts.count == 3)
        #expect(!center.startsAgainSoon)
        #expect(center.ending == nil)
        #expect(center.playingConsole == Rig.ps5)
    }

    @Test func tryingAgainGivesUpAfterTheLimit() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        try await playAndStop(rig)

        // The person's Play and then every try the centre makes is refused.
        // One more is ready than should ever be asked for.
        for number in 0...(LettingGo.mostTries + 1) {
            rig.core.startGate.open(.success(FakeSession.refusedInUse("refused \(number)", journal: rig.journal)))
        }
        center.play(Rig.ps5) { _ in true }
        try await until("it has given up") {
            rig.core.starts.count >= 2 + LettingGo.mostTries && !center.startsAgainSoon && center.playingConsole == nil
                && center.ending == words.text(.rpEndInUse)
        }
        await settle()
        // The first game, the person's Play, and ten tries.
        #expect(rig.core.starts.count == 2 + LettingGo.mostTries)
        #expect(rig.sleeper.count(.seconds(2)) == LettingGo.mostTries)
        #expect(center.ending == words.text(.rpEndInUse))
        #expect(rig.isIdle)
        #expect(!center.playIsOnItsWay)
    }

    @Test func aGameThatPlaysMakesTheTriesNewAgain() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        try await playAndStop(rig)

        // Refused once, then the try plays.
        rig.core.startGate.open(.success(FakeSession.refusedInUse("refused", journal: rig.journal)))
        let played = FakeSession("played", journal: rig.journal)
        rig.core.startGate.open(.success(played))
        center.play(Rig.ps5) { _ in true }
        try await until("the try has its session") { center.session === played }
        played.emit(.state(.playing))
        try await until("playing is shown") { center.state == .playing }
        center.stop()
        try await until("it has gone") { rig.isIdle }

        // The count starts from one again.
        rig.sleeper.hold(.seconds(2))
        rig.core.startGate.open(.success(FakeSession.refusedInUse("refused again", journal: rig.journal)))
        center.play(Rig.ps5) { _ in true }
        try await until("it waits before trying again") { rig.sleeper.waiting(.seconds(2)) == 1 }
        #expect(rig.logged.count("the PS5 hadn't let go of the last game: trying again (1)") == 2)
        #expect(!rig.logged.has("the PS5 hadn't let go of the last game: trying again (2)"))
    }

    @Test func inUseWithNoStopOfOursIsNotTriedAgain() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        rig.core.startGate.open(.success(FakeSession.refusedInUse("refused", journal: rig.journal)))
        center.play(Rig.ps5) { _ in true }
        try await until("it has ended") { center.ending != nil && rig.isIdle }
        await settle()
        #expect(center.ending == words.text(.rpEndInUse))
        #expect(rig.core.starts.count == 1)
        #expect(rig.sleeper.count(.seconds(2)) == 0)
        #expect(!center.startsAgainSoon)
    }

    @Test func inUseLongAfterOurStopIsNotTriedAgain() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        try await playAndStop(rig)
        rig.clockMovedOn = .seconds(LettingGo.seconds)

        rig.core.startGate.open(.success(FakeSession.refusedInUse("refused", journal: rig.journal)))
        center.play(Rig.ps5) { _ in true }
        try await until("it has ended") { center.ending != nil && rig.isIdle }
        await settle()
        #expect(center.ending == words.text(.rpEndInUse))
        #expect(rig.core.starts.count == 2)
    }

    @Test func inUseJustInsideTheTimeIsTriedAgain() async throws {
        let rig = Rig()
        try await rig.open()
        try await playAndStop(rig)
        rig.clockMovedOn = .seconds(LettingGo.seconds) - .milliseconds(1)
        rig.sleeper.hold(.seconds(2))
        rig.core.startGate.open(.success(FakeSession.refusedInUse("refused", journal: rig.journal)))
        rig.center.play(Rig.ps5) { _ in true }
        try await until("it waits before trying again") { rig.sleeper.waiting(.seconds(2)) == 1 }
        #expect(rig.center.ending == words.text(.rpEndFinishingLast))
    }

    @Test func theNextTryIsDroppedWhenTheViewerHasClosed() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        try await playAndStop(rig)

        rig.sleeper.hold(.seconds(2))
        rig.core.startGate.open(.success(FakeSession.refusedInUse("refused", journal: rig.journal)))
        let sink = rig.playWatchingTheSink()
        try await until("it waits before trying again") { rig.sleeper.waiting(.seconds(2)) == 1 }
        center.release()
        rig.sleeper.letPass(.seconds(2))
        try await until("the wait is over") { !center.startsAgainSoon }
        await settle()
        #expect(rig.core.starts.count == 2)
        #expect(rig.isIdle)
        // The try that is dropped lets go of the picture sink of the game it was for.
        #expect(sink.isLetGo)
    }

    // MARK: The picture sink after a start that came to nothing

    /// A start that fails, or that finds nobody signed in to go through
    /// PlayStation Network, lets go of the picture sink it was given.
    @Test func aStartThatFailsLetsGoOfThePictureSink() async throws {
        let rig = Rig()
        try await rig.open()
        rig.core.startGate.open(.failure(.unreachable))
        let failed = rig.playWatchingTheSink()
        try await until("the start has failed") { !rig.center.isBusy }
        await settle()
        #expect(failed.isLetGo)
        // The next Play takes its place.
        rig.core.startGate.open(.failure(.unreachable))
        rig.center.play(Rig.ps5) { _ in true }
        try await until("the old sink is let go") { failed.isLetGo }

        let away = Rig(signedIn: false)
        try await away.open(answering: [], known: [Rig.ps5])
        let unanswered = away.playWatchingTheSink()
        try await until("the start gives up") { !away.center.isBusy }
        await settle()
        #expect(unanswered.isLetGo)
    }
}
