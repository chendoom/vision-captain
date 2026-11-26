// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// A plain-language diary of what the Vision Pro's capture viewer saw and did:
// the card found or lost, the picture size, frames dropped, heat, the sound from
// the Mac and the link to it. It stays on the headset, so a tester can read it
// there and share it when something goes wrong; nothing leaves unless they do.
//
// Only fixed wording with sizes, counts and model names goes in, never a
// person's name, a network address, a key or a pairing code. `clean` also takes
// out anything that looks like an address or an email, in case one slips in.

public struct Diary: Sendable, Equatable {
    /// The newest lines kept.
    public static let keep = 400

    public private(set) var lines: [String]

    public init(lines: [String] = []) {
        self.lines = Array(lines.suffix(Self.keep))
    }

    /// The diary as saved, one line each.
    public init(saved: String) {
        self.init(lines: saved.split(separator: "\n", omittingEmptySubsequences: true).map(String.init))
    }

    /// What's saved: one line each, oldest first.
    public var saved: String {
        lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    /// Adds a line with its time, such as "19 Nov 14:03:12  Card found: Elgato 4K X".
    public mutating func add(_ text: String, at date: Date = Date(), timeZone: TimeZone = .current) {
        let words = Self.clean(text).split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return }
        lines.append("\(Self.stamp(date, timeZone: timeZone))  \(words)")
        if lines.count > Self.keep { lines.removeFirst(lines.count - Self.keep) }
    }

    /// The file a tester shares: a heading with what it came from, then the lines.
    public func shared(app: String, system: String, model: String, at date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let heading = "Vision Captain logs. App \(app), \(system), \(model). Saved \(Self.stamp(date, timeZone: timeZone, year: true)).\n"
            + "Kept only on this Vision Pro: the newest \(Self.keep) lines, with no names, addresses, keys or codes.\n\n"
        return heading + saved
    }

    // MARK: Words

    /// The text with IP addresses, MAC addresses and emails replaced by "[removed]".
    public static func clean(_ text: String) -> String {
        patterns.reduce(text) { text, pattern in
            pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "[removed]")
        }
    }

    private static let patterns: [NSRegularExpression] = [
        // An email.
        #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
        // IPv4, with or without a port.
        #"\b(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?\b"#,
        // A hardware (MAC) address.
        #"\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b"#,
        // IPv6 with "::", as in fe80::1%en0 or 2001:db8::8a2e:370:7334.
        #"(?<![\w:])(?:[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4})*)?::(?:[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4})*)?(?:%\w+)?(?![\w:])"#,
        // IPv6 written out, with at least four colons, so a time such as 14:03:12 stays.
        #"(?<![\w:])(?:[0-9A-Fa-f]{1,4}:){4,7}[0-9A-Fa-f]{1,4}(?:%\w+)?(?![\w:])"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    static func stamp(_ date: Date, timeZone: TimeZone, year: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = timeZone
        formatter.dateFormat = year ? "d MMM yyyy HH:mm:ss" : "d MMM HH:mm:ss"
        return formatter.string(from: date)
    }
}
