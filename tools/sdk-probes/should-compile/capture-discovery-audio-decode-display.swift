// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import AVFAudio
import CoreMedia
import CoreVideo
import VideoToolbox
import Metal
import RealityKit
import Network
import CompositorServices
func probeOK() {
  let s = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)
  for d in s.devices {
    _ = d.uniqueID; _ = d.localizedName; _ = d.manufacturer; _ = d.modelID; _ = d.isConnected; _ = d.isSuspended
    for f in d.formats {
      _ = CMFormatDescriptionGetMediaSubType(f.formatDescription)
      _ = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
      _ = f.videoSupportedFrameRateRanges
    }
    _ = d.activeFormat; _ = d.activeVideoMinFrameDuration; _ = d.activeVideoMaxFrameDuration
    try? d.lockForConfiguration(); d.unlockForConfiguration()
  }
  let out = AVCaptureVideoDataOutput()
  out.alwaysDiscardsLateVideoFrames = true
  out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
  let cs = AVCaptureSession(); _ = cs.isInterrupted
  // Audio routes that survive on visionOS
  let a = AVAudioSession.sharedInstance()
  _ = a.availableInputs
  try? a.setPreferredInput(nil)
  _ = AVAudioSession.Port.usbAudio
  _ = AVAudioEngine().inputNode
  // Decode and display
  _ = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
  _ = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
  _ = kVTDecompressionPropertyKey_RealTime
  var c: CVMetalTextureCache?; _ = CVMetalTextureCacheCreate(nil,nil,MTLCreateSystemDefaultDevice()!,nil,&c)
  _ = AVSampleBufferDisplayLayer()
  _ = AVSampleBufferVideoRenderer()
  _ = NWBrowser.self; _ = NWListener.self; _ = NWProtocolQUIC.Options()
}
import SwiftUI
func lowLevel() {
  let d = LowLevelTexture.Descriptor(pixelFormat: .bgra8Unorm_srgb, width: 8, height: 8, depth: 1, mipmapLevelCount: 1, textureUsage: [.shaderRead, .shaderWrite])
  _ = d
  _ = LowLevelDeviceResource.self
}
