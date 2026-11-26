// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
func p(_ s: AVCaptureSession) { _ = s.isMultitaskingCameraAccessSupported; s.isMultitaskingCameraAccessEnabled = true }
