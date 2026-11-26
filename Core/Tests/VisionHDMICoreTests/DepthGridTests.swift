// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Testing
@testable import VisionHDMICore

/// The sums behind the capture viewer's 3D (19 Nov 2026).
struct DepthGridTests {
    /// A picture whose value is its column, so a point's value says where it was read.
    private func column(_ x: Int, _ y: Int) -> Float { Float(x) }

    @Test func eachPointIsReadFromItsPlaceAcrossThePicture() throws {
        let grid = try #require(DepthGrid.sample(column, width: 101, height: 51, columns: 5, rows: 3, averaging: false))
        #expect(grid.count == 15)
        #expect(Array(grid[0..<5]) == [0, 25, 50, 75, 100])
        #expect(Array(grid[10..<15]) == [0, 25, 50, 75, 100])
        let rows = try #require(DepthGrid.sample({ _, y in Float(y) }, width: 101, height: 51, columns: 5, rows: 3, averaging: false))
        #expect([rows[0], rows[5], rows[10]] == [0, 25, 50])
    }

    @Test func averagingTakesThePixelsAroundAPointAndStaysInsideThePicture() throws {
        // 100 columns for 5 points: ten pixels each way.
        let grid = try #require(DepthGrid.sample(column, width: 101, height: 51, columns: 5, rows: 3, averaging: true))
        // In the middle, the average of 15...35 is still 25.
        #expect(grid[1] == 25)
        // At the edges only the pixels that exist count: 0...10 and 90...100.
        #expect(grid[0] == 5)
        #expect(grid[4] == 95)
    }

    @Test func averagingSmoothsOutASingleOddPixel() throws {
        // One bright pixel exactly under a point.
        let spike: (Int, Int) -> Float = { x, y in x == 50 && y == 25 ? 100 : 0 }
        let plain = try #require(DepthGrid.sample(spike, width: 101, height: 51, columns: 5, rows: 3, averaging: false))
        let averaged = try #require(DepthGrid.sample(spike, width: 101, height: 51, columns: 5, rows: 3, averaging: true))
        #expect(plain[7] == 100)
        #expect(averaged[7] < 1)
    }

    @Test func nothingTooSmallToBeAGridIsSampled() {
        #expect(DepthGrid.sample(column, width: 1, height: 50, columns: 5, rows: 3, averaging: true) == nil)
        #expect(DepthGrid.sample(column, width: 50, height: 50, columns: 1, rows: 3, averaging: false) == nil)
    }

    @Test func theRangeFollowsATenthOfTheWay() {
        let next = DepthGrid.steadied(low: 10, high: 110, after: (low: 0, high: 100))
        #expect(next.low == 1)
        #expect(next.high == 101)
    }

    @Test func valuesAreSpreadFromFarToNearAndKeptWithin() {
        #expect(DepthGrid.spread([0, 5, 10], low: 0, high: 10) == [0, 0.5, 1])
        // Beyond a steadied range, the ends.
        #expect(DepthGrid.spread([-5, 15], low: 0, high: 10) == [0, 1])
        #expect(DepthGrid.spread([3, 3], low: 3, high: 3) == [0, 0])
    }
}
