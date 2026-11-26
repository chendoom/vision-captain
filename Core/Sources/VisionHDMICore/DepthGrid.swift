// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation

/// The sums behind the capture viewer's 3D: a depth picture, as the model gives
/// it with larger nearer, turned into a grid of points from 0 far to 1 near.
public enum DepthGrid {
    /// A grid of `columns` × `rows` points, row by row from the top, read from a
    /// picture `width` × `height` that maps straight across it. `averaging`
    /// takes each point from the pixels around it, half a grid square each way,
    /// not only the one under it. Nil when either is too small to be a grid.
    public static func sample(_ read: (Int, Int) -> Float, width: Int, height: Int, columns: Int, rows: Int, averaging: Bool) -> [Float]? {
        guard width > 1, height > 1, columns > 1, rows > 1 else { return nil }
        let reachX = averaging ? max(width / columns / 2, 1) : 0
        let reachY = averaging ? max(height / rows / 2, 1) : 0
        var values = [Float]()
        values.reserveCapacity(columns * rows)
        for row in 0..<rows {
            let y = row * (height - 1) / (rows - 1)
            for column in 0..<columns {
                let x = column * (width - 1) / (columns - 1)
                guard averaging else {
                    values.append(read(x, y))
                    continue
                }
                var sum: Float = 0
                var count: Float = 0
                for nearY in max(y - reachY, 0)...min(y + reachY, height - 1) {
                    for nearX in max(x - reachX, 0)...min(x + reachX, width - 1) {
                        sum += read(nearX, nearY)
                        count += 1
                    }
                }
                values.append(sum / count)
            }
        }
        return values
    }

    /// This picture's far and near ends, moved only a tenth of the way from the
    /// last picture's, so the whole relief doesn't pulse when something near
    /// comes or goes.
    public static func steadied(low: Float, high: Float, after last: (low: Float, high: Float)) -> (low: Float, high: Float) {
        (last.low + (low - last.low) * 0.1, last.high + (high - last.high) * 0.1)
    }

    /// The values spread so `low` is 0 and `high` is 1, and kept within them.
    /// All 0 when there's no range.
    public static func spread(_ values: [Float], low: Float, high: Float) -> [Float] {
        let span = high - low
        guard span > 0 else { return values.map { _ in 0 } }
        return values.map { min(max(($0 - low) / span, 0), 1) }
    }
}
