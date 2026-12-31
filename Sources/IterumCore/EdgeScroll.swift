import Foundation

/// The arithmetic of scrolling a list while something is dragged near its edge (Finder-style).
/// Coordinates are y-up, as in an AppKit window.
public enum EdgeScroll {
    /// How far into an edge band a pointer is: negative in the top band, positive in the bottom band,
    /// 0 outside both. 1 is the list's edge; past the edge it keeps growing, up to 3.
    public static func depth(pointerY y: Double, listMinY minY: Double, listMaxY maxY: Double, band: Double) -> Double {
        let band = min(band, (maxY - minY) / 4)
        guard band > 0 else { return 0 }
        if y > maxY - band { return -min(3, (y - (maxY - band)) / band) }
        if y < minY + band { return min(3, ((minY + band) - y) / band) }
        return 0
    }

    /// Points per second: slow at the inner edge of the band, fast at the list's edge, faster past it.
    public static func speed(depth: Double) -> Double {
        let d = abs(depth)
        return 90 + 900 * pow(min(d, 1), 1.6) + 1400 * max(0, d - 1)
    }

    /// The scroll offset after `dt` seconds at `depth`, clamped to 0…maxOffset. `flipped` is the
    /// document view's isFlipped: in a flipped view the offset grows downwards.
    public static func offset(from current: Double, maxOffset: Double, depth: Double, dt: Double, flipped: Bool) -> Double {
        guard depth != 0 else { return current }
        let dy = speed(depth: depth) * dt * (depth < 0 ? -1 : 1) * (flipped ? 1 : -1)
        return max(0, min(maxOffset, current + dy))
    }
}
