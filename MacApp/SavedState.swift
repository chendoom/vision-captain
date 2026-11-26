// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import VisionHDMICore

/// What survives between launches. Detected facts aren't saved, because they're
/// read fresh each time. The headset's facts are, so routes that need a headset
/// stay open when it isn't connected right now.
struct SavedState: Codable, Equatable {
    /// True once the two apps have connected.
    var hasFinishedSetup = false
    var answers = PersonAnswers()
    var testResults = TestResults()
    var lastHeadset: HeadsetFacts?
    /// How this Mac was connected when the network result was measured.
    var networkResultConnection: NetworkResultConnection?
    /// Every test's past runs, with the setup each ran on.
    var testHistory = TestHistory()
    /// What changed, and what each change did to each platform.
    var changeLog = ChangeLog()
    /// The platform last chosen, as a `PlayTarget` raw value.
    var lastPlatform: String?
    /// What the platform screen shows. See `ScreenState`.
    var screen: ScreenState?
    /// Every controller seen connected to this Mac, so one that's off can be
    /// told apart from none. The sandbox hides the Mac's own Bluetooth list.
    var knownControllers: [ControllerFact]?

    init() {}

    // A file from an older build must still load when fields are added.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasFinishedSetup = try c.decodeIfPresent(Bool.self, forKey: .hasFinishedSetup) ?? false
        answers = try c.decodeIfPresent(PersonAnswers.self, forKey: .answers) ?? PersonAnswers()
        testResults = try c.decodeIfPresent(TestResults.self, forKey: .testResults) ?? TestResults()
        lastHeadset = try c.decodeIfPresent(HeadsetFacts.self, forKey: .lastHeadset)
        networkResultConnection = try c.decodeIfPresent(NetworkResultConnection.self, forKey: .networkResultConnection)
        // History is a nice-to-have: a damaged one never costs the rest of the file.
        testHistory = (try? c.decodeIfPresent(TestHistory.self, forKey: .testHistory)) ?? TestHistory()
        changeLog = (try? c.decodeIfPresent(ChangeLog.self, forKey: .changeLog)) ?? ChangeLog()
        lastPlatform = try c.decodeIfPresent(String.self, forKey: .lastPlatform)
        screen = try? c.decodeIfPresent(ScreenState.self, forKey: .screen)
        knownControllers = try? c.decodeIfPresent([ControllerFact].self, forKey: .knownControllers)
    }
}

/// Ties a network result to the Mac connection it was measured on, using
/// `macConnectionKey`. A result from a different connection is out of date.
struct NetworkResultConnection: Codable, Equatable {
    var measuredOn: Date
    var macKey: String
}

/// One JSON file in Application Support, next to the saved catalogue.
struct StateFile {
    let url: URL

    @MainActor
    static var standard: StateFile {
        StateFile(url: CatalogueStore.defaultDirectory.appending(path: "mac-state.json"))
    }

    /// A missing or damaged file gives a fresh start rather than an error.
    func load() -> SavedState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(SavedState.self, from: data) else {
            return SavedState()
        }
        return state
    }

    func save(_ state: SavedState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
