// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AppKit
import AVFoundation
import CoreWLAN
import Foundation
import IOKit
import SystemConfiguration
import VideoToolbox
import VisionHDMICore

/// Reads what this Mac can tell us. It's read-only: it never opens a camera or
/// microphone, and never reads a serial number or a Wi-Fi network name.
enum MacDetector {
    /// `NSScreen` belongs to the main thread, so these are read separately.
    @MainActor
    static func displayNames() -> [String] {
        NSScreen.screens.map(\.localizedName)
    }

    /// Mac Virtual Display's size, from its screen. Nil when it isn't showing.
    @MainActor
    static func virtualDisplaySize(catalogue: Catalogue) -> DisplaySizeFact? {
        guard let screen = NSScreen.screens.first(where: { catalogue.isMacVirtualDisplay($0.localizedName) }) else { return nil }
        return DisplaySizeFact(width: Int(screen.frame.width), height: Int(screen.frame.height))
    }

    /// Safe to run off the main thread.
    static func detect(catalogue: Catalogue, displayNames: [String], virtualDisplaySize: DisplaySizeFact? = nil) -> MacFacts {
        let identifier = sysctlString("hw.model") ?? "unknown"
        let encoders = hardwareEncoders()
        let usb = usbDevices()
        var facts = MacFacts(
            modelIdentifier: identifier,
            friendlyName: catalogue.macNames[identifier],
            chipName: sysctlString("machdep.cpu.brand_string") ?? "unknown",
            macOSVersion: macOSVersion(),
            memoryGB: Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824),
            hardwareH264Encode: encoders.h264,
            hardwareHEVCEncode: encoders.hevc,
            usbDevices: usb,
            captureDevices: captureDevices(usb: usb, catalogue: catalogue),
            audioInputs: audioInputs(),
            wifi: wifi(),
            ethernet: ethernet(),
            displayNames: displayNames,
            visionVirtualDisplayActive: displayNames.contains(where: catalogue.isMacVirtualDisplay),
            strapPort: strapPort(catalogue: catalogue),
            virtualDisplaySize: virtualDisplaySize
        )
        facts.captureSound = facts.captureSoundInput(catalogue: catalogue) != nil
        return facts
    }

    // MARK: Game controllers

    /// The gamepads in this Mac's Bluetooth list, connected or only paired, by
    /// their own names, from `system_profiler`, which needs no permission.
    static func bluetoothGamepads() -> (connected: [ControllerFact], paired: [ControllerFact]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return ([], []) }
        // It answers in well under a second. Every look at this Mac waits for
        // it, so one that never answers is stopped rather than waited on for good.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) {
            if process.isRunning { process.terminate() }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return DetectionParsing.bluetoothGamepads(data)
    }

    // MARK: The Mac

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        let value = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        return value.isEmpty ? nil : value
    }

    /// Such as `27.0.1 (26A434)`. Results only hold for the build they ran on.
    private static func macOSVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var text = "\(version.majorVersion).\(version.minorVersion)"
        if version.patchVersion > 0 { text += ".\(version.patchVersion)" }
        return sysctlString("kern.osversion").map { "\(text) (\($0))" } ?? text
    }

    private static func hardwareEncoders() -> (h264: Bool, hevc: Bool) {
        var list: CFArray?
        guard VTCopyVideoEncoderList(nil, &list) == noErr, let encoders = list as? [[String: Any]] else {
            return (false, false)
        }
        func hasHardware(_ codec: CMVideoCodecType) -> Bool {
            encoders.contains { encoder in
                (encoder[kVTVideoEncoderList_CodecType as String] as? NSNumber)?.uint32Value == codec
                    && encoder[kVTVideoEncoderList_IsHardwareAccelerated as String] as? Bool == true
            }
        }
        return (hasHardware(kCMVideoCodecType_H264), hasHardware(kCMVideoCodecType_HEVC))
    }

    // MARK: USB and capture

    private static func usbDevices() -> [UsbDeviceFact] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var found: [UsbDeviceFact] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func value(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            found.append(UsbDeviceFact(
                productName: value("USB Product Name") as? String ?? "Unnamed device",
                vendorID: value("idVendor") as? Int ?? 0,
                productID: value("idProduct") as? Int ?? 0,
                speedMbps: (value("Device Speed") as? Int).flatMap(DetectionParsing.usbSpeedMbps(code:))
            ))
        }
        return found
    }

    /// Reading a device's name and formats doesn't open it, so no camera light
    /// comes on and no permission is asked for.
    private static func captureDevices(usb: [UsbDeviceFact], catalogue: Catalogue) -> [CaptureDeviceFact] {
        let session = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)
        return session.devices.map { device in
            CaptureDeviceFact(
                name: device.localizedName,
                modelID: device.modelID,
                formats: formats(of: device),
                usbSpeedMbps: usbSpeed(forModelID: device.modelID, usb: usb),
                isPersonalDevice: catalogue.isPersonalModelID(device.modelID) || device.isContinuityCamera
            )
        }
    }

    private static func formats(of device: AVCaptureDevice) -> [CaptureFormatFact] {
        let all = device.formats.map { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return CaptureFormatFact(
                width: Int(size.width),
                height: Int(size.height),
                maxFPS: format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0,
                fourCC: DetectionParsing.fourCC(CMFormatDescriptionGetMediaSubType(format.formatDescription))
            )
        }
        return Set(all).sorted {
            ($0.width * $0.height, $0.maxFPS, $0.fourCC) > ($1.width * $1.height, $1.maxFPS, $1.fourCC)
        }
    }

    /// Joined by vendor and product ID where the model ID holds them. Two matching
    /// devices at different speeds can't be told apart, so that stays unknown too.
    private static func usbSpeed(forModelID modelID: String, usb: [UsbDeviceFact]) -> Int? {
        guard let ids = UsbIDs(modelID: modelID) else { return nil }
        let speeds = Set(usb.filter { $0.vendorID == ids.vendor && $0.productID == ids.product }.compactMap(\.speedMbps))
        return speeds.count == 1 ? speeds.first : nil
    }

    private static func audioInputs() -> [String] {
        let session = AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .microphone], mediaType: .audio, position: .unspecified)
        return session.devices.map(\.localizedName)
    }

    // MARK: The strap's cable

    /// The USB-C port the Vision Pro is plugged into, with what the cable's chip
    /// and the strap say about themselves. The Vision Pro's USB entry names its
    /// port, and the port keeps the USB Power Delivery records of both.
    ///
    /// A Gen 2 strap on a fast cable also makes a Thunderbolt or USB4 link, and
    /// that one can be up while the USB link has dropped, so the port is found
    /// by either.
    private static func strapPort(catalogue: Catalogue) -> StrapPortFact? {
        let usb4 = usb4Link(catalogue: catalogue)
        let port = usbPort(catalogue: catalogue) ?? usb4?.socket.flatMap(typeCPort(number:)) ?? 0
        guard port != 0 else { return usb4.map { StrapPortFact(usb4Link: $0.link) } }
        defer { IOObjectRelease(port) }
        return StrapPortFact(
            portNumber: property(port, "PortNumber") as? Int,
            portTransports: property(port, "TransportsSupported") as? [String] ?? [],
            cable: cable(on: port),
            strapVendorID: (property(port, "SOPVID") as? Data).flatMap(DetectionParsing.bigEndian),
            strapProductID: (property(port, "SOPPID") as? Data).flatMap(DetectionParsing.bigEndian),
            strapMakerName: property(port, "SOPMfgString") as? String,
            usb4Link: usb4?.link
        )
    }

    /// The USB-C port the Vision Pro's USB link names. The caller releases it.
    private static func usbPort(catalogue: Catalogue) -> io_registry_entry_t? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        while case let device = IOIteratorNext(iterator), device != 0 {
            defer { IOObjectRelease(device) }
            let name = property(device, "USB Product Name") as? String ?? ""
            let vendor = property(device, "idVendor") as? Int ?? 0
            guard catalogue.isStrapLink(UsbDeviceFact(productName: name, vendorID: vendor, productID: 0)) else { continue }
            guard let path = searchUp(device, "UsbIOPort") as? String else { return nil }
            let port = IORegistryEntryFromPath(kIOMainPortDefault, path)
            return port == 0 ? nil : port
        }
        return nil
    }

    /// The Vision Pro at the far end of a Thunderbolt or USB4 link, with the
    /// link's speed and the socket it's on, such as 2. The Thunderbolt port
    /// above the link holds both.
    private static func usb4Link(catalogue: Catalogue) -> (link: USB4LinkFact, socket: Int?)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOThunderboltXDomainLink"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        while case let link = IOIteratorNext(iterator), link != 0 {
            defer { IOObjectRelease(link) }
            guard let name = property(link, "Device Name") as? String, catalogue.strap.isUSB4Name(name) else { continue }
            var port: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(link, kIOServicePlane, &port) == KERN_SUCCESS else {
                return (USB4LinkFact(), nil)
            }
            defer { IOObjectRelease(port) }
            let fact = USB4LinkFact(speedCode: property(port, "Current Link Speed") as? Int, width: property(port, "Current Link Width") as? Int)
            return (fact, (property(port, "Socket ID") as? String).flatMap { Int($0) })
        }
        return nil
    }

    /// The USB-C port with this number. The caller releases it.
    private static func typeCPort(number: Int) -> io_registry_entry_t? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleHPMInterface"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        while case let port = IOIteratorNext(iterator), port != 0 {
            if property(port, "PortNumber") as? Int == number, property(port, "PortTypeDescription") as? String == "USB-C" { return port }
            IOObjectRelease(port)
        }
        return nil
    }

    /// The cable's chip, from the port's `SOP'` record. Nil for a cable with no chip.
    private static func cable(on port: io_registry_entry_t) -> CableFact? {
        var children: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(port, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &children) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(children) }
        while case let entry = IOIteratorNext(children), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard property(entry, "ComponentName") as? String == "SOP'",
                  let metadata = property(entry, "Metadata") as? [String: Any],
                  let vdos = metadata["VDOs"] as? [Data] else { continue }
            return CableFact(
                vdos: vdos.compactMap(DetectionParsing.littleEndian),
                productType: metadata["Product Type"] as? Int ?? 0,
                vendorID: metadata["Vendor ID"] as? Int,
                productID: metadata["Product ID"] as? Int
            )
        }
        return nil
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// The nearest value for `key` in this entry or above it.
    private static func searchUp(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntrySearchCFProperty(entry, kIOServicePlane, key as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
    }

    /// For a USB network adapter, the speed of its USB link. Nil for anything not on USB.
    private static func usbSpeed(ofInterface name: String) -> Int? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, name) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching as CFDictionary)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return (searchUp(service, "Device Speed") as? Int).flatMap(DetectionParsing.usbSpeedMbps(code:))
    }

    /// Whether Mac Virtual Display's picture is going over the strap's cable,
    /// judged by which link sends more in a second: the cable's, or the Wi-Fi
    /// links it uses without one. Nil when nothing much was sent in three tries,
    /// such as while it's still connecting. It reads byte counts only, never what's sent.
    static func virtualDisplayOverCable(strap: StrapTable) async -> Bool? {
        for _ in 0..<3 {
            let before = bytesSent()
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return nil }
            let after = bytesSent()
            if let overCable = LinkTraffic(before: before, after: after, strap: strap).isOverCable { return overCable }
        }
        return nil
    }

    /// Bytes each network link has sent since it came up, by name such as `anri2`.
    private static func bytesSent() -> [String: UInt32] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return [:] }
        defer { freeifaddrs(first) }
        var sent: [String: UInt32] = [:]
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let address = entry.pointee
            guard address.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), let data = address.ifa_data else { continue }
            sent[String(cString: address.ifa_name)] = data.assumingMemoryBound(to: if_data.self).pointee.ifi_obytes
        }
        return sent
    }

    // MARK: Network

    /// Band and rate only. Nil when Wi-Fi is off or not joined to anything.
    private static func wifi() -> WiFiFact? {
        guard let interface = CWWiFiClient.shared().interface(), interface.powerOn() else { return nil }
        let rate = Int(interface.transmitRate())
        let channel = interface.wlanChannel()
        guard rate > 0 || channel != nil else { return nil }

        let band: WiFiBand
        switch channel?.channelBand {
        case .band2GHz: band = .ghz2_4
        case .band5GHz: band = .ghz5
        case .band6GHz: band = .ghz6
        default: band = .unknown
        }
        return WiFiFact(band: band, rateMbps: rate > 0 ? rate : nil)
    }

    /// Every Ethernet port, with a speed only when a cable is really connected.
    ///
    /// The media type alone isn't enough: this MacBook Air's built-in `en3` and
    /// `en4` report `100baseTX` with nothing plugged in. The system's own link
    /// state tells them apart, and Thunderbolt ports report no speed at all.
    private static func ethernet() -> [EthernetFact] {
        let interfaces = (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? []
        let store = SCDynamicStoreCreate(nil, "VisionHDMI" as CFString, nil, nil)
        return interfaces.compactMap { interface in
            guard SCNetworkInterfaceGetInterfaceType(interface) == kSCNetworkInterfaceTypeEthernet,
                  let name = SCNetworkInterfaceGetBSDName(interface) as String? else { return nil }
            let speed = hasActiveLink(name, store: store) ? linkSpeed(of: interface) : nil
            return EthernetFact(name: name, linkSpeedMbps: speed, usbSpeedMbps: speed == nil ? nil : usbSpeed(ofInterface: name))
        }
    }

    private static func hasActiveLink(_ name: String, store: SCDynamicStore?) -> Bool {
        guard let store else { return false }
        let key = "State:/Network/Interface/\(name)/Link" as CFString
        let link = SCDynamicStoreCopyValue(store, key) as? [String: Any]
        return link?["Active"] as? Bool == true
    }

    private static func linkSpeed(of interface: SCNetworkInterface) -> Int? {
        var current: Unmanaged<CFDictionary>?
        var active: Unmanaged<CFDictionary>?
        guard SCNetworkInterfaceCopyMediaOptions(interface, &current, &active, nil, false) else { return nil }
        current?.release()
        let options = active?.takeRetainedValue() as? [String: Any]
        return (options?["MediaSubType"] as? String).flatMap(DetectionParsing.linkSpeedMbps(mediaSubType:))
    }
}
