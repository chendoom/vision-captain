// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import VisionHDMICore

/// What's kept between launches. Answers and results are this headset's own.
/// `macFacts` is the last that was heard from the paired Mac, so advice still
/// works while the Mac is asleep.
struct SavedSetup: Codable {
    var answers = PersonAnswers()
    var testResults = TestResults()
    var macFacts: SetupFacts?
    /// The platform last chosen, as a `PlayTarget` raw value.
    var lastPlatform: String?
    /// What the platform screen shows. See `ScreenState`.
    var screen: ScreenState?
    /// The Mac's connection when the network result arrived, so a result from
    /// before it changed counts as out of date, as on the Mac.
    var networkTestedOn: String?
    var networkTestedAt: Date?
    /// Game controllers that have connected to this Vision Pro, so one that's
    /// off can be told to turn on rather than to pair.
    var knownControllers: [ControllerFact]?
    /// Where the capture viewer's sound plays, as a `CaptureSoundOutput` raw
    /// value. Nil is the Vision Pro, the default, until the person picks another.
    var soundOutput: String?
    /// The capture viewer's sound tests. Nil is the default, what ships.
    var soundLab: SoundLab?
    /// Where the sound's two points were moved to by hand. Nil is the picture's edges.
    var soundSpread: SoundSpread?
    /// How the viewer's picture and screen were last set. Nil is everything at its start.
    var viewerLook: ViewerLook?

    @MainActor private static var fileURL: URL {
        CatalogueStore.defaultDirectory.appending(path: "headset-setup.json")
    }

    /// A missing or unreadable file starts fresh, which is the same as a new person.
    @MainActor static func load() -> SavedSetup {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode(SavedSetup.self, from: data) else {
            return SavedSetup()
        }
        return saved
    }

    @MainActor func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        let url = Self.fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
