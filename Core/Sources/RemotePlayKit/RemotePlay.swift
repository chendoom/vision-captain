// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import RemotePlayNotices
import VCRemotePlay

/// Vision Captain's way into chiaki-ng's core, the open-source library that
/// speaks PS5 Remote Play. The UI uses this and never touches the core's C++.
public enum RemotePlay {
    /// The folder of licence texts each app carries: Vision Captain's own
    /// licence and every notice for the work it builds on. See `RemotePlayNotices`.
    public static var noticesFolder: URL? { RemotePlayNotices.folder }

    /// The core's version and the commit it was built from.
    public static var coreVersion: String { String(cString: vcrp_core_version()) }

    /// A line for each of the core's last few HTTP calls, for finding faults:
    /// the core's own label and base address for each, and the status that
    /// came back or why it failed. Bodies and headers are not kept.
    public static var recentHTTPCalls: String {
        var buffer = [CChar](repeating: 0, count: 4_096)
        let length = vcrp_recent_http_calls(&buffer, buffer.count)
        return String(decoding: buffer.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Whether the core is open.
    public static var isOpen: Bool { vcrp_is_open() }

    /// Opens the core with nothing saved and nothing kept: what it learns
    /// (a sign-in, a pairing) is lost when the app quits. Only for tools and
    /// tests that search. The apps open it with `open(directory:saved:)`,
    /// and whichever call comes first decides, so never call this in an app
    /// that also saves. False when the core could not open.
    @discardableResult
    public static func openKeepingNothing(directory: URL) -> Bool {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return vcrp_open(directory.path)
    }

    /// Where the apps keep the core's records.
    public static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("VisionHDMI/RemotePlay", isDirectory: true)
    }

    /// Searches the home network for consoles until the stream is dropped,
    /// yielding each change in what it sees.
    ///
    /// The search always broadcasts on the local networks. `subnets` adds
    /// networks as CIDR text ("192.0.2.0/24") whose addresses are probed one
    /// by one. `probeOwnSubnets` probes them even when the device is on them,
    /// which finds consoles where the system won't let an app broadcast.
    public static func search(subnets: [String] = [], probeOwnSubnets: Bool = false)
        -> AsyncThrowingStream<RemotePlayNetworkView, Error>
    {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            guard let search = vcrp_search_create() else {
                continuation.finish(throwing: RemotePlaySearchError.notAvailable)
                return
            }
            let run = SearchRun(search: search, continuation: continuation)
            continuation.onTermination = { _ in run.stop() }
            let thread = Thread { run.run(subnets: subnets, probeOwnSubnets: probeOwnSubnets) }
            thread.name = "Remote Play search"
            thread.start()
        }
    }

    /// The IPv4 networks this device is on, as CIDR text no wider than a /24,
    /// for `search(subnets:probeOwnSubnets:)`. Loopback and link-local
    /// addresses are left out.
    public static func localSubnets() -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return [] }
        defer { freeifaddrs(first) }
        var subnets: [String] = []
        for interface in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(interface.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, flags & IFF_POINTOPOINT == 0,
                let address = interface.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
                let mask = interface.pointee.ifa_netmask
            else { continue }
            let host = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            let maskBits = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            if let subnet = subnet(host: host, mask: maskBits), !subnets.contains(subnet) { subnets.append(subnet) }
        }
        return subnets
    }

    /// The network an address is on as CIDR text, narrowed to a /24 when the
    /// mask is wider, because the core probes at most a /24 at a time. Nil for
    /// link-local addresses (169.254.x.x).
    static func subnet(host: UInt32, mask: UInt32) -> String? {
        guard host >> 16 != 0xA9FE else { return nil }
        let prefix = max(24, mask.nonzeroBitCount)
        let network = prefix == 32 ? host : host & ~((1 << UInt32(32 - prefix)) - 1)
        return "\(network >> 24).\((network >> 16) & 0xFF).\((network >> 8) & 0xFF).\(network & 0xFF)/\(prefix)"
    }
}

/// One run of the core's blocking search on a thread of its own.
private final class SearchRun: @unchecked Sendable {
    // `search` is only stopped from other threads, which the core allows. It
    // is destroyed when this object goes, so not while the stream's ending
    // (which holds this object) can still stop it.
    private let search: OpaquePointer

    deinit { vcrp_search_destroy(search) }
    private let continuation: AsyncThrowingStream<RemotePlayNetworkView, Error>.Continuation

    init(search: OpaquePointer, continuation: AsyncThrowingStream<RemotePlayNetworkView, Error>.Continuation) {
        self.search = search
        self.continuation = continuation
    }

    func stop() { vcrp_search_stop(search) }

    func run(subnets: [String], probeOwnSubnets: Bool) {
        let texts = subnets.map { strdup($0) }
        defer { texts.forEach { free($0) } }
        let pointers = texts.map { UnsafePointer<CChar>($0) }
        let result = pointers.withUnsafeBufferPointer { buffer in
            vcrp_search_run(
                search, buffer.baseAddress, buffer.count, probeOwnSubnets,
                { view, context in
                    guard let view, let context else { return }
                    let run = Unmanaged<SearchRun>.fromOpaque(context).takeUnretainedValue()
                    let consoles = UnsafeBufferPointer(start: view.pointee.consoles, count: view.pointee.console_count)
                        .map(RemotePlayConsole.init)
                        .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
                    run.continuation.yield(
                        RemotePlayNetworkView(
                            consoles: consoles, networkAvailable: view.pointee.network_available,
                            permissionDenied: view.pointee.permission_denied))
                }, Unmanaged.passUnretained(self).toOpaque())
        }
        if let error = RemotePlaySearchError(result) {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
    }
}
