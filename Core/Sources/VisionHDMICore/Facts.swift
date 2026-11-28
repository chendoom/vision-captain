// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// Plain value types describing one setup. The apps fill these in: Core never
// touches hardware. Everything here is Codable so it can be persisted and sent
// over the link.

/// Which Vision Pro this is. The identifier table lives in the catalogue, so a
/// new headset needs no release. A model name this build doesn't know decodes
/// as `.unknown` rather than failing.
public enum HeadsetModel: String, Codable, Sendable {
    case m2, m5, simulator, unknown

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = HeadsetModel(rawValue: raw) ?? .unknown
    }
}

/// One format a capture device offers.
public struct CaptureFormatFact: Codable, Sendable, Hashable {
    public var width: Int
    public var height: Int
    public var maxFPS: Double
    /// Four-character pixel format, such as `420v`.
    public var fourCC: String

    public init(width: Int, height: Int, maxFPS: Double, fourCC: String) {
        self.width = width
        self.height = height
        self.maxFPS = maxFPS
        self.fourCC = fourCC
    }

    private static let largestSide = 100_000
    private static let fastestFPS: ClosedRange<Double> = 0...10_000

    // These arrive from another device and from saved files, so an absurd value
    // is held to a safe range before any view does sums with it.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        width = min(max(try c.decode(Int.self, forKey: .width), 0), Self.largestSide)
        height = min(max(try c.decode(Int.self, forKey: .height), 0), Self.largestSide)
        maxFPS = Self.fastestFPS.clamping(try c.decode(Double.self, forKey: .maxFPS))
        fourCC = try c.decode(String.self, forKey: .fourCC)
    }
}

/// An external video device. Apps should list external devices only, so built-in
/// cameras never appear here.
public struct CaptureDeviceFact: Codable, Sendable, Hashable {
    public var name: String
    public var modelID: String
    public var formats: [CaptureFormatFact]
    /// USB link speed, when the app can join the device to its USB entry.
    public var usbSpeedMbps: Int?
    /// True for iPhones and iPads shown through Continuity Camera. These are
    /// never treated as capture cards and never appear in a report.
    public var isPersonalDevice: Bool

    public init(name: String, modelID: String, formats: [CaptureFormatFact] = [], usbSpeedMbps: Int? = nil, isPersonalDevice: Bool = false) {
        self.name = name
        self.modelID = modelID
        self.formats = formats
        self.usbSpeedMbps = usbSpeedMbps
        self.isPersonalDevice = isPersonalDevice
    }
}

/// The USB IDs inside a UVC device's model ID, such as `UVC Camera VendorID_4057 ProductID_123`.
public struct UsbIDs: Sendable, Equatable {
    public let vendor: Int
    public let product: Int

    /// Nil for anything else, such as `iPhone15,2`.
    public init?(modelID: String) {
        let pattern = /VendorID_(0x[0-9A-Fa-f]+|\d+)\s+ProductID_(0x[0-9A-Fa-f]+|\d+)/
        guard let match = modelID.firstMatch(of: pattern),
              let vendor = Self.integer(String(match.1)),
              let product = Self.integer(String(match.2)) else { return nil }
        self.vendor = vendor
        self.product = product
    }

    private static func integer(_ text: String) -> Int? {
        text.hasPrefix("0x") ? Int(text.dropFirst(2), radix: 16) : Int(text)
    }
}

public struct UsbDeviceFact: Codable, Sendable, Hashable {
    public var productName: String
    public var vendorID: Int
    public var productID: Int
    public var speedMbps: Int?

    public init(productName: String, vendorID: Int, productID: Int, speedMbps: Int? = nil) {
        self.productName = productName
        self.vendorID = vendorID
        self.productID = productID
        self.speedMbps = speedMbps
    }
}

public enum WiFiBand: String, Codable, Sendable {
    case ghz2_4, ghz5, ghz6, unknown

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = WiFiBand(rawValue: raw) ?? .unknown
    }
}

/// Band and rate only. There is deliberately no field for a network name.
public struct WiFiFact: Codable, Sendable, Hashable {
    public var band: WiFiBand
    public var rateMbps: Int?

    public init(band: WiFiBand, rateMbps: Int? = nil) {
        self.band = band
        self.rateMbps = rateMbps
    }
}

public struct EthernetFact: Codable, Sendable, Hashable {
    /// BSD name such as `en5`.
    public var name: String
    /// Link speed. Nil or zero means nothing is plugged in.
    public var linkSpeedMbps: Int?
    /// For a USB adapter, the speed of its own USB link. On USB 2 that, not the
    /// cable to the router, is the slow part. Nil for a port that isn't on USB.
    public var usbSpeedMbps: Int?

    public init(name: String, linkSpeedMbps: Int? = nil, usbSpeedMbps: Int? = nil) {
        self.name = name
        self.linkSpeedMbps = linkSpeedMbps
        self.usbSpeedMbps = usbSpeedMbps
    }

    public var hasLink: Bool { (linkSpeedMbps ?? 0) > 0 }

    /// The slower of the two links, which is what the adapter can really carry.
    public var usableMbps: Int? {
        guard let link = linkSpeedMbps else { return nil }
        return usbSpeedMbps.map { min($0, link) } ?? link
    }
}

/// What a USB-C cable's chip says about it. Cables that carry more than USB 2,
/// or more than 3 A, must have one, so a cable without one is almost always a
/// USB 2 charging cable.
public struct CableFact: Codable, Sendable, Hashable {
    /// From its USB Power Delivery identity, such as 10522 for Anker.
    public var vendorID: Int?
    public var productID: Int?
    public var isActive: Bool
    /// The fastest data it carries: 480 for USB 2, then 5,000, 10,000, 40,000 or 80,000.
    public var highestSpeedMbps: Int?
    /// 3 or 5.
    public var maxAmps: Int?
    /// True for a 240 W cable.
    public var carries240W: Bool

    public init(vendorID: Int? = nil, productID: Int? = nil, isActive: Bool = false, highestSpeedMbps: Int? = nil, maxAmps: Int? = nil, carries240W: Bool = false) {
        self.vendorID = vendorID
        self.productID = productID
        self.isActive = isActive
        self.highestSpeedMbps = highestSpeedMbps
        self.maxAmps = maxAmps
        self.carries240W = carries240W
    }

    /// From the cable's USB Power Delivery identity: its header, certificate,
    /// product and cable words, in that order. Nil when it isn't a cable.
    ///
    /// - Parameter productType: 3 for a passive cable, 4 for an active one.
    public init?(vdos: [UInt32], productType: Int, vendorID: Int?, productID: Int?) {
        guard productType == 3 || productType == 4, vdos.count >= 4 else { return nil }
        let cable = vdos[3]
        let speeds: [UInt32: Int] = [0: 480, 1: 5_000, 2: 10_000, 3: 40_000, 4: 80_000]
        let amps: [UInt32: Int] = [1: 3, 2: 5]
        self.init(
            vendorID: vendorID,
            productID: productID,
            isActive: productType == 4,
            highestSpeedMbps: speeds[cable & 0b111],
            maxAmps: amps[(cable >> 5) & 0b11],
            carries240W: (cable >> 17) & 1 == 1
        )
    }
}

/// The Thunderbolt or USB4 link a Gen 2 strap makes with this Mac on a fast
/// cable. It sits beside the strap's USB link, which stays at USB 2 speed even
/// then, so the USB link's 480 Mbps isn't the strap's speed.
public struct USB4LinkFact: Codable, Sendable, Hashable {
    /// Such as 20,000. Nil for a speed this build can't read.
    public var speedMbps: Int?

    public init(speedMbps: Int? = nil) {
        self.speedMbps = speedMbps
    }

    /// From the Thunderbolt port's `Current Link Speed` and `Current Link Width`.
    /// Speed 8 is 10 Gbps a lane and 12 is 20 Gbps; width 1 is one lane and 2 is
    /// two. On 5 Nov 2026 a Gen 2 strap read 8 and 2, which System Information
    /// called 20 Gb/s.
    public init(speedCode: Int?, width: Int?) {
        let perLane = speedCode.flatMap { [8: 10_000, 12: 20_000][$0] }
        let lanes = width.flatMap { [1: 1, 2: 2][$0] }
        if let perLane, let lanes { self.init(speedMbps: perLane * lanes) } else { self.init() }
    }
}

/// How the Vision Pro is plugged into this Mac: the port, the cable and the
/// strap, from the port's USB Power Delivery records.
public struct StrapPortFact: Codable, Sendable, Hashable {
    /// This Mac's number for the port, such as 2.
    public var portNumber: Int?
    /// What the port can carry: `USB2`, `USB3`, `CIO` for Thunderbolt or USB4, and `DisplayPort`.
    public var portTransports: [String]
    /// Nil when the cable has no chip.
    public var cable: CableFact?
    /// The strap's own identity, such as Apple's 1452 and 30727 with the name `DevBand`.
    public var strapVendorID: Int?
    public var strapProductID: Int?
    public var strapMakerName: String?
    /// The strap's fast link. Nil on a USB 2 cable, a Gen 1 strap or a USB 2 port.
    public var usb4Link: USB4LinkFact?

    public init(portNumber: Int? = nil, portTransports: [String] = [], cable: CableFact? = nil, strapVendorID: Int? = nil, strapProductID: Int? = nil, strapMakerName: String? = nil, usb4Link: USB4LinkFact? = nil) {
        self.portNumber = portNumber
        self.portTransports = portTransports
        self.cable = cable
        self.strapVendorID = strapVendorID
        self.strapProductID = strapProductID
        self.strapMakerName = strapMakerName
        self.usb4Link = usb4Link
    }

    /// True when the port does more than USB 2.
    public var portIsFast: Bool { portTransports.contains("USB3") || portTransports.contains("CIO") }
}

/// A game controller connected to a device, as the GameController framework
/// names it. The names are the controller's own, such as "DualSense Wireless
/// Controller", never one a person gave it.
public struct ControllerFact: Codable, Sendable, Hashable {
    public var name: String
    /// Such as "DualSense" or "Xbox One".
    public var category: String?

    public init(name: String, category: String? = nil) {
        self.name = name
        self.category = category
    }
}

public struct MacFacts: Codable, Sendable, Equatable {
    /// The Mac app's version, such as "1.1". Nil from a build before the two
    /// apps told each other, which is 1.0 or the first build of 1.1.
    public var appVersion: String? = nil
    /// True from a Mac app that can send the stream test. Nil from one that can't.
    public var streamTest: Bool? = nil
    /// The port on this Mac for sound streams, marked as voice traffic. Set by
    /// the link as it sends the facts. Nil from a Mac app too old to have one,
    /// and the Vision Pro then opens its sound stream where it connected.
    public var soundPort: UInt16? = nil
    /// What the sync test measures at this Mac's capture device, while the
    /// Vision Pro asks for it. See `HeadsetFacts.measuringSync`.
    /// True from a Mac app that can send the sound in datagrams. Set by the
    /// link as it sends the facts.
    public var soundDatagrams: Bool? = nil
    /// True while this Mac's Vision Captain may not use the microphone, so it
    /// can't read a capture device's sound: macOS is asking, or the answer was
    /// no. The headset waits meanwhile: a stream opened then brings nothing,
    /// and one that brings nothing sends the next the slower way. Nil when it
    /// may, and from an older Mac app.
    public var soundNeedsMicrophone: Bool? = nil
    public var syncAtMac: SyncReading? = nil
    /// How busy this Mac was and how much sound it had to drop over the last
    /// few seconds, while the Vision Pro's sync test asks for it.
    public var soundStats: MacSoundStats? = nil
    /// The shape of the sound as this Mac's capture device gives it, while
    /// it's being sent.
    public var captureSoundFormat: SoundFormatFact? = nil
    /// Whether this Mac's own link for Mac Virtual Display (`llw0`) is up. It
    /// was found up with the desktop's window closed, and the sound came in
    /// clumps as when it's open (20 Nov 2026). Nil when macOS won't say.
    public var desktopLinkUp: Bool? = nil
    public var modelIdentifier: String
    /// From `Catalogue.macName(forIdentifier:)`, when the catalogue knows it.
    public var friendlyName: String?
    public var chipName: String
    public var macOSVersion: String
    public var memoryGB: Int
    public var hardwareH264Encode: Bool
    public var hardwareHEVCEncode: Bool
    public var usbDevices: [UsbDeviceFact]
    public var captureDevices: [CaptureDeviceFact]
    public var audioInputs: [String]
    /// True when a capture device on this Mac has a sound input it can send to
    /// the Vision Pro's capture viewer, such as a USB HDMI stick on the card's
    /// HDMI out. Set on the facts the headset gets; nil from a Mac app that
    /// sent sound only after a yes on the Mac.
    public var captureSound: Bool? = nil
    public var wifi: WiFiFact?
    public var ethernet: [EthernetFact]
    public var displayNames: [String]
    /// Best guess: a display name contains "Vision".
    public var visionVirtualDisplayActive: Bool
    /// True when Mac Virtual Display's picture was measured going over a
    /// Developer Strap's cable, false when it was measured going over Wi-Fi.
    /// Nil when it wasn't measured: no strap, Mac Virtual Display off, or
    /// nothing sent while this Mac looked.
    public var virtualDisplayOverCable: Bool?
    /// The port, cable and strap the Vision Pro is plugged in by. Nil with no
    /// strap, or when this Mac can't read them.
    public var strapPort: StrapPortFact?
    /// Mac Virtual Display's size on this Mac, in points. Nil when it isn't showing.
    public var virtualDisplaySize: DisplaySizeFact?
    /// Game controllers connected to this Mac. Nil from a build that didn't look.
    public var controllers: [ControllerFact]?
    /// Game controllers paired with this Mac but not connected now, such as
    /// one that's off or asleep, from the Mac's own Bluetooth list.
    public var knownControllers: [ControllerFact]?

    public init(
        modelIdentifier: String,
        friendlyName: String? = nil,
        chipName: String,
        macOSVersion: String,
        memoryGB: Int,
        hardwareH264Encode: Bool,
        hardwareHEVCEncode: Bool,
        usbDevices: [UsbDeviceFact] = [],
        captureDevices: [CaptureDeviceFact] = [],
        audioInputs: [String] = [],
        wifi: WiFiFact? = nil,
        ethernet: [EthernetFact] = [],
        displayNames: [String] = [],
        visionVirtualDisplayActive: Bool = false,
        virtualDisplayOverCable: Bool? = nil,
        strapPort: StrapPortFact? = nil,
        virtualDisplaySize: DisplaySizeFact? = nil,
        controllers: [ControllerFact]? = nil,
        knownControllers: [ControllerFact]? = nil
    ) {
        self.modelIdentifier = modelIdentifier
        self.friendlyName = friendlyName
        self.chipName = chipName
        self.macOSVersion = macOSVersion
        self.memoryGB = memoryGB
        self.hardwareH264Encode = hardwareH264Encode
        self.hardwareHEVCEncode = hardwareHEVCEncode
        self.usbDevices = usbDevices
        self.captureDevices = captureDevices
        self.audioInputs = audioInputs
        self.wifi = wifi
        self.ethernet = ethernet
        self.displayNames = displayNames
        self.visionVirtualDisplayActive = visionVirtualDisplayActive
        self.virtualDisplayOverCable = virtualDisplayOverCable
        self.strapPort = strapPort
        self.virtualDisplaySize = virtualDisplaySize
        self.controllers = controllers
        self.knownControllers = knownControllers
    }

    public var isOnEthernet: Bool { ethernet.contains(where: \.hasLink) }
}

/// A display's size, in points.
public struct DisplaySizeFact: Codable, Sendable, Hashable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// Width over height: 1.78 for 16:9.
    public var aspect: Double { height > 0 ? Double(width) / Double(height) : 0 }
}

public enum ThermalStateFact: String, Codable, Sendable {
    case nominal, fair, serious, critical, unknown

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ThermalStateFact(rawValue: raw) ?? .unknown
    }
}

public struct HeadsetFacts: Codable, Sendable, Equatable {
    public var model: HeadsetModel
    public var modelIdentifier: String
    public var visionOSVersion: String
    public var hardwareAV1Decode: Bool
    public var captureDevices: [CaptureDeviceFact]
    /// Interface kinds from `NWPathMonitor`, such as `wifi`.
    public var networkInterfaceTypes: [String]
    public var thermalState: ThermalStateFact
    public var measuredDisplayRateHz: Double?
    /// True for a saved copy of a headset that isn't connected now. What it says
    /// about heat and display rate is out of date, so no note uses them.
    public var isFromEarlier: Bool?
    /// Game controllers connected to the Vision Pro. Nil from a build that didn't look.
    public var controllers: [ControllerFact]?
    /// Game controllers that have connected to the Vision Pro before and aren't now.
    public var knownControllers: [ControllerFact]?
    /// True while the capture viewer shows a picture from a card on the strap.
    /// Nil from a build without the viewer.
    public var captureSignal: Bool?
    /// True while the capture viewer plays the card's sound relayed by the Mac.
    public var soundFromMac: Bool?
    /// True while the capture viewer is open with its sound set to the Mac: the
    /// Mac plays its capture device's sound itself, such as to Bluetooth
    /// headphones on the Mac, and sends none (decided 19 Nov 2026).
    public var soundOnMac: Bool?
    /// True to ask the Mac to capture its sound in smaller pieces, about 8 ms
    /// less lag (measured 19 Nov 2026). A test from the viewer's Logs.
    public var soundInSmallPieces: Bool? = nil
    /// True while the viewer's sync test is on, to ask the Mac to measure the
    /// test video at its own capture device too. A test from the viewer's Logs.
    public var measuringSync: Bool? = nil
    /// The Vision Pro app's version, such as "1.1". Nil from a build before
    /// the two apps told each other, which is 1.0 or the first build of 1.1.
    public var appVersion: String? = nil

    public init(
        model: HeadsetModel,
        modelIdentifier: String,
        visionOSVersion: String,
        hardwareAV1Decode: Bool,
        captureDevices: [CaptureDeviceFact] = [],
        networkInterfaceTypes: [String] = [],
        thermalState: ThermalStateFact = .nominal,
        measuredDisplayRateHz: Double? = nil,
        isFromEarlier: Bool? = nil,
        controllers: [ControllerFact]? = nil,
        knownControllers: [ControllerFact]? = nil,
        captureSignal: Bool? = nil,
        soundFromMac: Bool? = nil
    ) {
        self.model = model
        self.modelIdentifier = modelIdentifier
        self.visionOSVersion = visionOSVersion
        self.hardwareAV1Decode = hardwareAV1Decode
        self.captureDevices = captureDevices
        self.networkInterfaceTypes = networkInterfaceTypes
        self.thermalState = thermalState
        self.measuredDisplayRateHz = measuredDisplayRateHz
        self.isFromEarlier = isFromEarlier
        self.controllers = controllers
        self.knownControllers = knownControllers
        self.captureSignal = captureSignal
        self.soundFromMac = soundFromMac
    }
}

// MARK: - What the person tells us

/// Things this app can't see, which the person can sign off themselves
/// (decided 18 Nov 2026): the keys of `PersonAnswers.saidSo` and their values.
public enum SaidSo {
    /// The console's own link to the router: `cable` or `wifi`.
    public static let console = "console"
    /// The console plugged into the capture card, with HDCP off: `ready`.
    public static let hdmi = "hdmi"
    /// Mac Virtual Display's size while it isn't showing: `standard` or `wider`.
    public static let displaySize = "display.size"
}

/// Ways to hear a game whose sound doesn't reach the Vision Pro, such as a
/// capture card on the strap, which visionOS gives no sound from (decided 18 Nov 2026).
public enum SoundWay: String, Codable, Sendable, CaseIterable {
    /// A TV or soundbar on the card's HDMI out. The Vision Pro's speakers are
    /// open, so the room's sound reaches you.
    case tv
    /// Headphones in the controller, or a headset with its own dongle in the console.
    case consoleHeadphones
    /// Relayed by the Mac from a USB HDMI stick on the card's HDMI out.
    case fromMac
    /// Bluetooth headphones through an adapter in the console.
    case consoleBluetooth
}

public enum PlayTarget: String, Codable, Sendable, CaseIterable {
    case ps5, xbox, macGames
    /// NVIDIA's cloud gaming service, played in Safari on the headset.
    case geforceNow

    /// Whether the "Multiplayer games" switch applies: Mac games and the
    /// consoles, which play online over the home's internet. GeForce NOW plays
    /// in NVIDIA's servers.
    public var hasMultiplayer: Bool { self != .geforceNow }

    /// The console this needs, if any.
    public var console: Route.Need? {
        switch self {
        case .ps5: .ps5
        case .xbox: .xbox
        case .macGames, .geforceNow: nil
        }
    }
}

public enum PlayPriority: String, Codable, Sendable, CaseIterable {
    case picture, lag, simple
}

public enum StrapKind: String, Codable, Sendable, CaseIterable {
    case none, gen1, gen2
}

/// Whether a route has been tried, and whether it was good enough.
public struct PathTrial: Codable, Sendable, Equatable {
    public var tried: Bool
    public var goodEnough: Bool

    public init(tried: Bool = false, goodEnough: Bool = false) {
        self.tried = tried
        self.goodEnough = goodEnough
    }
}

extension MacFacts {
    /// What the Vision Pro gets. USB and sound device names and personal devices
    /// are left out, because they can carry a person's name and it has no use for
    /// them. The strap's own USB link stays, under its plain name: without it the
    /// Vision Pro can't tell a strap on a USB 2 cable is plugged in at all, and
    /// would call a fast one's USB link missing. Whether there's a capture
    /// device's sound to send goes as a yes or no, without the names.
    public func sharedWithHeadset(catalogue: Catalogue) -> MacFacts {
        var shared = self
        let name = catalogue.strap.usbNames.first ?? "Vision Pro"
        shared.usbDevices = usbDevices
            .filter(catalogue.isStrapLink)
            .map { UsbDeviceFact(productName: name, vendorID: $0.vendorID, productID: $0.productID, speedMbps: $0.speedMbps) }
        shared.captureSound = captureSoundInput(catalogue: catalogue) != nil
        shared.audioInputs = []
        shared.captureDevices.removeAll(where: \.isPersonalDevice)
        return shared
    }

    /// This Mac's capture devices whose sound the Vision Pro's capture viewer
    /// can play: known cards first, then any other external video device, so a
    /// camera the catalogue doesn't know is never chosen over a real card.
    /// Webcams and the like are left out by the catalogue's `notCaptureCards`.
    public func soundCardNames(catalogue: Catalogue) -> [String] {
        let devices = captureDevices
        let known = devices.filter(catalogue.isCaptureCard)
        let possible = devices.filter(catalogue.isPossibleCaptureCard)
        return (known + possible).map(\.name).filter { !$0.isEmpty }
    }

    /// The sound input this Mac would send to the Vision Pro, from `audioInputs`.
    /// Nil when no capture device has one.
    public func captureSoundInput(catalogue: Catalogue) -> String? {
        Self.soundInput(among: audioInputs, cards: soundCardNames(catalogue: catalogue))
    }

    /// The sound input that belongs to one of these capture devices, by name, in
    /// the cards' order so the first card's own input wins. Never the Mac's own
    /// microphone or anything else: an input matches only a card's name.
    public static func soundInput(among inputs: [String], cards: [String]) -> String? {
        for card in cards.map({ $0.lowercased() }) where !card.isEmpty {
            // A device with no name would match every one.
            let match = inputs.first { input in
                let name = input.lowercased()
                return !name.isEmpty && (card == name || card.contains(name) || name.contains(card))
            }
            if let match { return match }
        }
        return nil
    }
}

/// What can't be detected. The defaults are those of a brand-new person.
public struct PersonAnswers: Codable, Sendable, Equatable {
    public var wants: Set<PlayTarget>
    public var priority: PlayPriority
    public var ownsPS5: Bool
    public var ownsXbox: Bool
    /// What the person said. Use `SetupFacts.ownsCaptureCard(catalogue:)` to
    /// include detection, which overrides this.
    public var ownsCaptureCard: Bool
    /// Owning a device isn't the same as pairing it with this app. Mac Virtual
    /// Display and Remote Play in the Vision Pro work with no pairing at all.
    public var ownsMac: Bool
    public var ownsHeadset: Bool
    public var strap: StrapKind
    /// Plays games online with other people. Until then, what only multiplayer
    /// games need shows faint.
    public var playsMultiplayer: Bool
    /// Green means the best with the hardware you have, rather than the best
    /// anyone can get: a better way that needs gear you don't have no longer
    /// makes a platform yellow, though its verdict still says what's better.
    public var judgesByOwnHardware: Bool
    /// By route id, for example `ps5-vision-captain`.
    public var pathTrials: [String: PathTrial]
    /// Steps with an `askPerson` check that the person ticked. See `Route.stepKey`.
    public var confirmedSteps: Set<String>
    /// When the person last changed any of this. Between the two apps, the
    /// newest answers win. Nil until the person changes something.
    public var changedOn: Date?
    /// How they hear a way whose sound doesn't reach the Vision Pro, such as a
    /// capture card on the strap. Nil until they choose.
    public var soundWay: SoundWay?
    /// What they said about things this app can't see, by `SaidSo` key, such as
    /// the console's link being a cable. What the app can see always wins.
    public var saidSo: [String: String]
    /// The way they chose to play each platform, by platform: route ids. A
    /// platform not here shows the way this app thinks is best.
    public var chosenWays: [String: String]

    public init(
        wants: Set<PlayTarget> = [.ps5, .macGames],
        priority: PlayPriority = .picture,
        ownsPS5: Bool = false,
        ownsXbox: Bool = false,
        ownsCaptureCard: Bool = false,
        ownsMac: Bool = false,
        ownsHeadset: Bool = false,
        strap: StrapKind = .none,
        playsMultiplayer: Bool = false,
        judgesByOwnHardware: Bool = false,
        pathTrials: [String: PathTrial] = [:],
        confirmedSteps: Set<String> = [],
        changedOn: Date? = nil,
        soundWay: SoundWay? = nil,
        saidSo: [String: String] = [:],
        chosenWays: [String: String] = [:]
    ) {
        self.wants = wants
        self.priority = priority
        self.ownsPS5 = ownsPS5
        self.ownsXbox = ownsXbox
        self.ownsCaptureCard = ownsCaptureCard
        self.ownsMac = ownsMac
        self.ownsHeadset = ownsHeadset
        self.strap = strap
        self.playsMultiplayer = playsMultiplayer
        self.judgesByOwnHardware = judgesByOwnHardware
        self.pathTrials = pathTrials
        self.confirmedSteps = confirmedSteps
        self.changedOn = changedOn
        self.soundWay = soundWay
        self.saidSo = saidSo
        self.chosenWays = chosenWays
    }

    // Saved answers must survive new fields being added later, and answers from
    // a newer app can hold values this build doesn't know. Those are left out.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PersonAnswers()
        wants = try c.decodeIfPresent([String].self, forKey: .wants).map { Set($0.compactMap(PlayTarget.init(rawValue:))) } ?? defaults.wants
        priority = try c.decodeIfPresent(String.self, forKey: .priority).flatMap(PlayPriority.init(rawValue:)) ?? defaults.priority
        ownsPS5 = try c.decodeIfPresent(Bool.self, forKey: .ownsPS5) ?? defaults.ownsPS5
        ownsXbox = try c.decodeIfPresent(Bool.self, forKey: .ownsXbox) ?? defaults.ownsXbox
        ownsCaptureCard = try c.decodeIfPresent(Bool.self, forKey: .ownsCaptureCard) ?? defaults.ownsCaptureCard
        ownsMac = try c.decodeIfPresent(Bool.self, forKey: .ownsMac) ?? defaults.ownsMac
        ownsHeadset = try c.decodeIfPresent(Bool.self, forKey: .ownsHeadset) ?? defaults.ownsHeadset
        strap = try c.decodeIfPresent(String.self, forKey: .strap).flatMap(StrapKind.init(rawValue:)) ?? defaults.strap
        playsMultiplayer = try c.decodeIfPresent(Bool.self, forKey: .playsMultiplayer) ?? defaults.playsMultiplayer
        judgesByOwnHardware = try c.decodeIfPresent(Bool.self, forKey: .judgesByOwnHardware) ?? defaults.judgesByOwnHardware
        pathTrials = SensibleValues.capped(try c.decodeIfPresent([String: PathTrial].self, forKey: .pathTrials) ?? defaults.pathTrials, to: SensibleValues.mostAnswers)
        let steps = try c.decodeIfPresent(Set<String>.self, forKey: .confirmedSteps) ?? defaults.confirmedSteps
        confirmedSteps = steps.count > SensibleValues.mostSteps ? Set(steps.sorted().prefix(SensibleValues.mostSteps)) : steps
        changedOn = try c.decodeIfPresent(Date.self, forKey: .changedOn)
        soundWay = try c.decodeIfPresent(String.self, forKey: .soundWay).flatMap(SoundWay.init(rawValue:))
        saidSo = SensibleValues.capped(try c.decodeIfPresent([String: String].self, forKey: .saidSo) ?? defaults.saidSo, to: SensibleValues.mostAnswers)
        chosenWays = SensibleValues.capped(try c.decodeIfPresent([String: String].self, forKey: .chosenWays) ?? defaults.chosenWays, to: SensibleValues.mostAnswers)
    }

    /// For an "I have one" button beside something a route still needs.
    public mutating func markOwned(_ need: Route.Need) {
        switch need {
        case .mac: ownsMac = true
        case .headset: ownsHeadset = true
        case .ps5: ownsPS5 = true
        case .xbox: ownsXbox = true
        case .captureCard: ownsCaptureCard = true
        case .strapGen2: strap = .gen2
        }
    }

    /// For an "I don't have one" button: stops planning around that console.
    public mutating func stopWanting(_ need: Route.Need) {
        wants = wants.filter { $0.console != need }
    }

    /// The newer of two sets of answers. With no date on either, this one stays.
    ///
    /// - Parameter fromOlderApp: the other answers came from an app too old to
    ///   know how the game is heard, what was said about things it can't see,
    ///   or the ways chosen. It drops those when it reads ours, so its copy
    ///   says nothing about them, and ours are kept.
    public func newest(_ other: PersonAnswers, fromOlderApp: Bool = false) -> PersonAnswers {
        guard let theirs = other.changedOn else { return self }
        guard let ours = changedOn else { return other.keeping(self, when: fromOlderApp) }
        if theirs > ours { return other.keeping(self, when: fromOlderApp) }
        guard theirs == ours else { return self }
        // The same change on both, but an older app saved it without what it
        // didn't know. Once that app is updated its copy still lacks them, so
        // whichever side is missing one takes it from the other, and the two agree.
        var filled = self
        if filled.soundWay == nil { filled.soundWay = other.soundWay }
        if filled.saidSo.isEmpty { filled.saidSo = other.saidSo }
        if filled.chosenWays.isEmpty { filled.chosenWays = other.chosenWays }
        return filled
    }

    /// These answers with what only a newer app knows taken from `ours`.
    private func keeping(_ ours: PersonAnswers, when fromOlderApp: Bool) -> PersonAnswers {
        guard fromOlderApp else { return self }
        var kept = self
        kept.soundWay = ours.soundWay
        kept.saidSo = ours.saidSo
        kept.chosenWays = ours.chosenWays
        return kept
    }
}

// MARK: - Test results

/// One run of the encode test at one size.
///
/// A value too absurd to be real can only come from a bug or a damaged file, so it
/// fails to decode. A result can arrive from another device, and every view shows it.
public struct EncodeRun: Codable, Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var fps: Int
    public var medianMs: Double
    public var p95Ms: Double
    public var framesDropped: Int

    public init(width: Int, height: Int, fps: Int, medianMs: Double, p95Ms: Double, framesDropped: Int) {
        self.width = width
        self.height = height
        self.fps = fps
        self.medianMs = medianMs
        self.p95Ms = p95Ms
        self.framesDropped = framesDropped
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        width = try c.decode(Int.self, forKey: .width)
        height = try c.decode(Int.self, forKey: .height)
        fps = try c.decode(Int.self, forKey: .fps)
        medianMs = try c.decode(Double.self, forKey: .medianMs)
        p95Ms = try c.decode(Double.self, forKey: .p95Ms)
        framesDropped = try c.decode(Int.self, forKey: .framesDropped)
        try SensibleValues.require(
            (0...100_000).contains(width) && (0...100_000).contains(height) && (0...10_000).contains(fps) && framesDropped >= 0,
            SensibleValues.milliseconds.contains(medianMs),
            SensibleValues.milliseconds.contains(p95Ms)
        )
    }
}

public struct EncodeTestResult: Codable, Sendable, Equatable {
    public var runs: [EncodeRun]
    public var measuredOn: Date
    /// The runs from the test before this one, so one bad pass doesn't decide a purchase.
    public var previousRuns: [EncodeRun]?

    public init(runs: [EncodeRun], measuredOn: Date = Date(), previousRuns: [EncodeRun]? = nil) {
        self.runs = runs
        self.measuredOn = measuredOn
        self.previousRuns = previousRuns
    }
}

public enum SharpnessResolution: Int, Codable, Sendable, CaseIterable {
    case p1080 = 1080
    case p1440 = 1440
    case p2160 = 2160
}

public struct SharpnessResult: Codable, Sendable, Equatable {
    public var screenWidthDegrees: Double
    /// The lowest resolution that looked the same as 4K. `.p2160` means 4K looked sharper than both.
    public var lowestSameAs4K: SharpnessResolution
    public var measuredOn: Date

    public init(screenWidthDegrees: Double, lowestSameAs4K: SharpnessResolution, measuredOn: Date = Date()) {
        self.screenWidthDegrees = screenWidthDegrees
        self.lowestSameAs4K = lowestSameAs4K
        self.measuredOn = measuredOn
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        screenWidthDegrees = try c.decode(Double.self, forKey: .screenWidthDegrees)
        lowestSameAs4K = try c.decode(SharpnessResolution.self, forKey: .lowestSameAs4K)
        measuredOn = try c.decode(Date.self, forKey: .measuredOn)
        try SensibleValues.require((0...360).contains(screenWidthDegrees))
    }
}

public enum SmoothnessRating: String, Codable, Sendable, CaseIterable {
    case smooth, slightStutter, poor
}

public struct SmoothnessResult: Codable, Sendable, Equatable {
    public var measuredRateBeforeHz: Double?
    public var measuredRateAfterHz: Double?
    public var reached120Hz: Bool
    public var personRating: SmoothnessRating?
    public var measuredOn: Date

    public init(measuredRateBeforeHz: Double?, measuredRateAfterHz: Double?, reached120Hz: Bool, personRating: SmoothnessRating?, measuredOn: Date = Date()) {
        self.measuredRateBeforeHz = measuredRateBeforeHz
        self.measuredRateAfterHz = measuredRateAfterHz
        self.reached120Hz = reached120Hz
        self.personRating = personRating
        self.measuredOn = measuredOn
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        measuredRateBeforeHz = try c.decodeIfPresent(Double.self, forKey: .measuredRateBeforeHz)
        measuredRateAfterHz = try c.decodeIfPresent(Double.self, forKey: .measuredRateAfterHz)
        reached120Hz = try c.decode(Bool.self, forKey: .reached120Hz)
        // A rating from a newer app counts as not rated, and the rates still count.
        personRating = try c.decodeIfPresent(String.self, forKey: .personRating).flatMap(SmoothnessRating.init(rawValue:))
        measuredOn = try c.decode(Date.self, forKey: .measuredOn)
        try SensibleValues.require(
            SensibleValues.displayRate.contains(measuredRateBeforeHz ?? 0),
            SensibleValues.displayRate.contains(measuredRateAfterHz ?? 0)
        )
    }
}

/// How far a measured value can go before it can't be real.
enum SensibleValues {
    static let mbps: ClosedRange<Double> = 0...1_000_000
    static let milliseconds: ClosedRange<Double> = 0...600_000
    static let seconds: ClosedRange<Double> = 0...3_600
    static let displayRate: ClosedRange<Double> = 0...10_000

    struct NotSensible: Error {}

    static func require(_ checks: Bool...) throws {
        guard checks.allSatisfy(\.self) else { throw NotSensible() }
    }

    /// The most a list that the other device can add to is kept at. Each holds
    /// a handful in real use; without a limit a faulty or hostile peer could
    /// grow what's saved and sent until nothing more fits.
    static let mostConnections = 32
    static let mostAnswers = 64
    static let mostSteps = 512

    /// False for a date more than a day ahead of this device's clock. Clocks
    /// differ a little between two devices, never by that much, and a result
    /// dated far ahead would stay "newest" over every real one after it.
    static func isNotAhead(_ date: Date) -> Bool {
        date.timeIntervalSinceNow < 24 * 60 * 60
    }

    /// The first `most` entries by key, so both devices keep the same ones.
    static func capped<Value>(_ entries: [String: Value], to most: Int) -> [String: Value] {
        guard entries.count > most else { return entries }
        return Dictionary(uniqueKeysWithValues: entries.sorted { $0.key < $1.key }.prefix(most).map { ($0.key, $0.value) })
    }
}

/// macOS's own network test, `networkQuality`, run on the Mac against Apple's
/// servers: how fast this Mac's internet is, and how much delay it adds while
/// it's busy, which is what makes online games lag.
public struct InternetTestResult: Codable, Sendable, Equatable {
    public var downloadMbps: Double
    public var uploadMbps: Double
    /// Round trip with nothing else going on.
    public var idleDelayMs: Double
    /// Round trip while the line is busy: 60,000 ms over the test's responsiveness, in round trips a minute.
    public var busyDelayMs: Double
    public var measuredOn: Date
    /// `macConnectionKey` when it was measured. A result from another connection is out of date.
    public var macConnection: String?
    /// For a test run in the Vision Pro, `headsetConnectionKey` when it was
    /// measured, such as "ethernet". A result from its other link is out of date.
    public var headsetConnection: String?

    public init(downloadMbps: Double, uploadMbps: Double, idleDelayMs: Double, busyDelayMs: Double, measuredOn: Date = Date(), macConnection: String? = nil, headsetConnection: String? = nil) {
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.idleDelayMs = idleDelayMs
        self.busyDelayMs = busyDelayMs
        self.measuredOn = measuredOn
        self.macConnection = macConnection
        self.headsetConnection = headsetConnection
    }

    // Results arrive from the other device and from saved files. One with
    // numbers that can't be real is refused, as the other results' are, rather
    // than shown: a speed too large for a whole number would stop the app.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        downloadMbps = try c.decode(Double.self, forKey: .downloadMbps)
        uploadMbps = try c.decode(Double.self, forKey: .uploadMbps)
        idleDelayMs = try c.decode(Double.self, forKey: .idleDelayMs)
        busyDelayMs = try c.decode(Double.self, forKey: .busyDelayMs)
        measuredOn = try c.decode(Date.self, forKey: .measuredOn)
        macConnection = try c.decodeIfPresent(String.self, forKey: .macConnection)
        headsetConnection = try c.decodeIfPresent(String.self, forKey: .headsetConnection)
        try SensibleValues.require(
            SensibleValues.mbps.contains(downloadMbps),
            SensibleValues.mbps.contains(uploadMbps),
            SensibleValues.milliseconds.contains(idleDelayMs),
            SensibleValues.milliseconds.contains(busyDelayMs)
        )
    }

    /// From `networkQuality -c`. Nil when it has no responsiveness, such as with no internet.
    public init?(networkQualityJSON data: Data, measuredOn: Date = Date(), macConnection: String?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rpm = (json["responsiveness"] as? NSNumber)?.doubleValue, rpm > 0 else { return nil }
        let download = (json["dl_throughput"] as? NSNumber)?.doubleValue ?? 0
        let upload = (json["ul_throughput"] as? NSNumber)?.doubleValue ?? 0
        self.init(
            downloadMbps: download / 1_000_000,
            uploadMbps: upload / 1_000_000,
            idleDelayMs: (json["base_rtt"] as? NSNumber)?.doubleValue ?? 0,
            busyDelayMs: 60_000 / rpm,
            measuredOn: measuredOn,
            macConnection: macConnection
        )
    }
}

public struct TestResults: Codable, Sendable, Equatable {
    public var network: NetworkTestResult?
    public var encode: EncodeTestResult?
    public var sharpness: SharpnessResult?
    public var smoothness: SmoothnessResult?
    /// This Mac's internet, from macOS's own network test.
    public var internet: InternetTestResult?
    /// The Vision Pro's internet, from its own test, which a stream from the
    /// internet, such as GeForce NOW's, travels.
    public var headsetInternet: InternetTestResult?
    /// How steadily the connection carried a stream, from the stream test that
    /// follows the network test. Nil from a build without it.
    public var stream: StreamTestResult?
    /// The latest network result for each way the two have been connected, by
    /// `networkConnectionKey`, such as with the Vision Pro on Ethernet and on
    /// Wi-Fi, so switching back brings that connection's own result back.
    public var networkByConnection: [String: NetworkTestResult]?

    public init(network: NetworkTestResult? = nil, encode: EncodeTestResult? = nil, sharpness: SharpnessResult? = nil, smoothness: SmoothnessResult? = nil, internet: InternetTestResult? = nil, headsetInternet: InternetTestResult? = nil, networkByConnection: [String: NetworkTestResult]? = nil, stream: StreamTestResult? = nil) {
        self.stream = stream
        self.network = network
        self.encode = encode
        self.sharpness = sharpness
        self.smoothness = smoothness
        self.internet = internet
        self.headsetInternet = headsetInternet
        self.networkByConnection = networkByConnection
    }

    /// A new network result, kept as the latest and as its connection's own.
    public mutating func recordNetwork(_ result: NetworkTestResult, on key: String?) {
        network = network.map { $0.measuredOn > result.measuredOn ? $0 : result } ?? result
        if let key {
            var byKey = networkByConnection ?? [:]
            if byKey[key].map({ $0.measuredOn < result.measuredOn }) ?? true { byKey[key] = result }
            networkByConnection = byKey
        }
    }

    // One bad or unknown result leaves out only itself, not the rest of the message.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A result dated well ahead of now isn't kept either: it would win
        // "newest" over every real one that follows.
        func real<T>(_ result: T?, _ date: (T) -> Date) -> T? {
            result.flatMap { SensibleValues.isNotAhead(date($0)) ? $0 : nil }
        }
        network = real((try? c.decodeIfPresent(NetworkTestResult.self, forKey: .network)) ?? nil, \.measuredOn)
        encode = real((try? c.decodeIfPresent(EncodeTestResult.self, forKey: .encode)) ?? nil, \.measuredOn)
        sharpness = real((try? c.decodeIfPresent(SharpnessResult.self, forKey: .sharpness)) ?? nil, \.measuredOn)
        smoothness = real((try? c.decodeIfPresent(SmoothnessResult.self, forKey: .smoothness)) ?? nil, \.measuredOn)
        internet = real((try? c.decodeIfPresent(InternetTestResult.self, forKey: .internet)) ?? nil, \.measuredOn)
        headsetInternet = real((try? c.decodeIfPresent(InternetTestResult.self, forKey: .headsetInternet)) ?? nil, \.measuredOn)
        stream = real((try? c.decodeIfPresent(StreamTestResult.self, forKey: .stream)) ?? nil, \.measuredOn)
        let byConnection = (try? c.decodeIfPresent([String: NetworkTestResult].self, forKey: .networkByConnection)) ?? nil
        networkByConnection = byConnection.map { Self.newestConnections($0.filter { SensibleValues.isNotAhead($0.value.measuredOn) }) }
    }

    /// The most recently measured connections, up to the most that are kept.
    private static func newestConnections(_ results: [String: NetworkTestResult]) -> [String: NetworkTestResult] {
        guard results.count > SensibleValues.mostConnections else { return results }
        let newest = results.sorted { ($0.value.measuredOn, $0.key) > ($1.value.measuredOn, $1.key) }.prefix(SensibleValues.mostConnections)
        return Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
    }

    /// Combines two sets of results, keeping the newer of each kind.
    public func merging(_ other: TestResults) -> TestResults {
        func newest<T>(_ a: T?, _ b: T?, _ date: (T) -> Date) -> T? {
            guard let a else { return b }
            guard let b else { return a }
            return date(b) > date(a) ? b : a
        }
        return TestResults(
            network: newest(network, other.network, \.measuredOn),
            encode: newest(encode, other.encode, \.measuredOn),
            sharpness: newest(sharpness, other.sharpness, \.measuredOn),
            smoothness: newest(smoothness, other.smoothness, \.measuredOn),
            internet: newest(internet, other.internet, \.measuredOn),
            headsetInternet: newest(headsetInternet, other.headsetInternet, \.measuredOn),
            networkByConnection: Self.merged(networkByConnection, other.networkByConnection),
            stream: newest(stream, other.stream, \.measuredOn)
        )
    }

    /// Each connection's newer result, from either side.
    private static func merged(_ a: [String: NetworkTestResult]?, _ b: [String: NetworkTestResult]?) -> [String: NetworkTestResult]? {
        guard let a else { return b }
        guard let b else { return a }
        return newestConnections(a.merging(b) { $1.measuredOn > $0.measuredOn ? $1 : $0 })
    }
}

// MARK: - One setup

public struct SetupFacts: Codable, Sendable, Equatable {
    public var mac: MacFacts?
    public var headset: HeadsetFacts?
    public var answers: PersonAnswers
    public var testResults: TestResults
    /// What the platform screen shows, so the two apps show the same.
    public var screen: ScreenState?

    public init(mac: MacFacts? = nil, headset: HeadsetFacts? = nil, answers: PersonAnswers = PersonAnswers(), testResults: TestResults = TestResults(), screen: ScreenState? = nil) {
        self.mac = mac
        self.headset = headset
        self.answers = answers
        self.testResults = testResults
        self.screen = screen
    }

    /// Adds what the other device knows. This device keeps its own facts, takes
    /// the other device's hardware facts, and keeps the newest answers and test results.
    public func merging(peer: SetupFacts) -> SetupFacts {
        SetupFacts(
            mac: mac ?? peer.mac,
            headset: headset ?? peer.headset,
            answers: answers.newest(peer.answers),
            testResults: testResults.merging(peer.testResults),
            screen: screen.map { $0.newest(peer.screen) } ?? peer.screen
        )
    }

    private func cards(among devices: [CaptureDeviceFact], catalogue: Catalogue) -> [CaptureDeviceFact] {
        devices.filter { device in
            catalogue.isCaptureCard(device) || (answers.ownsCaptureCard && catalogue.isPossibleCaptureCard(device))
        }
    }

    /// The internet test's result, unless this Mac's connection changed since.
    public var currentInternet: InternetTestResult? {
        guard let result = testResults.internet else { return nil }
        if let measured = result.macConnection, measured != macConnectionKey(mac) { return nil }
        return result
    }

    /// How the Vision Pro reaches the router now, for its own internet result:
    /// "ethernet" or "wifi". Nil when there's no Vision Pro.
    public func headsetConnectionKey(catalogue: Catalogue) -> String? {
        guard headset != nil else { return nil }
        return headsetOnEthernet(catalogue: catalogue) ? "ethernet" : "wifi"
    }

    /// The Vision Pro's own internet result, while it's on the link it was measured on.
    public func currentHeadsetInternet(catalogue: Catalogue) -> InternetTestResult? {
        guard let result = testResults.headsetInternet, let key = headsetConnectionKey(catalogue: catalogue),
              result.headsetConnection == key else { return nil }
        return result
    }

    /// The internet as the Vision Pro gets it: its own test on its current link,
    /// or until that's run, the Mac's newest result standing in. That one
    /// measures the same internet, so it counts whatever the Mac's own
    /// connection is now; the Mac's Wi-Fi can only make it read lower.
    public func visionProInternet(catalogue: Catalogue) -> (result: InternetTestResult, fromMac: Bool)? {
        if let own = currentHeadsetInternet(catalogue: catalogue) { return (own, false) }
        return testResults.internet.map { ($0, true) }
    }

    /// Capture cards on the Mac.
    public func captureCardsOnMac(catalogue: Catalogue) -> [CaptureDeviceFact] {
        cards(among: mac?.captureDevices ?? [], catalogue: catalogue)
    }

    /// Capture cards plugged into the headset.
    public func captureCardsOnHeadset(catalogue: Catalogue) -> [CaptureDeviceFact] {
        cards(among: headset?.captureDevices ?? [], catalogue: catalogue)
    }

    /// Capture cards seen by either device: cards the catalogue knows, plus an
    /// unknown device once the person says they own a card. iPhones, iPads and
    /// anything the catalogue lists as not being a capture card are left out.
    public func detectedCaptureCards(catalogue: Catalogue) -> [CaptureDeviceFact] {
        captureCardsOnMac(catalogue: catalogue) + captureCardsOnHeadset(catalogue: catalogue)
    }

    /// Devices that could be a capture card, for the person to confirm.
    public func possibleCaptureCards(catalogue: Catalogue) -> [CaptureDeviceFact] {
        let devices = (mac?.captureDevices ?? []) + (headset?.captureDevices ?? [])
        return devices.filter(catalogue.isPossibleCaptureCard)
    }

    /// Detection overrides the answer: a real card that's plugged in is owned.
    public func ownsCaptureCard(catalogue: Catalogue) -> Bool {
        answers.ownsCaptureCard || !detectedCaptureCards(catalogue: catalogue).isEmpty
    }

    /// The Vision Pro on this Mac by a Developer Strap's cable, at the speed of
    /// its fastest link. A Vision Pro has no port of its own, so this is a strap.
    /// It's the Vision Pro on USB, the fast link a Gen 2 strap makes on a fast
    /// cable, or both. Nil when it isn't plugged in.
    public func strapLink(catalogue: Catalogue) -> UsbDeviceFact? {
        let usb = mac?.usbDevices.first(where: catalogue.isStrapLink)
        guard let fast = mac?.strapPort?.usb4Link else { return usb }
        var link = usb ?? UsbDeviceFact(productName: catalogue.strap.usbNames.first ?? "", vendorID: catalogue.strap.vendorID, productID: 0)
        // The USB link's own speed says nothing once the fast link is up.
        link.speedMbps = fast.speedMbps
        return link
    }

    /// True when the strap's fast link is up but its USB link isn't. On 5 Nov
    /// 2026 Mac Virtual Display went over the USB link with both up, and over
    /// Wi-Fi once the USB link dropped, so it seems to need the USB link.
    public func strapMissingUSBLink(catalogue: Catalogue) -> Bool {
        mac?.strapPort?.usb4Link != nil && mac?.usbDevices.contains(where: catalogue.isStrapLink) != true
    }

    /// Which strap is plugged in, from its identity when the catalogue knows it.
    /// Nil when it isn't plugged in or isn't known.
    public func detectedStrapKind(catalogue: Catalogue) -> StrapKind? {
        guard strapLink(catalogue: catalogue) != nil, let id = mac?.strapPort?.strapProductID else { return nil }
        return catalogue.strap.versions.first { $0.productID == id }?.kind
    }

    /// The strap, as detected, or as the person said when it can't be told.
    public func strapKind(catalogue: Catalogue) -> StrapKind {
        detectedStrapKind(catalogue: catalogue) ?? answers.strap
    }

    /// A strap that meets a route's need for a Gen 2 strap. One plugged in counts,
    /// as a capture card does, unless it's known to be a Gen 1, from its identity
    /// or from what the person said. So does one carrying an Ethernet adapter.
    public func meetsStrapNeed(catalogue: Catalogue) -> Bool {
        if strapLink(catalogue: catalogue) != nil { return strapKind(catalogue: catalogue) != .gen1 }
        if !captureCardsOnHeadset(catalogue: catalogue).isEmpty { return answers.strap != .gen1 }
        if headsetOnEthernet(catalogue: catalogue) { return answers.strap != .gen1 }
        return answers.strap == .gen2
    }

    /// True when the Vision Pro says it's on Ethernet. It has no port of its own,
    /// so that's a USB Ethernet adapter in a Developer Strap. The strap has one
    /// port, so while it's cabled to this Mac, a wired link is that cable instead.
    public func headsetOnEthernet(catalogue: Catalogue) -> Bool {
        headset?.networkInterfaceTypes.contains("wired") == true && strapLink(catalogue: catalogue) == nil
    }

    /// A strap in use: cabled to this Mac, or carrying an Ethernet adapter.
    public func hasStrapInUse(catalogue: Catalogue) -> Bool {
        strapLink(catalogue: catalogue) != nil || headsetOnEthernet(catalogue: catalogue)
            || !captureCardsOnHeadset(catalogue: catalogue).isEmpty
    }

    /// How the person hears a way whose sound doesn't reach the Vision Pro: the
    /// Mac's relay while it plays, otherwise what they chose.
    public var soundWay: SoundWay? {
        headset?.soundFromMac == true ? .fromMac : answers.soundWay
    }

    /// A card on the strap whose picture the Vision Pro's viewer is showing.
    public func captureSignalOnHeadset(catalogue: Catalogue) -> Bool {
        headset?.captureSignal == true && !captureCardsOnHeadset(catalogue: catalogue).isEmpty
    }

    /// The strap's USB speed when it's USB 2 or slower, such as 480. Nil when
    /// it's faster, unknown, or not plugged in.
    public func slowStrapMbps(catalogue: Catalogue) -> Int? {
        guard let speed = strapLink(catalogue: catalogue)?.speedMbps, speed <= catalogue.strap.slowLinkMbps else { return nil }
        return speed
    }

    /// What's wrong with the strap's link and what would fix it: USB 2 speed,
    /// naming the slow part when this Mac can see it, or a fast link without
    /// the USB link Mac Virtual Display uses. Nil when nothing is.
    public func strapWarningWords(catalogue: Catalogue) -> String? {
        strapWarning(catalogue: catalogue)?.text
    }

    /// The same, with what to do about it, such as swapping the cable.
    public func strapWarning(catalogue: Catalogue) -> LinkWarning? {
        if strapMissingUSBLink(catalogue: catalogue) {
            return LinkWarning(fix: catalogue.text(.fixStrapReplug), text: catalogue.text(.strapNoUSBLink))
        }
        guard let speed = slowStrapMbps(catalogue: catalogue) else { return nil }
        let key: ScreenText
        let fix: ScreenText
        let port = mac?.strapPort
        if strapKind(catalogue: catalogue) == .gen1 {
            key = .strapSlowGen1
            fix = .fixStrapGen1
        } else if let port, !port.portTransports.isEmpty, !port.portIsFast {
            key = .strapSlowPort
            fix = .fixStrapPort
        } else if let port, let cableSpeed = port.cable?.highestSpeedMbps, cableSpeed <= catalogue.strap.slowLinkMbps {
            key = .strapSlowCable
            fix = .fixStrapCable
        } else if let port, port.cable == nil, port.portNumber != nil {
            key = .strapSlowNoChip
            fix = .fixStrapCable
        } else if port?.cable != nil {
            key = .strapSlowReplug
            fix = .fixStrapReplug
        } else {
            key = .checkStrapSlow
            fix = .fixStrapCable
        }
        return LinkWarning(fix: catalogue.text(fix), text: catalogue.text(key, value: speedWords(speed)))
    }
}

extension ClosedRange<Double> {
    /// The nearest value in range. Anything that isn't a number gives the lowest.
    func clamping(_ value: Double) -> Double {
        value.isNaN ? lowerBound : Swift.min(Swift.max(value, lowerBound), upperBound)
    }
}

extension MacFacts {
    /// True when the Vision Pro is on this Mac by a strap's cable: on USB, on
    /// the fast link a Gen 2 strap makes on a fast cable, or both.
    public func hasStrapCable(catalogue: Catalogue) -> Bool {
        usbDevices.contains(where: catalogue.isStrapLink) || strapPort?.usb4Link != nil
    }
}
