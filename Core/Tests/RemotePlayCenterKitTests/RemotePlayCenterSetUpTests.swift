// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import Synchronization
import Testing
@testable import RemotePlayCenterKit
@testable import RemotePlayKit
@testable import VisionHDMICore

/// Opening, who plays, pairing, the hand-over between the Mac and the Vision
/// Pro, and what is kept between runs, with a stand-in for the PS5 core.
@MainActor
@Suite struct RemotePlayCenterSetUpTests {
    private var words: Catalogue { .builtIn }

    // MARK: Opening

    @Test func theFirstScreenOpensTheCoreWithTheSavedTextAndStartsTheSearch() async throws {
        let rig = Rig()
        rig.savedText.withLock { $0 = "the saved text" }
        rig.defaults.values["remotePlay.probes"] = true
        let center = rig.makeCenter()
        #expect(!center.isOpen)

        center.use()
        #expect(center.isOpen)
        #expect(rig.core.textAtOpen == ["the saved text"])
        #expect(center.player == Rig.someone)
        #expect(center.playerName == "someone")
        #expect(!center.isSignedIn)
        #expect(center.message == nil)
        #expect(center.finder.isSearching)
        try await until("the search has begun") { rig.core.searches == [true] }
        #expect(rig.logged.has("open: ok, core test core, saved text present"))

        // A second screen opens nothing more.
        center.use()
        await settle()
        #expect(rig.journal.count("core.open") == 1)
        #expect(rig.core.searches.count == 1)

        // The search stops when the last screen goes, and starts again with the next.
        center.release()
        #expect(center.finder.isSearching)
        center.release()
        #expect(!center.finder.isSearching)
        center.use()
        #expect(center.finder.isSearching)
        #expect(rig.journal.count("core.open") == 1)
    }

    @Test func aCoreThatWillNotOpenSaysSo() async throws {
        let rig = Rig()
        rig.core.opens = false
        rig.center.use()
        #expect(!rig.center.isOpen)
        #expect(rig.center.message == words.text(.rpCouldNotOpen))
        #expect(rig.center.player == nil)
        #expect(!rig.center.finder.isSearching)
        #expect(rig.logged.has("open: failed"))
    }

    // MARK: The consoles offered

    @Test func consolesAnsweringComeFirstThenPairedOnesThatAreAway() async throws {
        let rig = Rig()
        var awayPaired = RemotePlayConsole(id: "0011223344cc", name: "Away PS5", isPaired: true)
        awayPaired.presence = .unknown
        let awayUnpaired = RemotePlayConsole(id: "0011223344dd", name: "Seen once", isPaired: false)
        try await rig.open(answering: [Rig.other, Rig.ps5], known: [awayPaired, awayUnpaired])
        let center = rig.center!
        // Each once: one that answers is not offered again as away.
        #expect(center.consoles == [Rig.other, Rig.ps5, awayPaired])
        // No choice made: a paired one before the first found.
        #expect(center.console == Rig.ps5)
        #expect(center.isNearby(Rig.ps5))
        #expect(!center.isNearby(awayPaired))

        center.chosenConsoleID = Rig.other.id
        #expect(center.console == Rig.other)
        #expect(rig.defaults.values["remotePlay.console"] as? String == Rig.other.id)
        // Kept for the next run.
        #expect(rig.makeCenter().chosenConsoleID == Rig.other.id)
    }

    @Test func aConsoleKnownButNoLongerAnsweringIsNotNearby() async throws {
        let rig = Rig()
        var gone = Rig.ps5
        gone.presence = .notNearby
        try await rig.open(answering: [gone])
        #expect(!rig.center.isNearby(gone))
    }

    @Test func thePlayButtonsConsoleIsTakenOnceByTheViewer() {
        let rig = Rig()
        #expect(rig.center.takePendingPlay() == nil)
        rig.center.playWhenViewerOpens(Rig.ps5)
        #expect(rig.center.takePendingPlay() == Rig.ps5)
        #expect(rig.center.takePendingPlay() == nil)
    }

    @Test func probingIsKeptAndRestartsTheSearchWhenOpen() async throws {
        let rig = Rig()
        // Closed: kept, and nothing searched.
        rig.center.probes = true
        #expect(rig.defaults.values["remotePlay.probes"] as? Bool == true)
        #expect(!rig.center.finder.isSearching)
        rig.center.probes = false

        try await rig.open()
        #expect(rig.core.searches == [false])
        rig.center.probes = true
        try await until("the search starts again, probing") { rig.core.searches == [false, true] }
        #expect(rig.center.finder.isProbing)
    }

    // MARK: Signing in

    @Test func signingInShowsItsStepsAndThenWhoPlays() async throws {
        let rig = Rig(player: nil)
        try await rig.open()
        let center = rig.center!
        #expect(center.player == nil)

        center.signIn()
        #expect(center.signInStep == .preparing)
        #expect(!center.canAdopt)
        try await until("the core is asked to sign in") { rig.core.signInGate.isWaitedOn }
        #if os(macOS)
        #expect(rig.core.signInDevices == ["Vision Captain on Mac"])
        #else
        #expect(rig.core.signInDevices == ["Vision Captain on Vision Pro"])
        #endif
        // A second press while it goes on does nothing.
        center.signIn()
        await settle()
        #expect(rig.core.signInDevices.count == 1)

        let approval = RemotePlaySignInStep.awaitingApproval(address: "https://example.invalid/approve", code: "ABCD-EFGH")
        rig.core.tellSignInStep?(approval)
        try await until("the address and code are shown") { center.signInStep == approval }
        rig.core.tellSignInStep?(.signingIn)
        try await until("signing in is shown") { center.signInStep == .signingIn }

        let player = RemotePlayPlayer(account: 7)
        rig.core.playerNames[player] = "new-player"
        rig.core.signInGate.open(.success(player))
        try await until("the sign-in is over") { center.signInStep == nil && center.player != nil }
        #expect(center.player == player)
        #expect(center.playerName == "new-player")
        #expect(center.isSignedIn)
        #expect(center.message == nil)
        #expect(center.canAdopt)
        #expect(rig.logged.has("sign-in: started, core test core"))
        // Nothing of Sony's web calls is logged when it went well.
        #expect(!rig.logged.all.contains { $0.hasPrefix("http calls") })

        // A step that arrives late doesn't bring the code back.
        rig.core.tellSignInStep?(approval)
        await settle()
        #expect(center.signInStep == nil)
    }

    @Test func signingInNeedsTheCoreOpen() async {
        let rig = Rig(player: nil)
        rig.center.signIn()
        await settle()
        #expect(rig.center.signInStep == nil)
        #expect(rig.core.signInDevices.isEmpty)
    }

    @Test func aSignInGivenUpSaysNothing() async throws {
        let rig = Rig(player: nil)
        try await rig.open()
        let center = rig.center!
        center.signIn()
        try await until("the core is asked to sign in") { rig.core.signInGate.isWaitedOn }
        center.cancelSignIn()
        try await until("the sign-in is over") { center.signInStep == nil && center.canAdopt }
        #expect(center.message == nil)
        #expect(center.player == nil)
        // It can be started again.
        center.signIn()
        try await until("the core is asked again") { rig.core.signInDevices.count == 2 }
    }

    @Test(arguments: [
        RemotePlaySignInError.declined, .expired, .layoutChanged, .transport, .rejected, .rateLimited, .unavailable,
        .malformed, .verificationRequired, .invalidRequest, .coreClosed,
    ])
    func aSignInThatFailsSaysWhy(_ error: RemotePlaySignInError) async throws {
        let rig = Rig(player: nil)
        try await rig.open()
        let center = rig.center!
        rig.core.signInGate.open(.failure(error))
        center.signIn()
        try await until("the sign-in is over") { center.signInStep == nil && center.canAdopt }
        let expected =
            switch error {
            case .declined: words.text(.rpSignInRefused)
            case .expired: words.text(.rpSignInExpired)
            case .layoutChanged: words.text(.rpSignInLayoutChanged)
            case .transport: words.text(.rpSignInNoAnswer)
            default: words.text(.rpSignInFailed, value: "\(error)")
            }
        #expect(!expected.isEmpty)
        #expect(center.message == expected)
        #expect(center.player == nil)
        #expect(!center.isSignedIn)
        // The core's web calls go to the log, for finding the fault.
        #expect(rig.logged.has("http calls:\nthe test's web calls"))
    }

    @Test func aPersonIsAddedByAccountIDAndSignedOut() async throws {
        let rig = Rig(player: nil)
        try await rig.open()
        let center = rig.center!

        center.addPlayer(accountID: "not an id")
        #expect(center.message == words.text(.rpNotAccountID))
        #expect(center.player == nil)

        rig.core.playerToAdd = RemotePlayPlayer(account: 9)
        center.addPlayer(accountID: "1234567890")
        #expect(center.message == nil)
        #expect(center.player == RemotePlayPlayer(account: 9))
        #expect(!center.isSignedIn)
        #expect(rig.journal.has("core.addPlayer(1234567890, Player)"))

        // Not while a game plays.
        let session = try await rig.play()
        center.signOut()
        #expect(center.player != nil)
        session.end()
        try await until("the game has gone") { rig.isIdle }

        center.signOut()
        #expect(center.player == nil)
        #expect(center.playerName == nil)
        #expect(rig.journal.count("core.remove") == 1)
    }

    // MARK: Pairing

    @Test(arguments: [
        RemotePlayPairResult.paired, .invalidCode, .refused, .remotePlayDisabled, .unreachable, .timedOut, .busy,
        .coreClosed, .unknownPlayer, .unknownConsole, .cancelled, .failed,
    ])
    func pairingWithACodeSaysHowItWent(_ result: RemotePlayPairResult) async throws {
        let rig = Rig()
        try await rig.open(answering: [Rig.ps5, Rig.other])
        let center = rig.center!
        rig.core.pairGate.open(result)
        let paired = await center.pair(Rig.other, code: "1234 5678")
        let expected: String? =
            switch result {
            case .paired: nil
            case .invalidCode: words.text(.rpPairInvalidCode)
            case .refused: words.text(.rpPairRefused)
            case .remotePlayDisabled: words.text(.rpTurnOnRemotePlay)
            case .unreachable, .timedOut: words.text(.rpPairNoAnswer, value: "Bedroom PS5")
            case .busy: words.text(.rpPairBusy)
            default: words.text(.rpPairFailed, value: result.rawValue)
            }
        #expect(expected != "")
        #expect(paired == (result == .paired))
        #expect(center.message == expected)
        #expect(!center.isBusy)
        #expect(rig.journal.has("core.pair(\(Rig.other.id), 1234 5678)"))
        #expect(rig.logged.has("pair with code: \(result.rawValue)"))
        // Paired, it is shown so at once and becomes the console Let's play offers.
        let shown = center.finder.view.consoles.first { $0.id == Rig.other.id }
        #expect(shown?.isPaired == (result == .paired))
        #expect(center.chosenConsoleID == (result == .paired ? Rig.other.id : nil))
        #expect(center.console?.id == (result == .paired ? Rig.other.id : Rig.ps5.id))
    }

    @Test func pairingNeedsSomeoneToPlay() async throws {
        let rig = Rig(player: nil)
        try await rig.open()
        #expect(await rig.center.pair(Rig.ps5, code: "12345678") == false)
        let listed = RemotePlayAccountConsole(id: "uid", name: "Account PS5", isPS5: true, remotePlayEnabled: true)
        #expect(await rig.center.pair(listed) == false)
        await rig.center.loadAccountConsoles()
        #expect(rig.center.accountConsoles == nil)
        #expect(!rig.journal.all.contains { $0.hasPrefix("core.pair") || $0 == "core.accountConsoles" })
    }

    @Test func theAccountsConsolesAreListedOnlyWhenSignedIn() async throws {
        let known = Rig(signedIn: false)
        try await known.open()
        await known.center.loadAccountConsoles()
        #expect(!known.journal.has("core.accountConsoles"))
        #expect(known.center.message == nil)

        let rig = Rig(signedIn: true)
        try await rig.open()
        let center = rig.center!
        // PlayStation Network doesn't answer.
        rig.core.accountConsolesGate.open(nil)
        await center.loadAccountConsoles()
        #expect(center.accountConsoles == nil)
        #expect(center.message == words.text(.rpNoConsoleList))
        #expect(!center.isBusy)

        let listed = RemotePlayAccountConsole(id: "uid", name: "Account PS5", isPS5: true, remotePlayEnabled: true)
        rig.core.accountConsolesGate.open([listed])
        await center.loadAccountConsoles()
        #expect(center.accountConsoles == [listed])

        // Signing out forgets the list.
        center.signOut()
        #expect(center.accountConsoles == nil)
    }

    @Test func pairingThroughPlayStationNetworkOffersTheConsoleAndSearchesAgain() async throws {
        let rig = Rig(signedIn: true)
        try await rig.open(answering: [])
        let center = rig.center!
        let listed = RemotePlayAccountConsole(id: "uid", name: "Account PS5", isPS5: true, remotePlayEnabled: true)

        rig.core.internetPairGate.open(.refused)
        #expect(await center.pair(listed) == false)
        #expect(center.message == words.text(.rpPairRefused))
        #expect(rig.core.searches.count == 1)

        rig.core.internetPairGate.open(.timedOut)
        #expect(await center.pair(listed) == false)
        #expect(center.message == words.text(.rpPairNoAnswer, value: "Account PS5"))

        // Paired: the core knows the console now, though it isn't on this network.
        rig.core.knownConsoles = [Rig.ps5]
        rig.core.internetPairGate.open(.paired)
        #expect(await center.pair(listed) == true)
        #expect(center.message == nil)
        #expect(center.away == [Rig.ps5])
        #expect(center.consoles == [Rig.ps5])
        try await until("the search starts again") { rig.core.searches.count == 2 }
        #expect(!center.isBusy)
    }

    @Test func aConsoleIsForgottenButNotWhileAGamePlays() async throws {
        let rig = Rig()
        try await rig.open()
        let center = rig.center!
        let session = try await rig.play()
        center.forget(Rig.ps5)
        #expect(!rig.journal.has("core.forget(\(Rig.ps5.id))"))
        session.end()
        try await until("the game has gone") { rig.isIdle }

        center.forget(Rig.ps5)
        #expect(rig.journal.has("core.forget(\(Rig.ps5.id))"))
        #expect(center.finder.view.consoles.first?.isPaired == false)
        #expect(center.away.isEmpty)
    }

    // MARK: Busy

    @Test func busyLastsUntilEverythingUnderWayHasEnded() async throws {
        let rig = Rig(signedIn: true)
        try await rig.open(answering: [Rig.ps5, Rig.other])
        let center = rig.center!
        #expect(!center.isBusy)

        // A game starts, and a pairing begins and ends while it does.
        center.play(Rig.ps5) { _ in true }
        try await until("the core is asked to start") { rig.core.startGate.isWaitedOn }
        let pairing = Task { await center.pair(Rig.other, code: "12345678") }
        try await until("the core is asked to pair") { rig.core.pairGate.isWaitedOn }
        #expect(center.isBusy)
        rig.core.pairGate.open(.paired)
        #expect(await pairing.value)
        // The pairing ending doesn't say the start has.
        #expect(center.isBusy)
        #expect(center.playIsOnItsWay)
        #expect(!center.canAdopt)
        rig.core.startGate.open(.failure(.unreachable))
        try await until("the start has failed") { !center.isBusy }

        // Two things with PlayStation Network at once.
        let listing = Task { await center.loadAccountConsoles() }
        try await until("the core is asked for the consoles") { rig.core.accountConsolesGate.isWaitedOn }
        let second = Task { await center.pair(Rig.other, code: "12345678") }
        try await until("the core is asked to pair") { rig.core.pairGate.isWaitedOn }
        rig.core.accountConsolesGate.open([])
        await listing.value
        #expect(center.isBusy)
        rig.core.pairGate.open(.refused)
        #expect(await second.value == false)
        #expect(!center.isBusy)
    }

    @Test func playWaitsForAPairingToEnd() async throws {
        let rig = Rig()
        try await rig.open(answering: [Rig.ps5, Rig.other])
        let center = rig.center!
        let pairing = Task { await center.pair(Rig.other, code: "12345678") }
        try await until("the core is asked to pair") { rig.core.pairGate.isWaitedOn }
        #expect(center.playIsOnItsWay)

        center.play(Rig.ps5) { _ in true }
        await settle()
        #expect(center.playingConsole == nil)
        #expect(rig.core.starts.isEmpty)

        rig.core.pairGate.open(.paired)
        _ = await pairing.value
        #expect(!center.playIsOnItsWay)
        let session = try await rig.play()
        #expect(center.session === session)
    }

    // MARK: Handing over between the Mac and the Vision Pro

    private static let mine = "vision-captain-remote-play 1\nhome 42 mine\nconsole 0011223344aa mine\n"
    private static let incoming = "vision-captain-remote-play 1\npsn 42 theirs\nconsole 0011223344bb theirs\npairing 42 0011223344bb key\n"

    @Test func aHandOverIsTakenWhenIdleByClosingTheCoreAndOpeningItOnTheJoinedText() async throws {
        let rig = Rig()
        rig.savedText.withLock { $0 = Self.mine }
        try await rig.open()
        let center = rig.center!
        #expect(center.canAdopt)
        let before = rig.journal.all.count
        // What the core will find in the joined text when it opens again.
        let handedOver = RemotePlayPlayer(account: 77)
        rig.core.player = handedOver
        rig.core.playerNames[handedOver] = "handed-over"
        rig.core.signedIn = [handedOver]
        rig.core.knownConsoles = [Rig.ps5, RemotePlayConsole(id: "0011223344bb", name: "Bedroom PS5", isPaired: true)]

        #expect(center.adopt(Self.incoming))

        let joined = RemotePlay.merging(saved: Self.mine, with: Self.incoming)
        // The person from the other device replaces the one here; both consoles are kept.
        #expect(joined == "vision-captain-remote-play 1\npsn 42 theirs\nconsole 0011223344aa mine\nconsole 0011223344bb theirs\npairing 42 0011223344bb key\n")
        #expect(rig.savedText.withLock { $0 } == joined)
        // Closed, the joined text saved, then opened on it.
        #expect(Array(rig.journal.all[before...].prefix(4)) == ["core.merging", "core.close", "saved.save", "core.open"])
        #expect(rig.core.textAtOpen == [Self.mine, joined])
        #expect(center.isOpen)
        #expect(center.player == handedOver)
        #expect(center.playerName == "handed-over")
        #expect(center.isSignedIn)
        #expect(center.away.map(\.id) == ["0011223344bb"])
        // A screen is showing Remote Play, so the search starts again.
        #expect(center.finder.isSearching)
        try await until("the search starts again") { rig.core.searches.count == 2 }
    }

    @Test func aHandOverBeforeAnyScreenOpenedTheCoreIsOnlySaved() {
        let rig = Rig()
        rig.savedText.withLock { $0 = Self.mine }
        #expect(rig.center.adopt(Self.incoming))
        #expect(rig.savedText.withLock { $0 } == RemotePlay.merging(saved: Self.mine, with: Self.incoming))
        #expect(rig.journal.all == ["core.merging", "saved.save"])
        #expect(!rig.center.isOpen)
        // The core then opens on the joined text.
        rig.center.use()
        #expect(rig.core.textAtOpen == [RemotePlay.merging(saved: Self.mine, with: Self.incoming)])
    }

    @Test func aHandOverWithNothingSavedHereKeepsWhatCame() {
        let rig = Rig()
        #expect(rig.center.adopt(Self.incoming))
        #expect(rig.savedText.withLock { $0 } == Self.incoming)
    }

    @Test func aHandOverIsRefusedWhenTheCoreWillNotOpenAgain() async throws {
        let rig = Rig()
        try await rig.open()
        rig.core.opens = false
        #expect(!rig.center.adopt(Self.incoming))
        #expect(!rig.center.isOpen)
        #expect(!rig.center.finder.isSearching)
        // The joined text was saved before the core was asked to open.
        #expect(rig.savedText.withLock { $0 } == Self.incoming)
    }

    /// The core is closed and opened again for a hand-over, which nothing under way would survive.
    @Test func aHandOverIsRefusedWhilePlayingStartingPairingOrSigningIn() async throws {
        func refuses(_ rig: Rig, _ when: Comment) {
            let before = rig.journal.all
            #expect(!rig.center.canAdopt, when)
            #expect(!rig.center.adopt(Self.incoming), when)
            #expect(rig.journal.all == before, when)
            #expect(rig.savedText.withLock { $0 } == nil, when)
            #expect(rig.center.isOpen, when)
        }

        let playing = Rig()
        try await playing.open()
        let session = try await playing.play()
        refuses(playing, "while a game plays")
        // And once it has ended, it is taken.
        session.end()
        try await until("the game has gone") { playing.isIdle }
        #expect(playing.center.adopt(Self.incoming))

        let starting = Rig()
        try await starting.open()
        starting.center.play(Rig.ps5) { _ in true }
        refuses(starting, "as a game begins to start")
        try await until("the core is asked to start") { starting.core.startGate.isWaitedOn }
        refuses(starting, "while the core starts a game")
        starting.center.stop()
        refuses(starting, "while a start that was stopped is still under way")

        let pairing = Rig()
        try await pairing.open()
        let pair = Task { await pairing.center.pair(Rig.ps5, code: "12345678") }
        try await until("the core is asked to pair") { pairing.core.pairGate.isWaitedOn }
        refuses(pairing, "while pairing")
        pairing.core.pairGate.open(.paired)
        _ = await pair.value
        #expect(pairing.center.canAdopt)

        let listing = Rig(signedIn: true)
        try await listing.open()
        let list = Task { await listing.center.loadAccountConsoles() }
        try await until("the core is asked for the consoles") { listing.core.accountConsolesGate.isWaitedOn }
        refuses(listing, "while listing the account's consoles")
        listing.core.accountConsolesGate.open([])
        await list.value

        let signingIn = Rig(player: nil)
        try await signingIn.open()
        signingIn.center.signIn()
        refuses(signingIn, "as a sign-in begins")
        try await until("the core is asked to sign in") { signingIn.core.signInGate.isWaitedOn }
        refuses(signingIn, "while signing in")
        signingIn.center.cancelSignIn()
        try await until("the sign-in is over") { signingIn.center.canAdopt }
    }

    // MARK: What is kept

    @Test func settingsAreReadFromWhatWasKeptAndSavedOnlyWhenChanged() throws {
        var kept = RemotePlaySettings()
        kept.picture = .p720
        kept.megabits = 15
        kept.controllerMotion = true
        let rig = Rig(defaults: ["remotePlay.settings": try JSONEncoder().encode(kept), "remotePlay.console": "0011223344bb"])
        #expect(rig.center.settings == kept)
        #expect(rig.center.chosenConsoleID == "0011223344bb")
        #expect(!rig.center.probes)

        rig.defaults.values["remotePlay.settings"] = nil
        rig.center.settings = kept
        #expect(rig.defaults.values["remotePlay.settings"] == nil)
        rig.center.settings.sound = .surround51
        let saved = try #require(rig.defaults.values["remotePlay.settings"] as? Data)
        #expect(try JSONDecoder().decode(RemotePlaySettings.self, from: saved).sound == .surround51)

        // Opening gives the controller the settings.
        rig.center.use()
        #expect(rig.controller.sendsMotion)
        #expect(rig.controller.feedbackOn)
    }

    @Test func nothingKeptOrUnreadableGivesTheUsualSettings() {
        #expect(Rig().center.settings == RemotePlaySettings())
        #expect(Rig(defaults: ["remotePlay.settings": Data("not json".utf8)]).center.settings == RemotePlaySettings())
    }

    @Test func settingsMakeTheRequestTheCoreIsGiven() {
        var settings = RemotePlaySettings()
        var request = settings.request(overInternet: false)
        #expect(request.height == 1080)
        #expect(request.framesPerSecond == 60)
        #expect(request.bitrateKbps == nil)
        #expect(request.codec == .hevc)
        #expect(request.soundChannels == 2)
        #expect(!request.audio3D)
        #expect(!request.overInternet)
        #expect(settings.pictureLead == 0.020)
        #expect(settings.soundReserve == 60)

        settings.picture = .p540
        settings.smoothFrames = false
        settings.megabits = 15
        settings.codec = .hevcHDR
        settings.sound = .surround71
        settings.audio3D = true
        settings.steadierOnWiFi = true
        request = settings.request(overInternet: true)
        #expect(request.height == 540)
        #expect(request.framesPerSecond == 30)
        #expect(request.bitrateKbps == 15_000)
        #expect(request.codec == .hevcHDR)
        #expect(request.soundChannels == 8)
        #expect(request.audio3D)
        #expect(request.overInternet)
        #expect(settings.pictureLead == 0.130)
        #expect(settings.soundReserve == 150)

        settings.picture = .p720
        settings.codec = .h264
        settings.sound = .surround51
        request = settings.request(overInternet: false)
        #expect(request.height == 720)
        #expect(request.codec == .h264)
        #expect(request.soundChannels == 6)
    }

    @Test func theGamesSettingsGoIntoTheStart() async throws {
        var kept = RemotePlaySettings()
        kept.picture = .p720
        kept.volume = 0.25
        kept.steadierOnWiFi = true
        let rig = Rig(defaults: ["remotePlay.settings": try JSONEncoder().encode(kept)])
        try await rig.open()
        let session = try await rig.play()
        #expect(rig.core.starts.first?.request == kept.request(overInternet: false))
        #expect(session.calls == ["setVolume(0.25)", "setSoundReserve(150)"])
        #expect(rig.logged.all.contains { $0.hasPrefix("playing: build ") && $0.contains("\"picture\":\"p720\"") })
    }

    // MARK: The controller

    @Test func theRumbleTestAndThePSButtonSettingsSayWhatHappened() async throws {
        let rig = Rig()
        rig.center.testRumble()
        try await until("the rumble test has its words") { rig.center.rumbleTest == "the test's rumble" }
        #expect(rig.logged.has("the test's rumble"))

        rig.center.openPSButtonSettings()
        #expect(rig.center.psButtonSettingsFault == nil)
        rig.controller.settingsFault = "Settings wouldn't open."
        rig.center.openPSButtonSettings()
        #expect(rig.center.psButtonSettingsFault == "Settings wouldn't open.")
        #expect(rig.logged.has("PS button settings: Settings wouldn't open."))
    }

    // MARK: The saved text's place

    @Test func theSavedTextIsKeptUnderOneKey() throws {
        let store = InMemoryKeyStore()
        let logged = Journal()
        let keychain = RemotePlayKeychain(store: store, log: RemotePlayLog { logged.note($0) })
        #expect(keychain.savedText == nil)
        keychain.save("first")
        keychain.savedState.save("second")
        #expect(keychain.savedText == "second")
        #expect(keychain.savedState.load() == "second")
        #expect(try store.allKeys() == [StoredPairingKey(id: "saved", key: Data("second".utf8))])
        #expect(logged.all.isEmpty)
    }

    @Test func aSaveTheKeychainRefusesIsLoggedWithoutTheText() {
        struct Refusing: PairingKeyStore {
            func allKeys() throws -> [StoredPairingKey] { [] }
            func save(_ key: StoredPairingKey) throws { throw KeychainError(status: -34018) }
            func deleteKey(id: String) throws {}
        }
        let logged = Journal()
        let keychain = RemotePlayKeychain(store: Refusing(), log: RemotePlayLog { logged.note($0) })
        keychain.save("a secret text")
        #expect(logged.all == ["Couldn't save Remote Play's sign-in and pairings to the Keychain (-34018)"])
    }
}
