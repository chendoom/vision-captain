// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import RemotePlayKit
import VisionHDMICore

/// Where Remote Play notes what happened, for finding faults: sign-in,
/// pairing, starting and how sessions ended. Never codes, keys or tokens.
struct RemotePlayLog: Sendable {
    /// Takes one line, from any thread.
    var write: @Sendable (String) -> Void

    func callAsFunction(_ line: String) { write(line) }

    /// The apps' log: the standard output and a file that starts again when it grows.
    static let file = RemotePlayLog { line in
        let stamped = "\(Date().formatted(.iso8601)) \(line)\n"
        logQueue.async {
            FileHandle.standardOutput.write(Data(stamped.utf8))
            try? FileManager.default.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: logFile) {
                defer { try? handle.close() }
                // Start again past about 200 KB rather than grow for ever.
                if (try? handle.seekToEnd()) ?? 0 > 200_000 { try? handle.truncate(atOffset: 0) }
                try? handle.write(contentsOf: Data(stamped.utf8))
            } else {
                try? Data(stamped.utf8).write(to: logFile)
            }
        }
    }

    static let logFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("VisionHDMI/remote-play-log.txt")

    /// Lines come from the main actor and from the core's threads. They are
    /// written one at a time, in order, off the thread that noted them.
    private static let logQueue = DispatchQueue(label: "dev.chendoom.visioncaptain.remote-play-log", qos: .utility)
}

/// The core's saved text in the Keychain, under a service of its own. The
/// core saves from its own threads, so this is tied to no actor.
struct RemotePlayKeychain: Sendable {
    var store: any PairingKeyStore
    var log: RemotePlayLog

    /// The apps' own: the Keychain, and the apps' log.
    static let shared = RemotePlayKeychain(store: KeychainKeyStore(service: "dev.chendoom.visioncaptain.remote-play"), log: .file)

    var savedText: String? {
        (try? store.allKeys())?.first { $0.id == "saved" }.map { String(decoding: $0.key, as: UTF8.self) }
    }

    func save(_ text: String) {
        do {
            try store.save(StoredPairingKey(id: "saved", key: Data(text.utf8)))
        } catch {
            // A new pairing or a refreshed sign-in would be gone at the next
            // launch. The text itself is never logged.
            let status = (error as? KeychainError).map { " (\($0.status))" } ?? ""
            log("Couldn't save Remote Play's sign-in and pairings to the Keychain\(status)")
        }
    }

    /// Loading and saving, as the core takes them.
    var savedState: RemotePlaySavedState { RemotePlaySavedState(load: { savedText }, save: { save($0) }) }
}
