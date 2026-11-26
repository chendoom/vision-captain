// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import VCRemotePlay

/// Where the core's saved text lives between runs: the consoles, the people
/// who play and the pairing keys. The apps keep it in the Keychain.
public struct RemotePlaySavedState: Sendable {
    public var load: @Sendable () -> String?
    public var save: @Sendable (String) -> Void

    public init(load: @escaping @Sendable () -> String?, save: @escaping @Sendable (String) -> Void) {
        self.load = load
        self.save = save
    }

    /// Kept nowhere: everything is forgotten when the app quits. For tests.
    public static let forgotten = RemotePlaySavedState(load: { nil }, save: { _ in })
}

/// The person who plays, known by their PlayStation account's number.
public struct RemotePlayPlayer: Hashable, Sendable {
    public var account: UInt64
    public init(account: UInt64) { self.account = account }
}

/// How pairing with a console went.
public enum RemotePlayPairResult: String, Sendable {
    case paired
    case coreClosed, unknownPlayer, unknownConsole
    /// The code isn't eight digits.
    case invalidCode
    case unreachable
    /// The console said no: most often a wrong or expired code, or a
    /// different account to the one signed in on the console.
    case refused
    case timedOut, cancelled, busy
    /// Remote Play is switched off in the console's settings.
    case remotePlayDisabled
    case failed

    init(_ result: vcrp_pair_result) {
        switch result {
        case VCRP_PAIR_PAIRED: self = .paired
        case VCRP_PAIR_CORE_CLOSED: self = .coreClosed
        case VCRP_PAIR_UNKNOWN_PLAYER: self = .unknownPlayer
        case VCRP_PAIR_UNKNOWN_CONSOLE: self = .unknownConsole
        case VCRP_PAIR_INVALID_CODE: self = .invalidCode
        case VCRP_PAIR_UNREACHABLE: self = .unreachable
        case VCRP_PAIR_REFUSED: self = .refused
        case VCRP_PAIR_TIMED_OUT: self = .timedOut
        case VCRP_PAIR_CANCELLED: self = .cancelled
        case VCRP_PAIR_BUSY: self = .busy
        case VCRP_PAIR_REMOTE_PLAY_DISABLED: self = .remotePlayDisabled
        default: self = .failed
        }
    }
}

/// A console on the player's PlayStation account, as PlayStation Network lists it.
public struct RemotePlayAccountConsole: Identifiable, Hashable, Sendable {
    /// Its id on the account.
    public var id: String
    public var name: String
    public var isPS5: Bool
    /// Whether Remote Play is switched on in the console's settings.
    public var remotePlayEnabled: Bool
}

/// How open the network is to connections from outside, which playing away
/// from home depends on.
public enum RemotePlayNATType: Int, Sendable {
    case open = 1
    /// The usual kind at home. Fine.
    case moderate = 2
    /// Can stop play away from home.
    case strict = 3
}

/// Holds the app's saved-state closures for the C callback. One is kept for
/// each time the core is opened and never let go: a core that has been closed
/// may still be finishing on another thread.
private final class SavedStateBox: Sendable {
    let state: RemotePlaySavedState
    init(_ state: RemotePlaySavedState) { self.state = state }
}

extension RemotePlay {
    /// Opens the core once for the process, giving it back what it saved
    /// before and keeping what it saves from now on. Safe to call again; the
    /// first call's `saved` stays in use. False when the core could not open.
    @discardableResult
    public static func open(directory: URL = defaultDirectory, saved: RemotePlaySavedState) -> Bool {
        // Already open: the first call's `saved` stays in use, and nothing new is kept.
        if vcrp_is_open() { return true }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let box = Unmanaged.passRetained(SavedStateBox(saved))
        let text = saved.load()
        let opened = vcrp_open_saved(
            directory.path, text,
            { text, context in
                guard let text, let context else { return }
                Unmanaged<SavedStateBox>.fromOpaque(context).takeUnretainedValue().state.save(String(cString: text))
            }, box.toOpaque())
        if !opened { box.release() }
        return opened
    }

    /// Every console the core knows, paired, saved or only seen, whether or
    /// not it is answering now, in name order.
    public static var knownConsoles: [RemotePlayConsole] {
        final class Box { var consoles: [RemotePlayConsole] = [] }
        let box = Box()
        vcrp_known_consoles(
            { console, context in
                guard let console, let context else { return }
                Unmanaged<Box>.fromOpaque(context).takeUnretainedValue().consoles.append(RemotePlayConsole(console.pointee))
            }, Unmanaged.passUnretained(box).toOpaque())
        return box.consoles.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    /// Whether the player is signed in to PlayStation Network now, which
    /// playing away from home and pairing without a code need.
    public static func isSignedIn(_ player: RemotePlayPlayer) -> Bool { vcrp_player_signed_in(player.account) }

    /// Signs a player out and forgets them. Pairings stay with their consoles.
    @discardableResult
    public static func remove(_ player: RemotePlayPlayer) -> Bool { vcrp_remove_player(player.account) }

    /// The PS5s on a signed-in player's PlayStation account, or nil when
    /// PlayStation Network didn't answer or the player isn't signed in.
    public static func accountConsoles(of player: RemotePlayPlayer) async -> [RemotePlayAccountConsole]? {
        await detached {
            final class Box { var consoles: [RemotePlayAccountConsole] = [] }
            let box = Box()
            let answered = vcrp_account_consoles(
                player.account,
                { console, context in
                    guard let console = console?.pointee, let context else { return }
                    Unmanaged<Box>.fromOpaque(context).takeUnretainedValue().consoles.append(
                        RemotePlayAccountConsole(
                            id: fieldText(console.device_uid), name: fieldText(console.name), isPS5: console.is_ps5,
                            remotePlayEnabled: console.remote_play_enabled))
                }, Unmanaged.passUnretained(box).toOpaque())
            return answered ? box.consoles : nil
        }
    }

    /// Pairs with a console on the player's account through PlayStation
    /// Network: no code, and from anywhere. It can take a minute or so.
    public static func pairOverInternet(_ player: RemotePlayPlayer, console: RemotePlayAccountConsole) async -> RemotePlayPairResult {
        await detached {
            var raw = vcrp_account_console()
            func fill<T>(_ field: inout T, _ text: String) {
                withUnsafeMutableBytes(of: &field) { bytes in
                    let utf8 = Array(text.utf8.prefix(bytes.count - 1))
                    bytes.copyBytes(from: utf8)
                    bytes[utf8.count] = 0
                }
            }
            fill(&raw.device_uid, console.id)
            fill(&raw.name, console.name)
            raw.is_ps5 = console.isPS5
            raw.remote_play_enabled = console.remotePlayEnabled
            return RemotePlayPairResult(vcrp_pair_over_internet(player.account, &raw))
        }
    }

    /// Works out how open the network is to connections from outside. It
    /// takes some seconds. Nil when it couldn't be worked out.
    public static func natType() async -> RemotePlayNATType? {
        await detached { RemotePlayNATType(rawValue: Int(vcrp_nat_type())) }
    }

    /// Closes the core so it can be opened again with other saved text. No
    /// search or session may be running.
    public static func close() { vcrp_close() }

    /// Joins two saved texts, such as this device's and one handed over by
    /// the Mac. Where both hold the same person, console or pairing, the
    /// incoming one wins.
    public static func merging(saved mine: String?, with incoming: String) -> String {
        let heading = "vision-captain-remote-play 1"
        func records(_ text: String?) -> [(key: String, line: String)] {
            guard let text else { return [] }
            let lines = text.split(separator: "\n").map(String.init)
            guard lines.first == heading else { return [] }
            return lines.dropFirst().compactMap { line in
                let fields = line.split(separator: " ")
                guard let kind = fields.first, fields.count >= 2 else { return nil }
                // A person is one record whether signed in ("psn") or known by id alone ("home").
                let who = kind == "psn" || kind == "home" ? "person" : String(kind)
                let key = kind == "pairing" && fields.count >= 3 ? "\(who) \(fields[1]) \(fields[2])" : "\(who) \(fields[1])"
                return (key, line)
            }
        }
        let theirs = records(incoming)
        let replaced = Set(theirs.map(\.key))
        let kept = records(mine).filter { !replaced.contains($0.key) }
        // People first, then consoles, then pairings, as the core writes them.
        let order = ["psn": 0, "home": 1, "console": 2, "pairing": 3]
        let lines = (kept + theirs).map(\.line).enumerated().sorted { a, b in
            let ka = order[String(a.element.prefix { $0 != " " })] ?? 9
            let kb = order[String(b.element.prefix { $0 != " " })] ?? 9
            return (ka, a.offset) < (kb, b.offset)
        }.map(\.element)
        return ([heading] + lines).joined(separator: "\n") + "\n"
    }

    /// Adds the person who plays by their PlayStation account id: its number,
    /// or the base64 text other Remote Play apps show. No sign-in to
    /// PlayStation Network. Nil when the id or name can't be used.
    public static func addPlayer(accountID: String, name: String) -> RemotePlayPlayer? {
        let account = vcrp_add_player(accountID.trimmingCharacters(in: .whitespacesAndNewlines), name)
        return account == 0 ? nil : RemotePlayPlayer(account: account)
    }

    /// The person added on an earlier run, if any.
    public static var player: RemotePlayPlayer? {
        let account = vcrp_first_player()
        return account == 0 ? nil : RemotePlayPlayer(account: account)
    }

    /// Pairs the player with a console the search has seen, using the
    /// eight-digit code from the console's Settings > System > Remote Play >
    /// Link Device.
    public static func pair(_ player: RemotePlayPlayer, consoleID: String, code: String) async -> RemotePlayPairResult {
        let digits = code.filter(\.isNumber)
        return await detached { RemotePlayPairResult(vcrp_pair(player.account, consoleID, digits)) }
    }

    /// Wakes a paired console from rest mode and waits, up to about 25
    /// seconds, until it is on.
    public static func wake(_ player: RemotePlayPlayer, consoleID: String) async -> Bool {
        await detached { vcrp_wake(player.account, consoleID) }
    }

    /// Forgets a console and its pairing.
    @discardableResult
    public static func forget(consoleID: String) -> Bool { vcrp_forget_console(consoleID) }

    /// Runs one of the core's blocking calls on a thread of its own, so it
    /// never holds up Swift's shared threads.
    static func detached<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            let thread = Thread { continuation.resume(returning: work()) }
            thread.name = "Remote Play call"
            thread.start()
        }
    }
}

/// The text in one of the bridge's fixed-size fields, up to its zero byte.
private func fieldText<Field>(_ field: Field) -> String {
    withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
}
