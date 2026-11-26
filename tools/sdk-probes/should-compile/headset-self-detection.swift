// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import Foundation
import Network
import VideoToolbox

// What a headset app can learn about itself without asking.
func detect() {
    var info = utsname()
    uname(&info)                                             // RealityDevice14,1 style model id
    _ = ProcessInfo.processInfo.operatingSystemVersion       // visionOS version
    _ = ProcessInfo.processInfo.thermalState                 // overheating warning
    _ = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)   // AV1 decode, listed for M5 only
    let cards = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices
    _ = cards.map { ($0.localizedName, $0.manufacturer, $0.modelID, $0.formats.count) }
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { path in
        _ = path.availableInterfaces.map { ($0.name, $0.type) }  // wifi or wired
    }
    var addresses: UnsafeMutablePointer<ifaddrs>?
    getifaddrs(&addresses)                                   // finds the strap's network link
    freeifaddrs(addresses)
}
