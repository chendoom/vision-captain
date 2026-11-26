// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import Foundation
import GameController
import Network
import VideoToolbox
import VisionHDMICore

/// What this headset can learn about itself without asking. Nothing here opens
/// a camera or prompts the person.
enum HeadsetDetector {
    /// Game controllers connected to this Vision Pro, by their own names.
    @MainActor
    static func controllers() -> [ControllerFact] {
        GCController.controllers().map { ControllerFact(name: $0.vendorName ?? $0.productCategory, category: $0.productCategory) }
    }

    /// The `uname` model, such as `RealityDevice17,1`. The simulator gives `arm64`.
    static func modelIdentifier() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// Such as `27.2 (24N120)`. The build matters, because results only hold for
    /// the build they were measured on.
    static func visionOSVersion() -> String {
        ProcessInfo.processInfo.operatingSystemVersionString
            .replacingOccurrences(of: "Version ", with: "")
            .replacingOccurrences(of: "Build ", with: "")
    }

    static func hasHardwareAV1Decode() -> Bool {
        VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
    }

    static func thermalState() -> ThermalStateFact {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .unknown
        }
    }

    /// External devices only, so the headset's own cameras never appear.
    static func captureDevices(catalogue: Catalogue) -> [CaptureDeviceFact] {
        let session = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)
        return session.devices.map { device in
            CaptureDeviceFact(
                name: device.localizedName,
                modelID: device.modelID,
                formats: formats(of: device),
                // visionOS doesn't expose USB speed, so this stays unknown.
                usbSpeedMbps: nil,
                isPersonalDevice: catalogue.isPersonalModelID(device.modelID)
            )
        }
    }

    private static func formats(of device: AVCaptureDevice) -> [CaptureFormatFact] {
        var seen = Set<CaptureFormatFact>()
        return device.formats.compactMap { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let fps = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            let fact = CaptureFormatFact(
                width: Int(size.width),
                height: Int(size.height),
                maxFPS: fps,
                fourCC: fourCC(CMFormatDescriptionGetMediaSubType(format.formatDescription))
            )
            return seen.insert(fact).inserted ? fact : nil
        }
    }

    private static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Only the kind of each interface, never its name or address.
    static func interfaceKinds(in path: NWPath) -> [String] {
        var kinds: [String] = []
        for interface in path.availableInterfaces {
            let kind: String?
            switch interface.type {
            case .wifi: kind = "wifi"
            case .wiredEthernet: kind = "wired"
            case .cellular: kind = "cellular"
            case .other: kind = "other"
            case .loopback: kind = nil
            @unknown default: kind = "other"
            }
            if let kind, !kinds.contains(kind) {
                kinds.append(kind)
            }
        }
        return kinds
    }
}
