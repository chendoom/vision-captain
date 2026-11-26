// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import CoreImage.CIFilterBuiltins
import RemotePlayCenterKit
import RemotePlayKit
import SwiftUI
import VisionHDMICore

extension RemotePlayCenter {
    /// Signed in (or known by account id) and paired with a console: Play can go.
    var isReadyToPlay: Bool { player != nil && console?.isPaired == true }
}

/// What is left to do before playing a PS5 with Vision Captain, as Let's play
/// shows it: 1. sign in to PlayStation, 2. pair with the PS5. Each step ticks
/// when done. Either app can do both; the Mac then sends them to the Vision
/// Pro (decided 25 Nov 2026: it's easier on the Mac, where the code can be scanned).
struct RemotePlayStepsView: View {
    @State private var center = RemotePlayCenter.shared
    @State private var code = ""
    @State private var accountID = ""
    @State private var typesAccountID = false
    @State private var showsAccountConsoles = false
    /// On the Mac: sends the sign-in and pairing to the Vision Pro, and says
    /// in words how that went. Nil in the Vision Pro.
    var sendToHeadset: (() async -> String)?
    @State private var sent: String?
    /// Remote Play's views are shown where different things are in the environment, so they take the words from the center.
    private var catalogue: Catalogue { center.catalogue }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            step(1, done: center.player != nil, title: catalogue.text(center.player == nil ? .rpSignIn : .rpSignedInTitle)) {
                signIn
            }
            step(2, done: center.console?.isPaired == true, title: pairTitle) {
                if center.player != nil { pairing }
            }
            if let sendToHeadset {
                step(3, done: sent != nil, title: catalogue.text(.rpSendTitle)) {
                    Text(sent ?? catalogue.text(.rpSendAbout))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button(catalogue.text(.rpSendButton)) {
                        sent = catalogue.text(.rpSendSaying)
                        Task { sent = await sendToHeadset() }
                    }
                        .disabled(!center.isReadyToPlay)
                }
            }
            if let message = center.message {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.callout)
            }
        }
        .onAppear { center.use() }
        .onDisappear { center.release() }
    }

    private func step(_ number: Int, done: Bool, title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .foregroundStyle(done ? Color.green : Color.secondary)
                .font(.title3)
                .accessibilityLabel(done ? catalogue.text(.rpStepDone) : catalogue.text(.rpStepNumber, value: "\(number)"))
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                content()
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: 1. Sign in

    @ViewBuilder private var signIn: some View {
        if center.player != nil {
            HStack {
                Text(signedInWords)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button(catalogue.text(center.isSignedIn ? .rpSignOut : .rpRemove)) { center.signOut() }
                    .buttonStyle(.borderless)
                    .disabled(center.session != nil)
            }
            if !center.isSignedIn {
                Button(catalogue.text(.rpSignIn)) { center.signIn() }
                    .buttonStyle(.borderless)
            }
        } else {
            switch center.signInStep {
            case .awaitingApproval(let address, let code):
                approval(address: address, code: code)
            case .preparing, .signingIn:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(catalogue.text(center.signInStep == .signingIn ? .rpSigningIn : .rpAskingSony))
                    Button(catalogue.text(.rpCancel)) { center.cancelSignIn() }
                        .buttonStyle(.borderless)
                }
            case nil:
                Text(catalogue.text(.rpSignInAbout))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(catalogue.text(.rpSignIn)) { center.signIn() }
                Button(catalogue.text(typesAccountID ? .rpHide : .rpUseAccountID)) { typesAccountID.toggle() }
                    .buttonStyle(.borderless)
                    .font(.callout)
                if typesAccountID {
                    Text(catalogue.text(.rpAccountIDAbout))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        TextField(catalogue.text(.rpAccountIDField), text: $accountID)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                        Button(catalogue.text(.rpSave)) { center.addPlayer(accountID: accountID) }
                            .disabled(accountID.isEmpty)
                    }
                }
            }
        }
    }

    private var signedInWords: String {
        let name = center.playerName.map { catalogue.text(.rpAsName, value: $0) } ?? ""
        return catalogue.text(center.isSignedIn ? .rpSignedInName : .rpPlayingName, value: name)
    }

    @ViewBuilder private func approval(address: String, code: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            #if os(macOS)
            // In the Vision Pro a phone can't see a code on the screen, so only the Mac shows one.
            if let image = Self.qrCode(for: address) {
                image
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 150, height: 150)
                    .padding(6)
                    .background(.white, in: .rect(cornerRadius: 8))
                    .accessibilityLabel(catalogue.text(.rpQRLabel))
            }
            #endif
            VStack(alignment: .leading, spacing: 8) {
                #if os(macOS)
                Text(catalogue.text(.rpApproveMac))
                    .fixedSize(horizontal: false, vertical: true)
                #else
                Text(catalogue.text(.rpApproveHeadset))
                    .fixedSize(horizontal: false, vertical: true)
                #endif
                if let link = URL(string: address) {
                    Link(catalogue.text(.rpOpenSonyPage), destination: link)
                }
                if !code.isEmpty {
                    Text(catalogue.text(.rpIfAsksCodeValue, value: code))
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
                Button(catalogue.text(.rpCancel)) { center.cancelSignIn() }
                    .buttonStyle(.borderless)
            }
        }
        .font(.callout)
    }

    // MARK: 2. Pair

    private var pairTitle: String {
        guard let console = center.console else { return catalogue.text(.rpPairWithYourPS5) }
        return catalogue.text(console.isPaired ? .rpPairedWith : .rpPairWith, value: console.name)
    }

    @ViewBuilder private var pairing: some View {
        let consoles = center.consoles
        if consoles.isEmpty {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(catalogue.text(.rpLooking))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if center.finder.view.permissionDenied || center.finder.failure == .permissionDenied {
                Text(catalogue.text(.rpNoLocalNetwork))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle(catalogue.text(.rpTryEveryAddress), isOn: Binding(get: { center.probes }, set: { center.probes = $0 }))
                .font(.callout)
        } else {
            if consoles.count > 1 {
                Picker(catalogue.text(.rpPS5), selection: Binding(get: { center.console?.id ?? "" }, set: { center.chosenConsoleID = $0 })) {
                    ForEach(consoles) { console in
                        Text("\(console.name) (\(Self.words(for: console, nearby: center.isNearby(console), catalogue)))").tag(console.id)
                    }
                }
                .frame(maxWidth: 320)
            }
            if let console = center.console {
                if console.isPaired {
                    HStack {
                        Text(Self.words(for: console, nearby: center.isNearby(console), catalogue).capitalizedFirst + ".")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button(catalogue.text(.rpForget)) { center.forget(console) }
                            .buttonStyle(.borderless)
                            .disabled(center.session != nil)
                    }
                } else {
                    Text(catalogue.text(.rpPairCodeHelp))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        TextField(catalogue.text(.rpCodeField), text: $code)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 160)
                            #if !os(macOS)
                            .keyboardType(.numberPad)
                            #endif
                        Button(catalogue.text(.rpPair)) {
                            Task { if await center.pair(console, code: code) { code = "" } }
                        }
                        .disabled(code.filter(\.isNumber).count != 8 || center.isBusy)
                        if center.isBusy { ProgressView().controlSize(.small) }
                    }
                }
            }
        }
        if center.isSignedIn, center.console?.isPaired != true {
            Button(catalogue.text(showsAccountConsoles ? .rpHide : .rpPairWithoutCode)) {
                showsAccountConsoles.toggle()
                if showsAccountConsoles, center.accountConsoles == nil { Task { await center.loadAccountConsoles() } }
            }
            .buttonStyle(.borderless)
            .font(.callout)
            if showsAccountConsoles {
                Text(catalogue.text(.rpAccountPairAbout))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(center.accountConsoles ?? []) { console in
                    HStack {
                        Text(console.name)
                        if !console.remotePlayEnabled {
                            Text(catalogue.text(.rpRemotePlayOff)).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(catalogue.text(.rpPair)) { Task { _ = await center.pair(console) } }
                            .disabled(center.isBusy || !console.remotePlayEnabled)
                    }
                }
                if center.accountConsoles == nil, center.isBusy { ProgressView().controlSize(.small) }
                if center.accountConsoles?.isEmpty == true {
                    Text(catalogue.text(.rpNoAccountConsoles)).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    static func words(for console: RemotePlayConsole, nearby: Bool, _ catalogue: Catalogue) -> String {
        guard nearby else { return catalogue.text(.rpStateAway) }
        return switch console.presence {
        case .on: catalogue.text(.rpStateOn)
        case .resting: catalogue.text(.rpStateResting)
        case .notNearby: catalogue.text(.rpStateNotAnswering)
        case .unknown: catalogue.text(.rpStateFound)
        }
    }

    /// A QR code of an address, one image point a module.
    private static func qrCode(for text: String) -> Image? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return Image(decorative: image, scale: 1)
    }
}

extension String {
    fileprivate var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

extension EnvironmentValues {
    /// On the Mac: sends Remote Play's sign-in and pairing to the Vision Pro
    /// and says in words how that went. Nil in the Vision Pro.
    @Entry var remotePlayHandover: (() async -> String)?
}
