// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

/// What the steady tone of the sync test video sounded like as it was played:
/// how long it lasted and every break in it. Beeps fill a tenth of each second,
/// so most dropouts fall between them unheard; a steady tone has nowhere for
/// one to hide (decided 20 Nov 2026).
public struct ToneReport: Sendable, Equatable {
    /// Seconds from the tone starting to its end, breaks included.
    public var seconds: Double
    /// Times the tone went quiet and came back.
    public var breaks: Int
    /// All the breaks together, and the longest, in milliseconds.
    public var breakMilliseconds: Double
    public var longestBreakMilliseconds: Double
    /// Times the tone leapt from one place in its wave to another with no
    /// silence between: sound skipped, or played twice.
    public var jumps: Int

    public init(seconds: Double, breaks: Int, breakMilliseconds: Double, longestBreakMilliseconds: Double, jumps: Int) {
        self.seconds = seconds
        self.breaks = breaks
        self.breakMilliseconds = breakMilliseconds
        self.longestBreakMilliseconds = longestBreakMilliseconds
        self.jumps = jumps
    }

    /// Such as "steady tone 29.9 s: 2 breaks, 11 ms in all, the longest 6 ms; 0 jumps".
    public var words: String {
        String(format: "steady tone %.1f s: %d %@, %.0f ms in all, the longest %.0f ms; %d %@",
               seconds, breaks, breaks == 1 ? "break" : "breaks", breakMilliseconds, longestBreakMilliseconds, jumps, jumps == 1 ? "jump" : "jumps")
    }
}

/// Listens to played sound, a block at a time, for the test video's steady
/// tone. Nothing here allocates, so it can run where the sound is played.
///
/// A tone is steady once it has sounded for `steadyFrames` without a break,
/// which a tenth-of-a-second beep never does. From then, a break is the sound
/// staying under a quarter of the tone's level for `breakFrames` or more, far
/// longer than a 1 kHz wave spends near zero. A break that lasts `endFrames`
/// is the tone's end, not a break.
public struct ToneWatch: Sendable {
    static let rate = SoundStreamFormat.sampleRate
    /// 1.5 s of tone before it counts as the steady one.
    static let steadyFrames = 72_000
    /// 0.5 ms of quiet is a break.
    static let breakFrames = 24
    /// A second of quiet ends the tone.
    static let endFrames = 48_000
    /// A jump is the wave bending far more sharply than a 1 kHz tone can: the
    /// change in its slope from one sample to the next is a sixtieth of its
    /// level at most, and a leap to another place in the wave bends it by up to
    /// a quarter. A tenth of the level is taken as a jump.
    static let jumpShare: Float = 0.1

    private var level: Float = 0
    private var last: Float = 0
    private var lastBut: Float = 0
    /// Frames of sound in a row with no break, while waiting for a steady tone.
    private var soundingFrames = 0
    private var quietFrames = 0
    private var inTone = false
    private var toneFrames = 0
    private var breaks = 0
    private var breakFrames = 0
    private var longestBreak = 0
    private var jumps = 0
    /// Frames since the last jump, so one leap that rings isn't counted twice.
    private var sinceJump = 0
    /// Where in the tone the last jump was counted.
    private var jumpWasAt = 0

    public init() {}

    /// The sound going quiet was counted as a jump a moment ago: it wasn't one.
    private mutating func takeBackJumpBeforeQuiet() {
        if jumps > 0, toneFrames - jumpWasAt <= quietFrames + 8 { jumps -= 1 }
    }

    /// True while a steady tone is being heard.
    public var isHearingTone: Bool { inTone }

    /// Takes the next played samples. A report when a tone has just ended.
    public mutating func feed(_ samples: UnsafeBufferPointer<Float>) -> ToneReport? {
        var report: ToneReport?
        for sample in samples {
            let size = abs(sample)
            // The tone's level: up at once, down slowly, so breaks don't lower it.
            level = max(size, level * 0.999_98)
            let quiet = size < level * 0.25 || level < 0.000_5
            // The wave bending too sharply, wherever in it that falls. Going
            // quiet bends it as well, so a jump just before a break, or before
            // the tone's end, is taken back below.
            if inTone, quietFrames < Self.breakFrames, sinceJump > 48, abs(sample - 2 * last + lastBut) > level * Self.jumpShare {
                jumps += 1
                sinceJump = 0
                jumpWasAt = toneFrames
            }
            if quiet { quietFrames += 1 } else {
                if inTone, quietFrames >= Self.breakFrames {
                    breaks += 1
                    breakFrames += quietFrames
                    longestBreak = max(longestBreak, quietFrames)
                    takeBackJumpBeforeQuiet()
                    // The wave bends where the sound comes back, too.
                    sinceJump = 0
                } else if !inTone, quietFrames >= Self.breakFrames {
                    soundingFrames = 0
                }
                quietFrames = 0
            }
            sinceJump += 1
            lastBut = last
            last = sample
            if inTone {
                toneFrames += 1
                if quietFrames >= Self.endFrames {
                    takeBackJumpBeforeQuiet()
                    // The quiet that ended it isn't part of it.
                    report = ToneReport(
                        seconds: Double(toneFrames - quietFrames) / Self.rate,
                        breaks: breaks,
                        breakMilliseconds: Double(breakFrames) * 1_000 / Self.rate,
                        longestBreakMilliseconds: Double(longestBreak) * 1_000 / Self.rate,
                        jumps: jumps
                    )
                    inTone = false
                    soundingFrames = 0
                    level = 0
                }
            } else {
                soundingFrames += quiet ? 0 : 1
                // A wave's own moments near zero are quiet too: count them in.
                if quiet, quietFrames < Self.breakFrames, soundingFrames > 0 { soundingFrames += 1 }
                if soundingFrames >= Self.steadyFrames {
                    inTone = true
                    toneFrames = soundingFrames
                    breaks = 0
                    breakFrames = 0
                    longestBreak = 0
                    jumps = 0
                    sinceJump = 0
                    jumpWasAt = 0
                }
            }
        }
        return report
    }
}
