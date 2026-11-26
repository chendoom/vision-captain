// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import VisionHDMICore

/// Plain text parsing for detection, kept apart from the hardware calls so it
/// can be checked with no devices attached.
enum DetectionParsing {
    /// Gamepads in `system_profiler SPBluetoothDataType -json`: those connected
    /// now and those paired but not connected. Other devices, which can carry a
    /// person's name, are left out.
    static func bluetoothGamepads(_ data: Data) -> (connected: [ControllerFact], paired: [ControllerFact]) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPBluetoothDataType"] as? [[String: Any]] else { return ([], []) }
        func pads(_ key: String) -> [ControllerFact] {
            items.flatMap { item -> [ControllerFact] in
                let devices = item[key] as? [[String: [String: Any]]] ?? []
                return devices.flatMap { device in
                    device.compactMap { name, info in
                        info["device_minorType"] as? String == "Gamepad" ? ControllerFact(name: name) : nil
                    }
                }
            }
        }
        return (pads("device_connected"), pads("device_not_connected"))
    }

    /// `Device Speed` from an `IOUSBHostDevice` entry. USB's slowest speed,
    /// 1.5 Mbps, rounds to 2 because `speedMbps` is a whole number.
    static func usbSpeedMbps(code: Int) -> Int? {
        switch code {
        case 0: 2
        case 1: 12
        case 2: 480
        case 3: 5_000
        case 4: 10_000
        case 5: 20_000
        default: nil
        }
    }

    /// `1000baseT`, `100baseTX`, `2500Base-T` or `10Gbase-T`. Nil for `autoselect`.
    static func linkSpeedMbps(mediaSubType: String) -> Int? {
        let pattern = /^(\d+(?:\.\d+)?)(G?)base/.ignoresCase()
        guard let match = mediaSubType.firstMatch(of: pattern), let value = Double(match.1) else { return nil }
        return Int(value * (match.2.isEmpty ? 1 : 1_000))
    }

    /// A two-byte ID as the registry keeps it, such as `<05ac>` for 1452.
    static func bigEndian(_ data: Data) -> Int? {
        guard !data.isEmpty, data.count <= 4 else { return nil }
        return data.reduce(0) { $0 << 8 | Int($1) }
    }

    /// One four-byte USB Power Delivery word, kept lowest byte first.
    static func littleEndian(_ data: Data) -> UInt32? {
        guard data.count == 4 else { return nil }
        return data.reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    /// Four-character format code as text, or hex if it isn't printable.
    static func fourCC(_ code: UInt32) -> String {
        let bytes = withUnsafeBytes(of: code.bigEndian, Array.init)
        guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }), let text = String(bytes: bytes, encoding: .ascii) else {
            return String(format: "0x%08x", code)
        }
        return text
    }
}
