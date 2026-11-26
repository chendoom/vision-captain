// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import GameController
import RemotePlayKit
import AVFoundation
import os
import RealityKit
import Spatial
import SwiftUI
import UIKit
import VisionHDMICore

#if DEBUG
extension CaptureViewerModel {
    /// 1920 × 1080 colour bars, with a white block in the top-left corner and a
    /// red stripe along the top, so a picture upside down or mirrored shows.
    /// An image file as a 1920 by 1080 picture, filling it.
    static func picture(fromFile path: String) -> CVPixelBuffer? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &made)
        guard let made else { return nil }
        CVPixelBufferLockBaseAddress(made, [])
        defer { CVPixelBufferUnlockBaseAddress(made, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(made), width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(made), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        return made
    }

    static func colourBars() -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &made)
        guard let made else { return nil }
        CVPixelBufferLockBaseAddress(made, [])
        defer { CVPixelBufferUnlockBaseAddress(made, []) }
        guard let base = CVPixelBufferGetBaseAddress(made) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(made)
        // Blue, green, red, as BGRA stores them.
        let bars: [(UInt8, UInt8, UInt8)] = [(235, 235, 235), (16, 235, 235), (235, 235, 16), (16, 235, 16), (235, 16, 235), (16, 16, 235), (235, 16, 16), (16, 16, 16)]
        for y in 0..<1080 {
            let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<1920 {
                var colour = bars[x * bars.count / 1920]
                if y < 40 { colour = (16, 16, 235) }
                if x < 240, y < 160 { colour = (255, 255, 255) }
                row[x * 4] = colour.0
                row[x * 4 + 1] = colour.1
                row[x * 4 + 2] = colour.2
                row[x * 4 + 3] = 255
            }
        }
        return made
    }
}
#endif
