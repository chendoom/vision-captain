// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import VisionHDMICore

/// The capture viewer's diary on this Vision Pro (see `Diary`), saved at each
/// line so it's still there after the app closes or stops.
@MainActor
@Observable
final class ViewerDiary {
    private(set) var diary: Diary
    @ObservationIgnored private let fileURL: URL

    init(fileURL: URL = CatalogueStore.defaultDirectory.appending(path: "viewer-diary.txt")) {
        self.fileURL = fileURL
        diary = Diary(saved: (try? String(contentsOf: fileURL, encoding: .utf8)) ?? "")
    }

    func note(_ text: String) {
        diary.add(text)
        #if DEBUG
        print("diary:", text)
        #endif
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? diary.saved.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// For the capture queue and the sound's reporter.
    nonisolated func noteFromAnywhere(_ text: String) {
        Task { @MainActor in self.note(text) }
    }

    /// The file a tester shares, with a heading saying which app and headset it came from.
    func sharedFile() -> URL? {
        let url = FileManager.default.temporaryDirectory.appending(path: "Vision Captain logs.txt")
        let info = Bundle.main.infoDictionary
        let app = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let text = diary.shared(app: app, system: "visionOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)", model: Self.model)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    /// The headset's model ID, such as RealityDevice17,1.
    private static var model: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
