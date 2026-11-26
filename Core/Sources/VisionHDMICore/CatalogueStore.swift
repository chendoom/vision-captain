// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Observation

/// Where the live catalogue is read from. This is data only: never scripts,
/// code, or anything that switches on hidden features (App Review guideline 2.5.2).
public enum CatalogueSource {
    /// The repository doesn't exist yet, so a 404 here is normal and stays quiet.
    public static let remoteURL = URL(string: "https://raw.githubusercontent.com/chendoom/vision-hdmi-data/main/v2.json")!
}

/// Which copy of the catalogue is in use.
/// Which app reads the catalogue. Its words are written for the Mac, and the
/// Vision Pro reads "this Mac" as "your Mac".
public enum CatalogueReader: Sendable, Equatable {
    case mac, headset
}

public enum CatalogueOrigin: Sendable, Equatable {
    case builtIn, downloaded
}

/// Why a downloaded file wasn't used. These never reach the person.
public enum CatalogueRejection: Error, Sendable, Equatable {
    case tooLarge, undecodable, unsupportedSchema, notNewer, insecureLink
    /// It decodes, but what it says can't be used: empty, or out of range.
    case unusableContent
}

/// What a refresh did. Useful to tests and debug output, not shown to the person.
public enum CatalogueRefreshOutcome: Sendable, Equatable {
    case updated(catalogueVersion: Int)
    /// The server says the file hasn't changed.
    case notModified
    /// A file arrived and wasn't used.
    case rejected(CatalogueRejection)
    /// No file arrived: 404, timeout or offline.
    case unavailable
    case skippedTurnedOff
    case skippedNotDue
    case skippedAlreadyRunning
}

/// The checks a catalogue must pass before it's used.
enum CatalogueValidator {
    /// A file must be under this size.
    static let maximumBytes = 1_000_000

    private struct Header: Decodable {
        let schemaVersion: Int
        let catalogueVersion: Int
    }

    /// The parts of the file as written, before unknown routes are skipped and
    /// before test settings are held in range.
    private struct RawFile: Decodable {
        struct RouteID: Decodable {
            let id: String
        }

        let routes: [RouteID]
        let networkTest: [String: Double]
        let testSettings: [String: [String: Double]]?
    }

    /// - Parameter currentVersion: When set, the file must be newer than this.
    static func validate(_ data: Data, newerThan currentVersion: Int?) throws(CatalogueRejection) -> Catalogue {
        guard data.count < maximumBytes else { throw .tooLarge }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw .undecodable }
        guard header.schemaVersion == Catalogue.supportedSchemaVersion else { throw .unsupportedSchema }
        if let currentVersion, header.catalogueVersion <= currentVersion { throw .notNewer }
        let catalogue: Catalogue
        do {
            catalogue = try Catalogue.decode(data)
        } catch is InsecureCatalogueLink {
            throw .insecureLink
        } catch {
            throw .undecodable
        }
        guard contentProblems(in: catalogue, from: data).isEmpty else { throw .unusableContent }
        return catalogue
    }

    /// Everything wrong with a decoded file. Empty means it's safe to use.
    static func contentProblems(in catalogue: Catalogue, from data: Data) -> [String] {
        guard let raw = try? JSONDecoder().decode(RawFile.self, from: data) else {
            return ["Test settings must be numbers"]
        }
        var problems = catalogue.contentProblems(routeIDsInFile: Set(raw.routes.map(\.id)))
        problems += outOfRange(raw.networkTest, limits: NetworkTestPlan.limits, section: "networkTest")
        for (section, limits) in TestSettings.limits {
            problems += outOfRange(raw.testSettings?[section] ?? [:], limits: limits, section: section)
        }
        return problems
    }

    private static func outOfRange(_ values: [String: Double], limits: [String: ClosedRange<Double>], section: String) -> [String] {
        limits.compactMap { key, range in
            guard let value = values[key], !range.contains(value) else { return nil }
            return "\(section).\(key) is out of range"
        }
    }
}

/// Keeps the newest valid catalogue. It loads straight away and works offline,
/// then checks GitHub in the background at most once a day.
///
/// Fetches are a plain anonymous GET with no identifiers. Anything that goes
/// wrong keeps what the app already has, and is never shown to the person.
@MainActor
@Observable
public final class CatalogueStore {
    /// The catalogue to use everywhere.
    public private(set) var catalogue: Catalogue
    public private(set) var origin: CatalogueOrigin
    public private(set) var isRefreshing = false
    public private(set) var lastCheck: Date?
    /// True once GitHub has answered with the file, which proves the repository
    /// exists. Until it does, links into it would only lead to a 404.
    public private(set) var sourceIsLive: Bool

    /// The setting to turn off background checks. On by default, and remembered.
    public var updateChecksEnabled: Bool {
        didSet { saveState() }
    }

    @ObservationIgnored private var etag: String?
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let remoteURL: URL
    @ObservationIgnored private let timeout: TimeInterval
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let reader: CatalogueReader

    /// Application Support, used unless a test passes another folder.
    public static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "VisionHDMI", directoryHint: .isDirectory)
    }

    /// A session that sends nothing beyond the request: no cookies, no cache and no saved credentials.
    public nonisolated static func anonymousConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        return configuration
    }

    public init(
        directory: URL? = nil,
        session: URLSession? = nil,
        remoteURL: URL = CatalogueSource.remoteURL,
        timeout: TimeInterval = 5,
        reader: CatalogueReader = .mac,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let directory = directory ?? Self.defaultDirectory
        self.directory = directory
        self.session = session ?? URLSession(configuration: Self.anonymousConfiguration())
        self.remoteURL = remoteURL
        self.timeout = timeout
        self.now = now
        self.reader = reader

        var state = Self.loadState(in: directory)
        var chosen = reader == .headset ? Catalogue.builtInSeenFromHeadset : Catalogue.builtIn
        var origin = CatalogueOrigin.builtIn
        if let data = try? Data(contentsOf: Self.cacheURL(in: directory)),
           let cached = try? CatalogueValidator.validate(data, newerThan: nil) {
            if cached.catalogueVersion > chosen.catalogueVersion {
                chosen = Self.read(cached, from: data, by: reader)
                origin = .downloaded
            }
        } else {
            // With no usable file, a "not modified" reply would leave nothing to read.
            state.etag = nil
        }
        catalogue = chosen
        self.origin = origin
        etag = state.etag
        lastCheck = state.lastCheck
        sourceIsLive = state.sourceIsLive ?? false
        updateChecksEnabled = state.updateChecksEnabled
    }

    /// Plain text for the screen: "Guidance updated 1 Nov" or "Using built-in guidance".
    public var statusLine: String {
        switch origin {
        case .builtIn:
            catalogue.wording.guidanceBuiltIn
        case .downloaded:
            catalogue.wording.guidanceUpdated.replacingOccurrences(of: "{value}", with: Self.shortDate(catalogue.updatedOn))
        }
    }

    /// Call this after launch, without waiting on it for anything visible. It
    /// fetches at most once a day, and not at all if checks are turned off. A
    /// check that got no answer, such as with no internet, doesn't count as
    /// the day's, so the next launch checks again.
    @discardableResult
    public func refreshIfDue() async -> CatalogueRefreshOutcome {
        guard updateChecksEnabled else { return .skippedTurnedOff }
        if let lastCheck {
            let elapsed = now().timeIntervalSince(lastCheck)
            if elapsed >= 0, elapsed < 24 * 60 * 60 { return .skippedNotDue }
        }
        return await fetch()
    }

    /// For the Refresh button. The person asked, so this fetches even when
    /// background checks are off or one ran today.
    @discardableResult
    public func refresh() async -> CatalogueRefreshOutcome {
        await fetch()
    }

    private func fetch() async -> CatalogueRefreshOutcome {
        guard !isRefreshing else { return .skippedAlreadyRunning }
        isRefreshing = true
        defer { isRefreshing = false }

        // Kept in memory while it runs, and saved only once something answered,
        // so quitting part-way doesn't count as the day's check either.
        let checkBefore = lastCheck
        lastCheck = now()

        var request = URLRequest(url: remoteURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("VisionHDMI", forHTTPHeaderField: "User-Agent")
        // Without this, the system adds the person's own languages.
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let result = await Self.download(request, session: session, timeout: timeout, newerThan: catalogue.catalogueVersion)
        switch result {
        case .accepted(let accepted, let data, let newTag):
            let saved = await Self.saveFile(data, to: Self.cacheURL(in: directory))
            catalogue = Self.read(accepted, from: data, by: reader)
            origin = .downloaded
            // A tag for a file that wasn't saved would make the server say "not
            // modified" after a relaunch, and the update would be missed.
            etag = saved ? newTag : nil
            sourceFound()
            return .updated(catalogueVersion: accepted.catalogueVersion)
        case .notModified:
            sourceFound()
            return .notModified
        case .rejected(let reason):
            sourceFound()
            return .rejected(reason)
        case .unavailable:
            saveState()
            return .unavailable
        case .noAnswer:
            lastCheck = checkBefore
            return .unavailable
        }
    }

    /// The catalogue as `reader` reads it, from the file it came from.
    private static func read(_ catalogue: Catalogue, from data: Data, by reader: CatalogueReader) -> Catalogue {
        guard reader == .headset else { return catalogue }
        return (try? Catalogue.decode(Catalogue.seenFromHeadset(data))) ?? catalogue
    }

    private func sourceFound() {
        sourceIsLive = true
        saveState()
    }

    // MARK: Off the main actor

    private enum Download: Sendable {
        case accepted(Catalogue, Data, etag: String?)
        case notModified
        case rejected(CatalogueRejection)
        /// The server answered with no file, such as a 404.
        case unavailable
        /// Nothing answered: offline, or out of time.
        case noAnswer
    }

    /// Runs off the main actor, and gives up after `timeout` whatever the network does.
    private nonisolated static func download(_ request: URLRequest, session: URLSession, timeout: TimeInterval, newerThan version: Int) async -> Download {
        await withTaskGroup(of: Download.self) { group in
            group.addTask {
                await attempt(request, session: session, newerThan: version)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return .noAnswer
            }
            let first = await group.next() ?? .noAnswer
            group.cancelAll()
            return first
        }
    }

    private nonisolated static func attempt(_ request: URLRequest, session: URLSession, newerThan version: Int) async -> Download {
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { return .unavailable }
            if http.statusCode == 304 { return .notModified }
            guard http.statusCode == 200 else { return .unavailable }
            guard http.expectedContentLength < CatalogueValidator.maximumBytes else { return .rejected(.tooLarge) }

            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                // The stated length can be missing or wrong, so count as well.
                if data.count >= CatalogueValidator.maximumBytes { return .rejected(.tooLarge) }
            }
            do {
                let catalogue = try CatalogueValidator.validate(data, newerThan: version)
                return .accepted(catalogue, data, etag: http.value(forHTTPHeaderField: "ETag"))
            } catch {
                return .rejected(error)
            }
        } catch {
            return .noAnswer
        }
    }

    /// False if the file couldn't be written.
    private nonisolated static func saveFile(_ data: Data, to url: URL) async -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    // MARK: Saved state

    private struct SavedState: Codable {
        var etag: String?
        var lastCheck: Date?
        var updateChecksEnabled = true
        var sourceIsLive: Bool?
    }

    private static func cacheURL(in directory: URL) -> URL {
        directory.appending(path: "catalogue.json")
    }

    private static func stateURL(in directory: URL) -> URL {
        directory.appending(path: "catalogue-state.json")
    }

    private static func loadState(in directory: URL) -> SavedState {
        guard let data = try? Data(contentsOf: stateURL(in: directory)),
              let state = try? JSONDecoder().decode(SavedState.self, from: data) else {
            return SavedState()
        }
        return state
    }

    private func saveState() {
        let state = SavedState(etag: etag, lastCheck: lastCheck, updateChecksEnabled: updateChecksEnabled, sourceIsLive: sourceIsLive)
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: Self.stateURL(in: directory), options: .atomic)
    }

    /// `2026-11-01` becomes `1 Nov`. Anything else is shown as it stands.
    private static func shortDate(_ isoDate: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: isoDate) else { return isoDate }
        let printer = DateFormatter()
        printer.locale = Locale(identifier: "en_GB")
        printer.timeZone = TimeZone(identifier: "UTC")
        printer.dateFormat = "d MMM"
        return printer.string(from: date)
    }
}
