// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import RemotePlayCenterKit
import RemotePlayKit
import SwiftUI
import VisionHDMICore

/// Let's play for a PS5 played by Vision Captain itself, in the Vision Pro:
/// one big step a page. Get ready, sign in to PlayStation, pair with the PS5,
/// play. It opens at the first step not yet done, so once set up it opens on
/// Play. (Decided 25 Nov 2026: small steps listed in a sheet were too small to
/// use in the headset.)
struct RemotePlayWizard: View {
    enum Page: Int, CaseIterable {
        case ready, signIn, pair, play

        func title(_ catalogue: Catalogue) -> String {
            switch self {
            case .ready: catalogue.text(.rpGetReady)
            case .signIn: catalogue.text(.rpSignIn)
            case .pair: catalogue.text(.rpPairWithYourPS5)
            case .play: catalogue.text(.rpPlay)
            }
        }
    }

    /// Let's play with nothing left to set up: the get-ready page read, a
    /// player signed in and a PS5 paired. Then it plays at once, with no
    /// second Play to press (decided 26 Nov 2026). False when a step is still
    /// to do, and the wizard should open at it.
    @MainActor static func playAtOnce(_ openWindow: OpenWindowAction) -> Bool {
        let center = RemotePlayCenter.shared
        // Opens Remote Play if this is the first use since launch, so the saved sign-in and consoles are known.
        center.use()
        defer { center.release() }
        guard UserDefaults.standard.bool(forKey: "remotePlay.readyRead"), center.playingConsole == nil, center.isReadyToPlay,
            let console = center.console
        else { return false }
        center.playWhenViewerOpens(console)
        openWindow(id: SceneID.captureViewer)
        return true
    }

    let play: PlayGuide
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    @State private var center = RemotePlayCenter.shared
    @State private var page = Page.ready
    @State private var hasChosenPage = false
    @State private var code = ""
    @State private var accountID = ""
    @State private var typesAccountID = false
    @State private var showsAccountConsoles = false
    /// The get-ready page has been read once on this Vision Pro.
    @AppStorage("remotePlay.readyRead") private var readyRead = false
    /// Remote Play's views take the words from the center, which has the app's catalogue.
    private var catalogue: Catalogue { center.catalogue }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    switch page {
                    case .ready: ready
                    case .signIn: signIn
                    case .pair: pair
                    case .play: playPage
                    }
                    if let message = center.message, page != .play {
                        Label(message, systemImage: "exclamationmark.circle")
                            .font(.title3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(width: 860, height: 640)
        .onAppear {
            center.use()
            if !hasChosenPage {
                page = firstUndone
                hasChosenPage = true
                #if DEBUG
                // `--remote-play-page <1-4>`: open on this page, for screenshots.
                let arguments = ProcessInfo.processInfo.arguments
                if let at = arguments.firstIndex(of: "--remote-play-page"), arguments.indices.contains(at + 1),
                    let wanted = Int(arguments[at + 1]).flatMap({ Page(rawValue: $0 - 1) })
                {
                    page = wanted
                }
                #endif
            }
        }
        .onDisappear { center.release() }
        // Move on by itself when a step is done.
        .onChange(of: center.player) { if page == .signIn, center.player != nil { page = firstUndone } }
        .onChange(of: center.console?.isPaired) { if page == .pair, center.console?.isPaired == true { page = .play } }
    }

    private var firstUndone: Page {
        if !readyRead { return .ready }
        if center.player == nil { return .signIn }
        if center.console?.isPaired != true { return .pair }
        return .play
    }

    private func isDone(_ page: Page) -> Bool {
        switch page {
        case .ready: readyRead
        case .signIn: center.player != nil
        case .pair: center.console?.isPaired == true
        case .play: false
        }
    }

    // MARK: Frame

    private var header: some View {
        HStack(spacing: 18) {
            ForEach(Page.allCases, id: \.self) { step in
                Button {
                    page = step
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isDone(step) ? "checkmark.circle.fill" : "\(step.rawValue + 1).circle\(step == page ? ".fill" : "")")
                            .foregroundStyle(isDone(step) ? Color.green : Color.primary)
                        Text(step.title(catalogue))
                    }
                    .font(.title3.weight(step == page ? .semibold : .regular))
                    .opacity(step == page ? 1 : 0.6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(catalogue.text(isDone(step) ? .rpWizardStepDone : .rpWizardStep, fill: ["number": "\(step.rawValue + 1)", "title": step.title(catalogue)]))
            }
            Spacer()
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 22)
    }

    private var footer: some View {
        HStack(spacing: 16) {
            if page != .ready {
                Button(catalogue.text(.rpBack)) { page = Page(rawValue: page.rawValue - 1) ?? .ready }
                    .controlSize(.extraLarge)
            }
            Spacer()
            Button(catalogue.text(.rpClose)) { dismiss() }
                .controlSize(.extraLarge)
            switch page {
            case .ready:
                Button(catalogue.text(.rpNext)) {
                    readyRead = true
                    page = firstUndone == .ready ? .signIn : firstUndone
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
            case .signIn, .pair:
                Button(catalogue.text(.rpNext)) { page = Page(rawValue: page.rawValue + 1) ?? .play }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.extraLarge)
                    .disabled(!isDone(page))
            case .play:
                Button {
                    guard let console = center.console else { return }
                    center.playWhenViewerOpens(console)
                    openWindow(id: SceneID.captureViewer)
                    dismiss()
                } label: {
                    Label(catalogue.text(.rpPlay), systemImage: "play.fill")
                        .font(.title2.weight(.semibold))
                        .padding(.horizontal, 18)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
                .disabled(!center.isReadyToPlay || center.playingConsole != nil)
            }
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 22)
    }

    private func heading(_ title: String, _ words: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.largeTitle.weight(.semibold))
            Text(words)
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 1. Get ready

    private var ready: some View {
        VStack(alignment: .leading, spacing: 24) {
            heading(catalogue.text(.rpGetReady), catalogue.text(.rpGetReadyAbout))
            // The catalogue's steps for this way, without its last, which is this wizard.
            ForEach(Array(play.steps.dropLast().enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(String(index + 1))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color.accentColor.opacity(0.25)))
                        .accessibilityHidden(true)
                    Text(step)
                        .font(.title3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(catalogue.text(.rpVPN))
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 2. Sign in

    @ViewBuilder private var signIn: some View {
        if center.player != nil {
            heading(catalogue.text(.rpSignedInHeading), center.isSignedIn
                ? center.playerName.map { catalogue.text(.rpWizardSignedInAs, value: $0) } ?? catalogue.text(.rpWizardSignedIn)
                : center.playerName.map { catalogue.text(.rpWizardPlayingAs, value: $0) } ?? catalogue.text(.rpWizardPlaying))
            HStack(spacing: 16) {
                if !center.isSignedIn {
                    Button(catalogue.text(.rpSignIn)) { center.signIn() }
                        .controlSize(.extraLarge)
                }
                Button(catalogue.text(center.isSignedIn ? .rpSignOut : .rpRemove)) { center.signOut() }
                    .controlSize(.extraLarge)
                    .disabled(center.session != nil)
            }
        } else {
            switch center.signInStep {
            case .awaitingApproval(let address, let code):
                heading(catalogue.text(.rpApproveTitle), catalogue.text(.rpApproveWizard))
                if let link = URL(string: address) {
                    Button {
                        openURL(link)
                    } label: {
                        Label(catalogue.text(.rpOpenSonyPage), systemImage: "safari")
                            .font(.title2.weight(.semibold))
                            .padding(.horizontal, 18)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.extraLarge)
                }
                if !code.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(catalogue.text(.rpIfAsksCode)).font(.title3).foregroundStyle(.secondary)
                        Text(code)
                            .font(.system(size: 64, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                            .accessibilityLabel(catalogue.text(.rpCodeSpoken, value: code.map(String.init).joined(separator: " ")))
                    }
                }
                HStack(spacing: 12) {
                    ProgressView()
                    Text(catalogue.text(.rpWaitingApprove)).font(.title3)
                    Button(catalogue.text(.rpCancel)) { center.cancelSignIn() }
                        .controlSize(.large)
                }
            case .preparing, .signingIn:
                heading(catalogue.text(.rpSignIn), catalogue.text(center.signInStep == .signingIn ? .rpSigningIn : .rpAskingSony))
                HStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Button(catalogue.text(.rpCancel)) { center.cancelSignIn() }
                        .controlSize(.large)
                }
            case nil:
                heading(catalogue.text(.rpSignIn), catalogue.text(.rpSignInAboutWizard))
                Button {
                    center.signIn()
                } label: {
                    Label(catalogue.text(.rpSignIn), systemImage: "person.crop.circle")
                        .font(.title2.weight(.semibold))
                        .padding(.horizontal, 18)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
                Button(catalogue.text(typesAccountID ? .rpHideAccountID : .rpUseAccountID)) { typesAccountID.toggle() }
                    .controlSize(.large)
                if typesAccountID {
                    Text(catalogue.text(.rpAccountIDAbout))
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) {
                        TextField(catalogue.text(.rpAccountIDField), text: $accountID)
                            .textFieldStyle(.roundedBorder)
                            .font(.title2)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .frame(maxWidth: 460)
                        Button(catalogue.text(.rpSave)) { center.addPlayer(accountID: accountID) }
                            .controlSize(.extraLarge)
                            .disabled(accountID.isEmpty)
                    }
                }
            }
        }
    }

    // MARK: 3. Pair

    @ViewBuilder private var pair: some View {
        let consoles = center.consoles
        if center.player == nil {
            heading(catalogue.text(.rpPairWithYourPS5), catalogue.text(.rpSignInFirst))
        } else if consoles.isEmpty {
            heading(catalogue.text(.rpLookingTitle), catalogue.text(.rpLookingAbout))
            ProgressView().controlSize(.large)
            if center.finder.view.permissionDenied || center.finder.failure == .permissionDenied {
                Text(catalogue.text(.rpNoLocalNetwork))
                    .font(.title3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle(catalogue.text(.rpTryEveryAddress), isOn: Binding(get: { center.probes }, set: { center.probes = $0 }))
                .font(.title3)
                .frame(maxWidth: 460)
        } else if let console = center.console {
            if consoles.count > 1 {
                Picker(catalogue.text(.rpPS5), selection: Binding(get: { console.id }, set: { center.chosenConsoleID = $0 })) {
                    ForEach(consoles) { each in
                        Text("\(each.name) (\(RemotePlayStepsView.words(for: each, nearby: center.isNearby(each), catalogue)))").tag(each.id)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.extraLarge)
            }
            if console.isPaired {
                heading(catalogue.text(.rpPairedWith, value: console.name), catalogue.text(.rpItIs, value: RemotePlayStepsView.words(for: console, nearby: center.isNearby(console), catalogue)))
                Button(catalogue.text(.rpForgetName, value: console.name)) { center.forget(console) }
                    .controlSize(.extraLarge)
                    .disabled(center.session != nil)
            } else {
                heading(catalogue.text(.rpPairWith, value: console.name), console.presence == .on
                    ? catalogue.text(.rpPairCodeHelpOn)
                    : catalogue.text(.rpPairCodeHelpResting, value: console.name))
                HStack(spacing: 16) {
                    TextField("00000000", text: $code)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 44, weight: .semibold, design: .monospaced))
                        .keyboardType(.numberPad)
                        .frame(width: 320)
                        .accessibilityLabel(catalogue.text(.rpCodeFromPS5))
                    Button {
                        Task { if await center.pair(console, code: code) { code = "" } }
                    } label: {
                        Text(catalogue.text(.rpPair))
                            .font(.title2.weight(.semibold))
                            .padding(.horizontal, 18)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.extraLarge)
                    .disabled(code.filter(\.isNumber).count != 8 || center.isBusy)
                    if center.isBusy { ProgressView().controlSize(.large) }
                }
                if center.isSignedIn {
                    Button(catalogue.text(showsAccountConsoles ? .rpHide : .rpPairWithoutCode)) {
                        showsAccountConsoles.toggle()
                        if showsAccountConsoles, center.accountConsoles == nil { Task { await center.loadAccountConsoles() } }
                    }
                    .controlSize(.large)
                    if showsAccountConsoles { accountConsoles }
                }
            }
        }
    }

    @ViewBuilder private var accountConsoles: some View {
        Text(catalogue.text(.rpAccountPairAbout))
            .font(.title3)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        ForEach(center.accountConsoles ?? []) { console in
            HStack {
                Text(console.name).font(.title3)
                if !console.remotePlayEnabled {
                    Text(catalogue.text(.rpRemotePlayOff)).font(.title3).foregroundStyle(.secondary)
                }
                Spacer()
                Button(catalogue.text(.rpPair)) { Task { _ = await center.pair(console) } }
                    .controlSize(.extraLarge)
                    .disabled(center.isBusy || !console.remotePlayEnabled)
            }
        }
        if center.accountConsoles == nil, center.isBusy { ProgressView().controlSize(.large) }
        if center.accountConsoles?.isEmpty == true {
            Text(catalogue.text(.rpNoAccountConsoles)).font(.title3).foregroundStyle(.secondary)
        }
    }

    // MARK: 4. Play

    @ViewBuilder private var playPage: some View {
        if let console = center.console, center.isReadyToPlay {
            let nearby = center.isNearby(console)
            heading(catalogue.text(.rpPlayName, value: console.name), nearby
                ? catalogue.text(console.presence == .resting ? .rpPlayResting : .rpPlayOn)
                : catalogue.text(center.isSignedIn ? .rpPlayAway : .rpPlayNotAnswering))
            Text(center.feed.controllerName.map { catalogue.text(.rpControllerName, value: $0) } ?? catalogue.text(.rpConnectController))
                .font(.title3)
                .fixedSize(horizontal: false, vertical: true)
            if let ending = center.ending {
                Label(ending, systemImage: "info.circle")
                    .font(.title3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            RemotePlaySettingsView(center: center)
                .font(.title3)
                .frame(maxWidth: 520)
        } else {
            heading(catalogue.text(.rpNotReady), catalogue.text(.rpNotReadyAbout))
        }
    }
}
