import AVFoundation
func p(_ s: AVCaptureSession) { _ = s.isMultitaskingCameraAccessSupported; s.isMultitaskingCameraAccessEnabled = true }
