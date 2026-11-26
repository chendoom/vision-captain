// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AppKit
import AVFoundation
import Foundation
import GameController
import IOKit
import Network

/// Says when something this Mac can detect may have changed: a USB device, a
/// Thunderbolt or USB4 link (a strap on a fast cable makes one), a capture
/// device, a game controller, a display, or the network. It only reports a change. Reading
/// the new facts is `MacDetector`'s job, and bursts are the caller's to smooth out.
@MainActor
final class DeviceWatcher {
    private var usb: USBNotifier?
    private var observers: [any NSObjectProtocol] = []
    private let path = NWPathMonitor()

    func start(onChange: @escaping @MainActor @Sendable () -> Void) {
        let changed: @Sendable () -> Void = {
            Task { @MainActor in onChange() }
        }
        usb = USBNotifier(onChange: changed)

        let notifications: [(NotificationCenter, Notification.Name)] = [
            (.default, AVCaptureDevice.wasConnectedNotification),
            (.default, AVCaptureDevice.wasDisconnectedNotification),
            (.default, .GCControllerDidConnect),
            (.default, .GCControllerDidDisconnect),
            (.default, NSApplication.didChangeScreenParametersNotification),
            (.default, NSApplication.didBecomeActiveNotification),
        ]
        observers = notifications.map { center, name in
            center.addObserver(forName: name, object: nil, queue: nil) { _ in changed() }
        }

        path.pathUpdateHandler = { _ in changed() }
        path.start(queue: DispatchQueue(label: "VisionHDMI.path"))
    }

    deinit {
        path.cancel()
    }
}

/// IOKit's notice that a USB device or a Thunderbolt or USB4 link arrived or
/// left. A strap's link to the Vision Pro can come up after its USB device, or
/// without one, so both are watched.
private final class USBNotifier: @unchecked Sendable {
    private static let watched = ["IOUSBHostDevice", "IOThunderboltXDomainLink"]

    private let port: IONotificationPortRef
    private let onChange: @Sendable () -> Void
    private var iterators: [io_iterator_t] = []

    init?(onChange: @escaping @Sendable () -> Void) {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return nil }
        self.port = port
        self.onChange = onChange
        IONotificationPortSetDispatchQueue(port, DispatchQueue(label: "VisionHDMI.usb"))

        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { context, iterator in
            USBNotifier.drain(iterator)
            guard let context else { return }
            Unmanaged<USBNotifier>.fromOpaque(context).takeUnretainedValue().onChange()
        }
        for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            for watched in Self.watched {
                var iterator: io_iterator_t = 0
                guard IOServiceAddMatchingNotification(port, kind, IOServiceMatching(watched), callback, context, &iterator) == KERN_SUCCESS else {
                    continue
                }
                // Notices only start once the iterator has been emptied.
                Self.drain(iterator)
                iterators.append(iterator)
            }
        }
    }

    deinit {
        iterators.forEach { IOObjectRelease($0) }
        IONotificationPortDestroy(port)
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            IOObjectRelease(service)
        }
    }
}
