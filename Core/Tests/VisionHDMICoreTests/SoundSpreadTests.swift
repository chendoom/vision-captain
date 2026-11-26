// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Testing
@testable import VisionHDMICore

/// Where the sound's two points sit when moved by hand (20 Nov 2026).
struct SoundSpreadTests {
    @Test func untouchedTheyAreHalfwayUpThePicturesEdges() {
        let points = SoundSpread().points(pictureWidth: 1_600, pictureHeight: 900)
        #expect(points.left == (0, 450))
        #expect(points.right == (1_600, 450))
    }

    @Test func widthBringsThemTogetherOrTakesThemPastTheEdges() {
        var spread = SoundSpread()
        spread.width = 0
        #expect(spread.points(pictureWidth: 1_600, pictureHeight: 900).left.x == 800)
        #expect(spread.points(pictureWidth: 1_600, pictureHeight: 900).right.x == 800)
        spread.width = 2
        #expect(spread.points(pictureWidth: 1_600, pictureHeight: 900).left.x == -800)
        #expect(spread.points(pictureWidth: 1_600, pictureHeight: 900).right.x == 2_400)
    }

    @Test func heightIsUpFromTheMiddleThoughTheViewCountsDown() {
        var spread = SoundSpread()
        spread.height = 0.5
        #expect(spread.points(pictureWidth: 1_600, pictureHeight: 900).left.y == 0)
        spread.height = -0.5
        #expect(spread.points(pictureWidth: 1_600, pictureHeight: 900).left.y == 900)
    }

    @Test func theWordsBesideEachSlider() {
        var spread = SoundSpread()
        #expect(spread.widthWords == "100%")
        #expect(spread.heightWords == nil)
        #expect(spread.depthWords == "0 cm")
        spread.height = 0.2
        spread.depth = -0.3
        #expect(spread.heightWords == "+20%")
        #expect(spread.depthWords == "-30 cm")
    }

    @Test func aDotDraggedOnTheFrontViewSetsWidthAndHeightForBothSides() {
        var spread = SoundSpread()
        // The left dot, taken a quarter of a picture outside the left edge and up to the top edge.
        spread.moveFront(toX: -400, y: 0, pictureWidth: 1_600, pictureHeight: 900)
        #expect(abs(spread.width - 1.5) < 1e-9)
        #expect(abs(spread.height - 0.5) < 1e-9)
        // The right dot at the same distance says the same.
        var other = SoundSpread()
        other.moveFront(toX: 2_000, y: 0, pictureWidth: 1_600, pictureHeight: 900)
        #expect(other == spread)
    }

    @Test func aDragStaysInsideWhatTheSoundCanDo() {
        var spread = SoundSpread()
        spread.moveFront(toX: 9_000, y: -9_000, pictureWidth: 1_600, pictureHeight: 900)
        #expect(spread.width == 2)
        #expect(spread.height == 1)
        spread.moveFromAbove(toX: 800, nearer: -7, pictureWidth: 1_600)
        #expect(spread.width == 0)
        #expect(spread.depth == -1)
    }

    @Test func aDotDraggedOnTheViewFromAboveSetsDepth() {
        var spread = SoundSpread()
        spread.moveFromAbove(toX: 1_600, nearer: 0.32, pictureWidth: 1_600)
        #expect(abs(spread.depth - 0.3) < 1e-9)
        #expect(abs(spread.width - 1) < 1e-9)
        #expect(spread.height == 0)
    }
}
