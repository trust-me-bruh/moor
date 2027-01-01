import AppKit
import SwiftUI

/// Names each part of the dock, in the order they are drawn.
enum DockTile: Hashable {
    case item(UUID)
    case app(String)
    case placeholder, openAppsLine, shelf, menuButton
}

/// How the dock looks while icons grow around the pointer.
struct MagnifiedShape: Equatable {
    var scales: [DockTile: CGFloat]
    /// From the start of the window to the start of the dock, along the direction it runs in.
    var offset: CGFloat
    /// The room for tiles across the dock when nothing is magnified.
    var thickness: CGFloat
    /// Icons grow away from the side the dock is nearest. True when that is the top or the left.
    var isNearStart: Bool
}

/// Tells the dock's view what to draw. Nil means nothing is magnified.
@MainActor
final class Magnifier: ObservableObject {
    @Published var shape: MagnifiedShape?
}

/// Works out sizes from where the pointer would be on the dock at rest, so growing icons never change the answer
/// and the dock cannot flicker. The dock also shifts so that whatever is under the pointer stays under it.
struct MagnificationLayout {
    struct Tile {
        let id: DockTile
        /// Length that never changes, such as a divider's.
        var fixed: CGFloat = 0
        /// Length that is magnified.
        var growing: CGFloat = 0

        var length: CGFloat { fixed + growing }
    }

    let tiles: [Tile]
    let spacing: CGFloat
    let padding: CGFloat
    /// How far the effect reaches on each side of the pointer.
    let reach: CGFloat
    /// The size of an icon right under the pointer, as a multiple of its normal size.
    let peak: CGFloat
    /// Where the dock may start and end, measured from its start at rest.
    let limits: ClosedRange<CGFloat>

    struct Result {
        var scales: [CGFloat]
        var start: CGFloat
        /// Where each tile is, measured like `limits`.
        var tiles: [ClosedRange<CGFloat>]
        var end: CGFloat
    }

    var restLength: CGFloat {
        tiles.reduce(0) { $0 + $1.length } + spacing * CGFloat(max(tiles.count - 1, 0)) + padding * 2
    }

    /// The pointer is measured like `limits`. The amount goes from 0, at rest, to 1.
    func magnified(at pointer: CGFloat, amount: CGFloat) -> Result {
        let length = restLength
        let pointer = min(max(pointer, limits.lowerBound), limits.upperBound)
        // Usually the pointer's own place. When the end of the display stops the dock from shifting, look for the
        // place that ends up under the pointer instead.
        var place = min(max(pointer, 0), length)
        var (result, shown) = lay(out: place, amount: amount)
        if abs(shown - pointer) > 0.01 {
            var low: CGFloat = 0, high = length
            for _ in 0..<20 {
                place = (low + high) / 2
                (result, shown) = lay(out: place, amount: amount)
                if shown < pointer { low = place } else { high = place }
            }
        }
        return result
    }

    /// Also returns where the given place on the resting dock is shown.
    private func lay(out place: CGFloat, amount: CGFloat) -> (Result, CGFloat) {
        var edge = padding
        let closeness = tiles.map { tile -> CGFloat in
            defer { edge += tile.length + spacing }
            let distance = abs(edge + tile.length / 2 - place)
            return distance < reach ? (1 + cos(.pi * distance / reach)) / 2 : 0
        }
        let extra = amount * (peak - 1)
        let growth = zip(tiles, closeness).reduce(0) { $0 + $1.0.growing * $1.1 * extra }
        let distant = zip(tiles, closeness).reduce(0) { $0 + $1.0.growing * (1 - $1.1) }
        // A dock as long as the display has no room to grow, so the icons away from the pointer make some.
        let excess = growth - (limits.upperBound - limits.lowerBound - restLength)
        let shrink = excess > 0 && distant > 0 ? min(excess / distant, 0.5) : 0
        let scales = zip(tiles, closeness).map { tile, closeness in
            tile.growing > 0 ? 1 + extra * closeness - shrink * (1 - closeness) : 1
        }

        // Follow both docks tile by tile to find where the place went.
        var rest = padding, now = padding
        var shown = min(place, padding)
        var spans: [ClosedRange<CGFloat>] = []
        for (tile, scale) in zip(tiles, scales) {
            let length = tile.fixed + tile.growing * scale
            if place > rest {
                let part = tile.length > 0 ? min((place - rest) / tile.length, 1) : 1
                shown = now + part * length + min(max(place - rest - tile.length, 0), spacing)
            }
            spans.append(now...(now + length))
            rest += tile.length + spacing
            now += length + spacing
        }
        let total = now - spacing + padding
        let start = max(min(place - shown, limits.upperBound - total), limits.lowerBound)
        let result = Result(scales: scales, start: start,
                            tiles: spans.map { ($0.lowerBound + start)...($0.upperBound + start) }, end: start + total)
        return (result, start + shown)
    }
}

/// Turns the sizes into what the view draws, the window that holds it, and where the pointer counts as on the dock.
struct MagnifiedDock {
    let shape: MagnifiedShape
    /// Has room for the icons to grow into. It stays the same while the pointer moves.
    let window: NSRect
    let areas: [NSRect]

    /// The point is measured along the dock from its start at rest, which is its left or its top. The area is what
    /// Apple's Dock and the menu bar leave of the display. The size is that of an icon at rest, after shrinking to fit.
    init(tiles: [MagnificationLayout.Tile], at point: CGFloat, progress: CGFloat, restFrame: NSRect, area: NSRect,
         isVertical: Bool, size: CGFloat, iconSize: CGFloat) {
        let length = isVertical ? restFrame.height : restFrame.width
        let depth = isVertical ? restFrame.width : restFrame.height
        let limits = isVertical
            ? min(restFrame.maxY - area.maxY, 0)...max(restFrame.maxY - area.minY, length)
            : min(area.minX - restFrame.minX, 0)...max(area.maxX - restFrame.minX, length)
        // Icons that were shrunk to fit grow back toward what they would be on a larger display.
        let peak = min(iconSize * 1.6 / size, 2)
        let layout = MagnificationLayout(tiles: tiles, spacing: DockView.spacing, padding: DockView.padding,
                                         reach: (size + DockView.spacing) * 3, peak: peak, limits: limits)
        let result = layout.magnified(at: point, amount: progress * progress * (3 - 2 * progress))
        let isNearStart = isVertical ? restFrame.midX < area.midX : restFrame.midY > area.midY

        let thickness = depth - DockView.padding * 2
        let ends = (peak - 1) * size * 4
        let start = max(limits.lowerBound, -ends).rounded(.down)
        let end = min(limits.upperBound, length + ends).rounded(.up)
        let growth = ((peak - 1) * size).rounded(.up)

        /// The part of the screen between two points along the dock, reaching in from its near side.
        func strip(_ span: ClosedRange<CGFloat>, depth: CGFloat) -> NSRect {
            let length = span.upperBound - span.lowerBound
            return isVertical
                ? NSRect(x: isNearStart ? restFrame.minX : restFrame.maxX - depth, y: restFrame.maxY - span.upperBound,
                         width: depth, height: length)
                : NSRect(x: restFrame.minX + span.lowerBound, y: isNearStart ? restFrame.maxY - depth : restFrame.minY,
                         width: length, height: depth)
        }
        window = strip(start...end, depth: depth + growth)
        // The whole length of the dock counts, and so do the icons that reach out of it.
        areas = [strip(result.start...result.end, depth: depth)] + zip(result.tiles, result.scales).map { span, scale in
            strip(span, depth: depth + max(scale - 1, 0) * size)
        }
        shape = MagnifiedShape(scales: Dictionary(zip(tiles.map(\.id), result.scales)) { first, _ in first },
                               offset: result.start - start, thickness: thickness, isNearStart: isNearStart)
    }
}
