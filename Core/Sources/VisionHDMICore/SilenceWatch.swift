// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
/// Notices when the sound that arrives is nothing but silence. A capture
/// stick that can't read the console's signal, such as one sent at 120 Hz,
/// still sends sound: all of it silent, while both apps say the sound is
/// playing (found in play, 26 Nov 2026, and "a few times" before).
///
/// A quiet moment in a game is silence too, so it takes `reportsToSay`
/// reports in a row with sound arriving and none of it above `quietLevel`.
public struct SilenceWatch: Sendable, Equatable {
    /// The loudest sample that still counts as silence, of 32,768: a stick with no sound gives noise of a few steps.
    public static let quietLevel = 12
    /// Silent reports in a row before it is said: fifteen seconds of five-second reports.
    public static let reportsToSay = 3

    private var silentReports = 0
    private var reportsWithSound = 0
    public private(set) var isSilent = false
    /// Reports with sound arriving before the first one that wasn't silent,
    /// that one included: 1 when the game's sound came at once. Nil until
    /// then. A capture stick can send silence for a while after it starts,
    /// then the game's sound by itself (found in play, 26 Nov 2026); this
    /// measures how long, for the diary.
    public private(set) var reportsToFirstSound: Int?
    /// When `isSilent` last went false: how many silent reports in a row it ended.
    public private(set) var endedSilentReports = 0

    public init() {}

    /// Takes one report: frames that arrived, and the loudest sample among
    /// them. True when `isSilent` has just changed.
    public mutating func take(receivedFrames: Int, peak: Int) -> Bool {
        let was = isSilent
        if receivedFrames > 0 { reportsWithSound += 1 }
        if receivedFrames > 0, peak <= Self.quietLevel {
            silentReports += 1
        } else if receivedFrames > 0 {
            if reportsToFirstSound == nil { reportsToFirstSound = reportsWithSound }
            if was { endedSilentReports = silentReports }
            silentReports = 0
        } else {
            // Nothing arriving is another fault, with its own words.
            silentReports = 0
        }
        isSilent = silentReports >= Self.reportsToSay
        return isSilent != was
    }
}
