import Foundation

/// Works out the dock's size and place on a display. The area is what Apple's Dock and the menu bar leave of it.
enum DockPlacement {
    /// Between the dock and the edges of the area.
    static let margin: CGFloat = 8
    static let smallestIcon: CGFloat = 16

    /// Shrinks the icons when the dock would be longer than the display, as Apple's Dock does. Measuring gives the
    /// dock's size for an icon size, or for the chosen one when that is nil. The last size measured is the one returned.
    static func fittedSize(in area: NSRect, isVertical: Bool, iconSize full: CGFloat,
                           measure: (CGFloat?) -> CGSize) -> CGSize {
        let room = (isVertical ? area.height : area.width) - margin * 2
        func length(_ size: CGSize) -> CGFloat { isVertical ? size.height : size.width }

        var size = measure(nil)
        guard length(size) > room else { return size }
        // Padding and gaps keep their size, so use two measurements to find how much the icons add.
        let half = length(measure(full / 2))
        let perPoint = (length(size) - half) / (full / 2)
        var iconSize = perPoint > 0 ? (full / 2 + (room - half) / perPoint).rounded(.down) : full / 2
        iconSize = max(iconSize, smallestIcon)
        size = measure(iconSize)
        while length(size) > room, iconSize > smallestIcon {
            iconSize -= 1
            size = measure(iconSize)
        }
        return size
    }

    /// Where the dock is when it shows.
    static func shownFrame(size: CGSize, in area: NSRect, edge: DockEdge, position: DockPosition?) -> NSRect {
        if let position {
            let x = area.minX + area.width * position.x - size.width / 2
            let y = area.minY + area.height * position.y - size.height / 2
            return NSRect(x: max(area.minX, min(x, area.maxX - size.width)),
                          y: max(area.minY, min(y, area.maxY - size.height)),
                          width: size.width, height: size.height)
        }
        let origin: NSPoint
        switch edge {
        case .bottom: origin = NSPoint(x: area.midX - size.width / 2, y: area.minY + margin)
        case .left: origin = NSPoint(x: area.minX + margin, y: area.midY - size.height / 2)
        case .right: origin = NSPoint(x: area.maxX - size.width - margin, y: area.midY - size.height / 2)
        }
        return NSRect(origin: origin, size: size)
    }
}
