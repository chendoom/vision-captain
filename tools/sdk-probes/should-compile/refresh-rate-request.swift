// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import AVKit
import UIKit
import QuartzCore

// How an app asks visionOS for a display rate. ALVR's visionOS client uses this pattern.
// Apple's header calls it a hint, honoured only when user settings allow it.
func request(rate: Float, format: CMFormatDescription, window: UIWindow, link: CADisplayLink) {
  window.avDisplayManager.preferredDisplayCriteria = AVDisplayCriteria(refreshRate: rate, formatDescription: format)
  _ = window.avDisplayManager.isDisplayCriteriaMatchingEnabled
  link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
}
