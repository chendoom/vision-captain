// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import VisionHDMICore

extension AppModel {
    // MARK: Remote Play

    /// Sends this Mac's Remote Play sign-in and pairings to the Vision Pro
    /// over the paired link, and says in words how that went.
    func sendRemotePlayToHeadset() async -> String {
        guard let link, isConnected, let text = RemotePlayCenter.savedText else {
            return catalogue.text(.rpSendNotConnected)
        }
        switch await link.sendRemotePlayHandover(text) {
        case true?: return catalogue.text(.rpSendTaken)
        case false?: return catalogue.text(.rpSendRefused)
        case nil: return catalogue.text(.rpSendNoAnswer)
        }
    }
}
