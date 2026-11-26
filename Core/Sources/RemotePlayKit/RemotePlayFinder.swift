// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import Observation

/// Keeps the list of consoles on the home network up to date for a screen.
@MainActor
@Observable
public final class RemotePlayFinder {
    /// What the search sees now.
    public private(set) var view = RemotePlayNetworkView()
    /// Why the search ended by itself, if it did.
    public private(set) var failure: RemotePlaySearchError?
    public private(set) var isSearching = false
    /// Whether the running search probes each address of this device's own
    /// networks, as well as broadcasting.
    public private(set) var isProbing = false

    private var task: Task<Void, Never>?
    private let coreIsOpen: @MainActor () -> Bool
    private let search: @MainActor (_ probing: Bool) -> AsyncThrowingStream<RemotePlayNetworkView, Error>

    public convenience init() {
        self.init(
            isOpen: { RemotePlay.isOpen },
            search: { probing in
                let subnets = probing ? RemotePlay.localSubnets() : []
                return RemotePlay.search(subnets: subnets, probeOwnSubnets: probing)
            })
    }

    /// A finder that asks something other than the core itself whether it is
    /// open and what a search sees, so what uses a finder can be tested with
    /// no console and no network.
    public init(
        isOpen: @escaping @MainActor () -> Bool,
        search: @escaping @MainActor (_ probing: Bool) -> AsyncThrowingStream<RemotePlayNetworkView, Error>
    ) {
        coreIsOpen = isOpen
        self.search = search
    }

    /// Starts searching, replacing any search already running. `probing` also
    /// tries each address of this device's own networks one by one, for a
    /// system that won't let an app broadcast.
    ///
    /// The core must be open already. The finder doesn't open it: opened
    /// here, with nothing saved, it would stay that way for the whole run.
    public func start(probing: Bool = false) {
        stop()
        failure = nil
        isSearching = true
        isProbing = probing
        let coreIsOpen = coreIsOpen
        let search = search
        task = Task { [weak self] in
            guard coreIsOpen() else {
                self?.ended(with: .coreClosed)
                return
            }
            do {
                for try await view in search(probing) {
                    self?.view = view
                }
                if !Task.isCancelled { self?.ended(with: nil) }
            } catch {
                if !Task.isCancelled { self?.ended(with: error as? RemotePlaySearchError ?? .notAvailable) }
            }
        }
    }

    /// Shows a console as paired or not straight away. The search only
    /// reports again when a console's presence changes, so a pairing made or
    /// forgotten just now would otherwise go unseen until then.
    public func setPaired(_ paired: Bool, consoleID: String) {
        guard let index = view.consoles.firstIndex(where: { $0.id == consoleID }) else { return }
        view.consoles[index].isPaired = paired
    }

    public func stop() {
        task?.cancel()
        task = nil
        isSearching = false
    }

    private func ended(with failure: RemotePlaySearchError?) {
        self.failure = failure
        isSearching = false
    }
}
