// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
func p(_ d: AVCaptureDevice, _ o: AVCaptureVideoDataOutput, _ s: AVCaptureSession) throws {
  let i = try AVCaptureDeviceInput(device: d); _ = i
  _ = o.__availableVideoCVPixelFormatTypes
}
