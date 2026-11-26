// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Network

// While Vision HDMI is open in a Vision Pro that isn't connected, it says so on
// the local network, so the Mac shows its code only once there's someone to type
// it. A code on the Mac before the Vision Pro app is open was misleading.
//
// It's only an announcement. The listener behind it turns every connection away
// at once, so it carries nothing and accepts nothing. Its name is always
// "Vision Pro", never the device's own name, and its one TXT entry says whether
// this Vision Pro holds a saved pairing, so the Mac can give that a few seconds
// to reconnect before offering a code.

/// A Vision Pro with Vision HDMI open and not connected, as the Mac sees it.
public struct SeenHeadset: Sendable, Equatable {
    /// The Bonjour name: "Vision Pro", made unique by Bonjour when there are two.
    public let name: String
    /// True when it holds a saved pairing and will try to reconnect by itself.
    public let hasKey: Bool

    public init(name: String, hasKey: Bool) {
        self.name = name
        self.hasKey = hasKey
    }

    /// The TXT entry that says a Vision Pro holds a saved pairing.
    static let keyEntry = "key"

    static func txtRecord(hasKey: Bool) -> NWTXTRecord {
        NWTXTRecord([keyEntry: hasKey ? "1" : "0"])
    }

    /// From a browse result's name and TXT record. A missing or unknown entry
    /// counts as no saved pairing, so the Mac offers its code at once.
    static func from(name: String, txt: NWTXTRecord?) -> SeenHeadset {
        SeenHeadset(name: name, hasKey: txt?[keyEntry] == "1")
    }
}

/// The Vision Pro's side: announces that Vision HDMI is open here. Call
/// `announce` while the app shows its connect page, and `stop` once connected.
public actor HeadsetPresence {
    /// The same for every Vision Pro, so no person's device name goes on the network.
    static let serviceName = "Vision Pro"
    private static let retryDelay = Duration.seconds(2)

    private var listener: NWListener?
    private var hasKey = false
    private var isWanted = false

    public init() {}

    /// Starts announcing, or updates whether this Vision Pro holds a saved pairing.
    public func announce(hasKey: Bool) {
        isWanted = true
        if listener != nil, self.hasKey == hasKey { return }
        self.hasKey = hasKey
        startListener()
    }

    public func stop() {
        isWanted = false
        listener?.cancel()
        listener = nil
    }

    private func startListener() {
        listener?.cancel()
        listener = nil
        guard let listener = try? NWListener(using: .tcp) else {
            retryLater()
            return
        }
        listener.service = NWListener.Service(name: Self.serviceName, type: LinkService.presence, domain: nil, txtRecord: SeenHeadset.txtRecord(hasKey: hasKey))
        // An announcement only: nothing is ever accepted.
        listener.newConnectionHandler = { $0.cancel() }
        listener.stateUpdateHandler = { [weak self] state in
            guard case .failed(let error) = state else { return }
            Task { await self?.failed(error) }
        }
        listener.start(queue: DispatchQueue(label: "VisionHDMI.HeadsetPresence"))
        self.listener = listener
    }

    /// Refused Local Network access stays refused until the person allows it, and
    /// the connect page says so through the pairing search. Anything else retries.
    private func failed(_ error: NWError) {
        listener?.cancel()
        listener = nil
        guard !error.isLocalNetworkDenied else { return }
        retryLater()
    }

    private func retryLater() {
        Task { [weak self] in
            try? await Task.sleep(for: Self.retryDelay)
            await self?.retry()
        }
    }

    private func retry() {
        guard isWanted, listener == nil else { return }
        startListener()
    }
}

/// The Mac's side: watches for Vision Pros with Vision HDMI open and not
/// connected. Read `changes` in one place.
public actor HeadsetPresenceSearch {
    public enum Change: Sendable, Equatable {
        case seen([SeenHeadset])
        /// Local Network access was refused, so nothing can be seen.
        case localNetworkDenied
    }

    public nonisolated let changes: AsyncStream<Change>
    private let sink: AsyncStream<Change>.Continuation
    private static let retryDelay = Duration.seconds(2)

    private var browser: NWBrowser?
    private var isWanted = false

    public init() {
        (changes, sink) = AsyncStream.makeStream()
    }

    deinit {
        sink.finish()
    }

    public func start() {
        isWanted = true
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: LinkService.presence, domain: nil), using: NWParameters())
        let sink = sink
        browser.browseResultsChangedHandler = { results, _ in
            let seen = results.compactMap { result -> SeenHeadset? in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                var txt: NWTXTRecord?
                if case .bonjour(let record) = result.metadata { txt = record }
                return SeenHeadset.from(name: name, txt: txt)
            }
            LinkLog.logger.notice("Mac sees \(seen.count, privacy: .public) Vision Pros with Vision HDMI open")
            sink.yield(.seen(seen.sorted { $0.name < $1.name }))
        }
        browser.stateUpdateHandler = { [weak self] state in
            LinkLog.logger.notice("Vision Pro search: \(String(describing: state), privacy: .public)")
            switch state {
            case .failed(let error):
                Task { await self?.ended(error) }
            case .waiting(let error) where error.isLocalNetworkDenied:
                sink.yield(.localNetworkDenied)
            default:
                break
            }
        }
        browser.start(queue: DispatchQueue(label: "VisionHDMI.HeadsetPresenceSearch"))
        self.browser = browser
    }

    public func stop() {
        isWanted = false
        browser?.cancel()
        browser = nil
        sink.yield(.seen([]))
    }

    /// A failed browser reports nothing more, so it's replaced, unless Local
    /// Network access was refused, which retrying can't fix.
    private func ended(_ error: NWError) {
        browser?.cancel()
        browser = nil
        if error.isLocalNetworkDenied {
            sink.yield(.localNetworkDenied)
            return
        }
        sink.yield(.seen([]))
        guard !error.isNotAuthorized else { return }
        Task { [weak self] in
            try? await Task.sleep(for: Self.retryDelay)
            await self?.restart()
        }
    }

    private func restart() {
        guard isWanted else { return }
        start()
    }
}
