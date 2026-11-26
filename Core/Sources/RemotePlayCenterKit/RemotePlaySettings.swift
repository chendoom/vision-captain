// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import Foundation
import RemotePlayKit

/// How the person likes to play over Remote Play. Kept between runs.
public struct RemotePlaySettings: Codable, Equatable {
    public enum Picture: String, Codable, CaseIterable { case p1080, p720, p540 }
    public enum Codec: String, Codable, CaseIterable { case hevc, hevcHDR, h264 }
    public enum Sound: String, Codable, CaseIterable { case stereo, surround51, surround71 }

    public var picture = Picture.p1080
    public var smoothFrames = true
    /// Megabits a second, or nil for the usual rate for the picture.
    public var megabits: Int?
    public var codec = Codec.hevc
    public var sound = Sound.stereo
    public var audio3D = false
    /// Rumble and trigger effects reach the controller.
    public var controllerFeedback = true
    /// The controller's tilting and turning is sent to the PS5, for the few games that use it.
    public var controllerMotion = false
    /// Hold the picture and sound a little longer, to hide the Vision Pro's
    /// Wi-Fi pausing, at the cost of that much slower response.
    public var steadierOnWiFi = false

    /// How far ahead of now a frame is set to show, in seconds. The Vision
    /// Pro's Wi-Fi was measured pausing about 110 ms (25 Nov 2026).
    public var pictureLead: Double { steadierOnWiFi ? 0.130 : 0.020 }
    /// The sound's reserve to go with it, in milliseconds.
    var soundReserve: Int { steadierOnWiFi ? 150 : 60 }
    /// Stopping also puts the PS5 into rest mode.
    public var restsOnStop = false
    public var volume = 1.0

    public static let megabitChoices = [5, 10, 15, 20, 30, 40]

    func request(overInternet: Bool) -> RemotePlayRequest {
        var request = RemotePlayRequest()
        request.height = switch picture { case .p1080: 1080; case .p720: 720; case .p540: 540 }
        request.framesPerSecond = smoothFrames ? 60 : 30
        request.bitrateKbps = megabits.map { $0 * 1_000 }
        request.codec = switch codec { case .hevc: .hevc; case .hevcHDR: .hevcHDR; case .h264: .h264 }
        request.soundChannels = switch sound { case .stereo: 2; case .surround51: 6; case .surround71: 8 }
        request.audio3D = audio3D
        request.overInternet = overInternet
        return request
    }
}

/// Where the centre keeps what lasts between runs: the settings, the chosen
/// console and whether to probe. The apps give it `UserDefaults.standard`.
protocol RemotePlayDefaults: AnyObject {
    func data(forKey key: String) -> Data?
    func string(forKey key: String) -> String?
    func bool(forKey key: String) -> Bool
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: RemotePlayDefaults {}

extension RemotePlaySettings {
    private static let key = "remotePlay.settings"

    static func load(from defaults: any RemotePlayDefaults) -> RemotePlaySettings {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(RemotePlaySettings.self, from: $0) } ?? RemotePlaySettings()
    }

    func save(to defaults: any RemotePlayDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}
