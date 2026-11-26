// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CoreGraphics
import CoreText
import Foundation
import VisionHDMICore

extension SharpnessResolution {
    var pixelHeight: Int { rawValue }
    var pixelWidth: Int { rawValue * 16 / 9 }

    /// Such as `1080p`. 4K is the name people know.
    var label: String { self == .p2160 ? "4K" : "\(rawValue)p" }
}

/// The sharpness chart: fine lines, small text and a detailed colour section.
///
/// It's drawn from scratch at each size, never scaled from one image. Every
/// measurement is in the units of a 3840×2160 canvas, so all three charts show the
/// same picture, and detail too fine for a lower resolution is lost just as it
/// would be in real video at that resolution.
enum TestChart {
    struct DrawingFailed: Error {}

    private static let canvas = CGSize(width: 3840, height: 2160)

    /// Safe to call off the main thread.
    static func makeImage(for resolution: SharpnessResolution) throws -> CGImage {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: resolution.pixelWidth,
                  height: resolution.pixelHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            throw DrawingFailed()
        }

        // Canvas units, with the origin at the top left.
        context.translateBy(x: 0, y: CGFloat(resolution.pixelHeight))
        context.scaleBy(x: CGFloat(resolution.pixelWidth) / canvas.width, y: -CGFloat(resolution.pixelHeight) / canvas.height)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(false)
        context.setShouldSubpixelPositionFonts(true)

        draw(in: context)

        guard let image = context.makeImage() else { throw DrawingFailed() }
        return image
    }

    private static func draw(in c: CGContext) {
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(origin: .zero, size: canvas))

        drawStar(in: c, centre: CGPoint(x: 520, y: 540), radius: 470, spokes: 144)
        drawGratings(in: c, frame: CGRect(x: 1060, y: 60, width: 820, height: 960))
        drawText(in: c, frame: CGRect(x: 1960, y: 60, width: 1820, height: 960))
        drawMosaic(in: c, frame: CGRect(x: 0, y: 1080, width: 1920, height: 1080))
        drawColourBands(in: c, frame: CGRect(x: 1920, y: 1080, width: 1920, height: 1080))
    }

    // MARK: Fine lines

    /// Black wedges that narrow towards the centre. The blur circle in the middle
    /// grows as the resolution falls.
    private static func drawStar(in c: CGContext, centre: CGPoint, radius: CGFloat, spokes: Int) {
        c.setFillColor(gray: 0, alpha: 1)
        let step = 2 * CGFloat.pi / CGFloat(spokes)
        for spoke in 0..<spokes {
            let start = CGFloat(spoke) * step
            let end = start + step / 2
            c.move(to: centre)
            c.addLine(to: CGPoint(x: centre.x + radius * cos(start), y: centre.y + radius * sin(start)))
            c.addLine(to: CGPoint(x: centre.x + radius * cos(end), y: centre.y + radius * sin(end)))
            c.closePath()
        }
        c.fillPath()
    }

    /// Blocks of parallel lines, from 1 canvas unit wide up to 6.
    private static func drawGratings(in c: CGContext, frame: CGRect) {
        let lineWidths: [CGFloat] = [1, 1.5, 2, 3, 4, 6]
        let gap: CGFloat = 16
        let blockWidth = (frame.width - gap * CGFloat(lineWidths.count - 1)) / CGFloat(lineWidths.count)
        let blockHeight = (frame.height - gap * 2) / 3
        c.setFillColor(gray: 0, alpha: 1)

        for (index, lineWidth) in lineWidths.enumerated() {
            let x = frame.minX + CGFloat(index) * (blockWidth + gap)

            let upright = CGRect(x: x, y: frame.minY, width: blockWidth, height: blockHeight)
            var bars: [CGRect] = []
            var position = upright.minX
            while position < upright.maxX {
                bars.append(CGRect(x: position, y: upright.minY, width: lineWidth, height: upright.height))
                position += lineWidth * 2
            }

            let level = upright.offsetBy(dx: 0, dy: blockHeight + gap)
            position = level.minY
            while position < level.maxY {
                bars.append(CGRect(x: level.minX, y: position, width: level.width, height: lineWidth))
                position += lineWidth * 2
            }
            c.fill(bars)

            let slanted = level.offsetBy(dx: 0, dy: blockHeight + gap)
            c.saveGState()
            c.clip(to: slanted)
            c.setLineWidth(lineWidth)
            var offset = -slanted.height
            while offset < slanted.width {
                c.move(to: CGPoint(x: slanted.minX + offset, y: slanted.maxY))
                c.addLine(to: CGPoint(x: slanted.minX + offset + slanted.height, y: slanted.minY))
                offset += lineWidth * 2 * 2.0.squareRoot()
            }
            c.strokePath()
            c.restoreGState()
        }
    }

    // MARK: Small text

    private static func drawText(in c: CGContext, frame: CGRect) {
        let sizes: [CGFloat] = [11, 12, 13, 14, 16, 18, 20, 23, 26, 30, 36, 44, 56]
        let sentence = "The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs. 0123456789"
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)

        c.saveGState()
        c.clip(to: frame)
        // Text draws upwards unless it's flipped back on this top-down canvas.
        c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        var y = frame.minY
        for size in sizes {
            y += size * 1.45
            guard y < frame.maxY else { break }
            let sized = CTFontCreateCopyWithAttributes(font, size, nil, nil)
            let attributes: [CFString: Any] = [kCTFontAttributeName: sized, kCTForegroundColorFromContextAttributeName: true]
            guard let text = CFAttributedStringCreate(nil, sentence as CFString, attributes as CFDictionary) else { continue }
            c.setFillColor(gray: 0, alpha: 1)
            c.textPosition = CGPoint(x: frame.minX, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(text), c)
            y += size * 0.35
        }
        c.restoreGState()
    }

    // MARK: Colour

    /// A small repeatable random source, so all three charts match exactly.
    private struct Scatter {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15

        mutating func next() -> CGFloat {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return CGFloat(state >> 11) / CGFloat(UInt64(1) << 53)
        }
    }

    private static func rgb(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let h = (hue - floor(hue)) * 6
        let chroma = brightness * saturation
        let x = chroma * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let m = brightness - chroma
        let (r, g, b): (CGFloat, CGFloat, CGFloat)
        switch Int(h) {
        case 0: (r, g, b) = (chroma, x, 0)
        case 1: (r, g, b) = (x, chroma, 0)
        case 2: (r, g, b) = (0, chroma, x)
        case 3: (r, g, b) = (0, x, chroma)
        case 4: (r, g, b) = (x, 0, chroma)
        default: (r, g, b) = (chroma, 0, x)
        }
        return (r + m, g + m, b + m)
    }

    /// Tens of thousands of tiny coloured dots and hairs, a bit like foliage or
    /// gravel, which is where real pictures lose detail first.
    private static func drawMosaic(in c: CGContext, frame: CGRect) {
        c.saveGState()
        c.clip(to: frame)
        c.setFillColor(red: 0.08, green: 0.1, blue: 0.09, alpha: 1)
        c.fill(frame)

        var scatter = Scatter()
        for _ in 0..<60_000 {
            let x = scatter.next()
            let y = scatter.next()
            let hue = 0.22 + 0.5 * x + 0.25 * sin(7 * y + 5 * x) + 0.08 * scatter.next()
            let (r, g, b) = rgb(hue: hue, saturation: 0.45 + 0.55 * scatter.next(), brightness: 0.35 + 0.65 * scatter.next())
            let size = 1.5 + 7 * scatter.next() * scatter.next()
            c.setFillColor(red: r, green: g, blue: b, alpha: 1)
            c.fillEllipse(in: CGRect(x: frame.minX + x * frame.width, y: frame.minY + y * frame.height, width: size, height: size))
        }

        c.setLineCap(.round)
        for _ in 0..<4_000 {
            let start = CGPoint(x: frame.minX + scatter.next() * frame.width, y: frame.minY + scatter.next() * frame.height)
            let bend = 40 * scatter.next() - 20
            let (r, g, b) = rgb(hue: scatter.next(), saturation: 0.2, brightness: 1)
            c.setStrokeColor(red: r, green: g, blue: b, alpha: 0.9)
            c.setLineWidth(1 + scatter.next())
            c.move(to: start)
            c.addQuadCurve(
                to: CGPoint(x: start.x + bend, y: start.y + 70),
                control: CGPoint(x: start.x - bend, y: start.y + 35)
            )
            c.strokePath()
        }
        c.restoreGState()
    }

    /// Stripes of two colours, which separate clearly only at full resolution,
    /// then smooth gradients, then small coloured text.
    private static func drawColourBands(in c: CGContext, frame: CGRect) {
        typealias Colour = (CGFloat, CGFloat, CGFloat)
        let pairs: [(first: Colour, second: Colour, width: CGFloat)] = [
            ((1, 0, 0), (0, 0.7, 0), 2),
            ((0, 0, 1), (1, 0.9, 0), 2),
            ((1, 0, 1), (0, 0.8, 0.2), 3),
            ((1, 0.4, 0), (0, 0.5, 1), 4),
        ]
        let rowHeight = frame.height / 8
        var y = frame.minY

        for pair in pairs {
            let row = CGRect(x: frame.minX, y: y, width: frame.width, height: rowHeight)
            c.setFillColor(red: pair.first.0, green: pair.first.1, blue: pair.first.2, alpha: 1)
            c.fill(row)
            c.setFillColor(red: pair.second.0, green: pair.second.1, blue: pair.second.2, alpha: 1)
            var x = row.minX
            var stripes: [CGRect] = []
            while x < row.maxX {
                stripes.append(CGRect(x: x, y: row.minY, width: pair.width, height: row.height))
                x += pair.width * 2
            }
            c.fill(stripes)
            y += rowHeight
        }

        let columns = 480
        let columnWidth = frame.width / CGFloat(columns)
        for column in 0..<columns {
            let position = CGFloat(column) / CGFloat(columns)
            let (r, g, b) = rgb(hue: position, saturation: 1, brightness: 1)
            c.setFillColor(red: r, green: g, blue: b, alpha: 1)
            c.fill(CGRect(x: frame.minX + CGFloat(column) * columnWidth, y: y, width: columnWidth + 1, height: rowHeight))
            c.setFillColor(gray: position, alpha: 1)
            c.fill(CGRect(x: frame.minX + CGFloat(column) * columnWidth, y: y + rowHeight, width: columnWidth + 1, height: rowHeight))
        }
        y += rowHeight * 2

        c.setFillColor(red: 0.05, green: 0.1, blue: 0.5, alpha: 1)
        c.fill(CGRect(x: frame.minX, y: y, width: frame.width, height: frame.maxY - y))
        let reds = CGRect(x: frame.minX + 40, y: y + 20, width: frame.width - 80, height: frame.maxY - y - 40)
        drawColouredText(in: c, frame: reds)
    }

    private static func drawColouredText(in c: CGContext, frame: CGRect) {
        let sentence = "Coloured text loses its edges first when a picture is compressed. 0123456789"
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let colours: [(CGFloat, CGFloat, CGFloat)] = [(1, 0.2, 0.2), (1, 0.85, 0.2), (0.3, 1, 0.5), (1, 0.4, 0.9)]
        c.saveGState()
        c.clip(to: frame)
        c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        var y = frame.minY
        var size: CGFloat = 16
        var index = 0
        while true {
            y += size * 1.5
            guard y < frame.maxY else { break }
            let colour = colours[index % colours.count]
            let sized = CTFontCreateCopyWithAttributes(font, size, nil, nil)
            let attributes: [CFString: Any] = [kCTFontAttributeName: sized, kCTForegroundColorFromContextAttributeName: true]
            if let text = CFAttributedStringCreate(nil, sentence as CFString, attributes as CFDictionary) {
                c.setFillColor(red: colour.0, green: colour.1, blue: colour.2, alpha: 1)
                c.textPosition = CGPoint(x: frame.minX, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(text), c)
            }
            size += 5
            index += 1
        }
        c.restoreGState()
    }
}
