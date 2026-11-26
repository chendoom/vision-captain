// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// What a setup wizard can learn about a Mac without asking the person.
// Read-only: it never opens a camera or microphone, and never prints serial numbers or network names.
import AVFoundation
import CoreWLAN
import Foundation
import IOKit
import SystemConfiguration
import VideoToolbox

func sysctlValue(_ name: String) -> String {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
    var bytes = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "unknown" }
    return String(cString: bytes)
}

let usbSpeedNames = [0: "1.5 Mbps", 1: "12 Mbps", 2: "480 Mbps (USB 2)", 3: "5 Gbps", 4: "10 Gbps", 5: "20 Gbps"]

func usbDevices() -> [(name: String, vendor: Int, product: Int, speed: String)] {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(iterator) }
    var found: [(String, Int, Int, String)] = []
    while case let service = IOIteratorNext(iterator), service != 0 {
        defer { IOObjectRelease(service) }
        func value(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        let speed = (value("Device Speed") as? Int).map { usbSpeedNames[$0] ?? "code \($0)" } ?? "unknown"
        found.append((value("USB Product Name") as? String ?? "unnamed", value("idVendor") as? Int ?? 0, value("idProduct") as? Int ?? 0, speed))
    }
    return found
}

print("MAC")
print("  Model:", sysctlValue("hw.model"), "| Chip:", sysctlValue("machdep.cpu.brand_string"), "| macOS:", ProcessInfo.processInfo.operatingSystemVersionString)
print("  Hardware decode: HEVC", VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC), "| AV1", VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1))

print("USB DEVICES")
let usb = usbDevices()
if usb.isEmpty { print("  none, or not readable here") }
for device in usb { print(String(format: "  %@ [%04x:%04x] at %@", device.name, device.vendor, device.product, device.speed)) }

print("VIDEO INPUTS")
let video = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices
if video.isEmpty { print("  no external capture devices") }
for device in video {
    print("  \(device.localizedName) | model: \(device.modelID) | formats: \(device.formats.count)")
    var rows = Set<String>()
    for format in device.formats {
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let fps = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        let code = CMFormatDescriptionGetMediaSubType(format.formatDescription)
        let tag = String(bytes: withUnsafeBytes(of: code.bigEndian, Array.init), encoding: .ascii) ?? "?"
        rows.insert(String(format: "%dx%d %.0f fps %@", size.width, size.height, fps, tag))
    }
    for row in rows.sorted().prefix(12) { print("    \(row)") }
}

print("AUDIO INPUTS")
let audio = AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .microphone], mediaType: .audio, position: .unspecified).devices
for device in audio { print("  \(device.localizedName)") }

print("NETWORK")
for interface in (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? [] {
    guard let bsd = SCNetworkInterfaceGetBSDName(interface) as String?, let kind = SCNetworkInterfaceGetInterfaceType(interface) as String? else { continue }
    var current: Unmanaged<CFDictionary>?
    var active: Unmanaged<CFDictionary>?
    var media = "no link info"
    if SCNetworkInterfaceCopyMediaOptions(interface, &current, &active, nil, false),
       let options = active?.takeRetainedValue() as? [String: Any], let subtype = options["MediaSubType"] as? String {
        media = subtype
    }
    print("  \(bsd): \(kind), \(media)")
}
if let wifi = CWWiFiClient.shared().interface() {
    let band: String
    switch wifi.wlanChannel()?.channelBand {
    case .band2GHz: band = "2.4 GHz"
    case .band5GHz: band = "5 GHz"
    case .band6GHz: band = "6 GHz"
    default: band = "band not available"
    }
    print("  Wi-Fi: \(band), \(Int(wifi.transmitRate())) Mbps, power \(wifi.powerOn() ? "on" : "off")")
}
