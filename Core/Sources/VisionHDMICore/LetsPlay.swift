// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

// What the Let's play dialog says in each app. A way that starts on the Mac,
// such as a Mac game in Steam, shows its steps in both. A way that starts in
// the Vision Pro, such as GeForce NOW in Safari, sends you there from the Mac,
// naming the button to tap; there, Mac Virtual Display is closed first, because
// the game plays in the Vision Pro and the Mac's picture would share its network.

/// Whether Mac Virtual Display is showing, as the app knows it.
public enum VirtualDisplayState: Sendable, Equatable {
    case open, closed
    /// The Mac isn't connected, so it can't say.
    case unknown
}

/// What the Let's play dialog shows in one app.
public struct PlaySheet: Sendable, Equatable {
    /// On the device the way starts on: says so, first and plainly (decided 18 Nov 2026).
    public var startHere: String? = nil
    /// On the Mac, for a way that starts in the Vision Pro: go there, and what
    /// to tap. It takes the place of the steps.
    public var moveToHeadset: String?
    /// In the Vision Pro, for a way that starts on the Mac: go there. It takes
    /// the place of the steps.
    public var moveToMac: String? = nil
    /// In the Vision Pro, for a way that starts there: close Mac Virtual
    /// Display first. Nil once it's closed.
    public var closeVirtualDisplay: String?
    public var steps: [String]
    /// The button that starts the game, in the Vision Pro only.
    public var link: PlayGuide.Link?
    /// A button that opens Vision Captain's capture viewer, in the Vision Pro only.
    public var opensViewer = false
    /// Vision Captain plays this way itself, by Remote Play, in the Vision Pro
    /// only: the dialog there offers Play.
    public var remotePlay = false
}

extension PlayGuide {
    /// The dialog in the app on `device`, the Mac or the Vision Pro.
    ///
    /// - Parameter otherAppNeedsUpdate: the app on the other device is connected
    ///   and too old to open this platform, so sending the person there would
    ///   be a dead end: it says to update that app first.
    public func sheet(on device: StepPlace, virtualDisplay: VirtualDisplayState, otherAppNeedsUpdate: Bool = false, catalogue: Catalogue) -> PlaySheet {
        guard startsOn == .headset else {
            if device == .headset {
                return PlaySheet(moveToMac: catalogue.text(otherAppNeedsUpdate ? .letsPlayUpdateMac : .letsPlayMoveMac), steps: [])
            }
            return PlaySheet(startHere: catalogue.text(.letsPlayStartMac), steps: steps)
        }
        if device != .headset {
            // Name the button only when it starts the game, such as Open GeForce
            // NOW, not when it gets an app from the App Store.
            let starts = viewer ? catalogue.text(.captureViewerOpen) : remotePlay ? catalogue.text(.remotePlayPlay) : link.flatMap { $0.url.url.host == "apps.apple.com" ? nil : $0.title }
            let move = starts.map { catalogue.text(.letsPlayMoveLink, value: $0) } ?? catalogue.text(.letsPlayMove)
            return PlaySheet(moveToHeadset: otherAppNeedsUpdate ? catalogue.text(.letsPlayUpdateHeadset) : move, steps: [])
        }
        let close: String? = switch virtualDisplay {
        case .open: catalogue.text(.letsPlayCloseDisplay)
        case .unknown: catalogue.text(.letsPlayCloseDisplayIfOpen)
        case .closed: nil
        }
        return PlaySheet(startHere: catalogue.text(.letsPlayStartHeadset), closeVirtualDisplay: close, steps: steps, link: link, opensViewer: viewer, remotePlay: remotePlay)
    }
}
