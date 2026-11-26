// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import VCRemotePlay

/// Where signing in to PlayStation Network has got to.
public enum RemotePlaySignInStep: Equatable, Sendable {
    case preparing
    /// Waiting for the person to open the address on any device (a QR code
    /// of it works) or type the code on Sony's page, and approve.
    case awaitingApproval(address: String, code: String)
    case signingIn
}

/// Why signing in ended without a player. The raw values are the core's
/// `SignInErrorKind`.
public enum RemotePlaySignInError: Int, Error, Sendable {
    case coreClosed = -1
    case invalidRequest, cancelled, transport, rejected, rateLimited, unavailable, malformed
    /// Refused on Sony's page.
    case declined
    case verificationRequired
    /// Every code ran out before it was approved.
    case expired
    /// Sony changed its sign-in page, so the core couldn't read it.
    case layoutChanged
}

private final class SignInRun: @unchecked Sendable {
    // Stopped from other threads, which the core allows. Destroyed when this
    // object goes, so not while a cancellation (which holds it) can still stop it.
    let signIn: OpaquePointer

    deinit { vcrp_sign_in_destroy(signIn) }
    let onStep: @Sendable (RemotePlaySignInStep) -> Void

    init(signIn: OpaquePointer, onStep: @escaping @Sendable (RemotePlaySignInStep) -> Void) {
        self.signIn = signIn
        self.onStep = onStep
    }

    func stop() { vcrp_sign_in_stop(signIn) }

    func run(deviceName: String) -> Result<RemotePlayPlayer, RemotePlaySignInError> {
        var error: Int32 = -1
        let account = vcrp_sign_in_run(
            signIn, deviceName,
            { step, address, code, context in
                guard let context else { return }
                let run = Unmanaged<SignInRun>.fromOpaque(context).takeUnretainedValue()
                switch step {
                case VCRP_SIGN_IN_PREPARING: run.onStep(.preparing)
                case VCRP_SIGN_IN_AWAITING_APPROVAL:
                    run.onStep(
                        .awaitingApproval(
                            address: address.map { String(cString: $0) } ?? "", code: code.map { String(cString: $0) } ?? ""))
                case VCRP_SIGN_IN_SIGNING_IN: run.onStep(.signingIn)
                default: break
                }
            }, Unmanaged.passUnretained(self).toOpaque(), &error)
        guard account != 0 else { return .failure(RemotePlaySignInError(rawValue: Int(error)) ?? .transport) }
        return .success(RemotePlayPlayer(account: account))
    }
}

extension RemotePlay {
    /// Signs in to PlayStation Network to learn who plays: the person opens
    /// an address on any device and approves on Sony's page. It can take
    /// minutes. Cancel the task to give up.
    ///
    /// What the core learns is kept in its saved text, which the apps put in
    /// the Keychain: the account's number and online id, PlayStation
    /// Network's sign-in tokens, and each console's pairing keys.
    ///
    /// - Parameters:
    ///   - deviceName: What Sony's page calls this device, up to 64 bytes.
    ///   - onStep: Told each step, on the signing-in thread.
    public static func signIn(deviceName: String, onStep: @escaping @Sendable (RemotePlaySignInStep) -> Void) async
        -> Result<RemotePlayPlayer, RemotePlaySignInError>
    {
        guard let signIn = vcrp_sign_in_create() else { return .failure(.coreClosed) }
        let run = SignInRun(signIn: signIn, onStep: onStep)
        return await withTaskCancellationHandler {
            await detached { run.run(deviceName: deviceName) }
        } onCancel: {
            run.stop()
        }
    }

    /// The player's online id (their PlayStation name), when known.
    public static func name(of player: RemotePlayPlayer) -> String? {
        var buffer = [CChar](repeating: 0, count: 300)
        guard vcrp_player_name(player.account, &buffer, buffer.count) else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
