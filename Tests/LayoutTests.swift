import SwiftUI
import Testing
@testable import Moor

/// Where the dock goes on a display and how large its icons are.
struct PlacementTests {
    /// A second display to the right of the main one, so its area does not start at zero.
    let area = NSRect(x: 1000, y: 100, width: 1200, height: 800)

    @Test(arguments: [(DockEdge.bottom, CGPoint(x: 1450, y: 108)), (.left, CGPoint(x: 1008, y: 470)),
                      (.right, CGPoint(x: 1892, y: 470))])
    func sitsInTheMiddleOfItsEdge(edge: DockEdge, origin: CGPoint) {
        let size = CGSize(width: 300, height: 60)
        let frame = DockPlacement.shownFrame(size: size, in: area, edge: edge, position: nil)
        #expect(frame == NSRect(origin: origin, size: size))
    }

    @Test func goesWhereItWasDragged() {
        let frame = DockPlacement.shownFrame(size: CGSize(width: 300, height: 60), in: area, edge: .left,
                                             position: DockPosition(x: 0.5, y: 0.25))
        #expect(frame == NSRect(x: 1450, y: 270, width: 300, height: 60))
    }

    /// A dock dragged into a corner can grow when apps are added, or turn vertical there.
    @Test(arguments: [0.0, 1.0], [0.0, 1.0])
    func staysOnTheDisplay(x: Double, y: Double) {
        for size in [CGSize(width: 700, height: 60), CGSize(width: 60, height: 700)] {
            let frame = DockPlacement.shownFrame(size: size, in: area, edge: .bottom, position: DockPosition(x: x, y: y))
            #expect(area.contains(frame))
        }
    }

    /// A stand-in for the real dock, with icons that scale and other lengths that do not.
    private func fit(icons: Int, isVertical: Bool) -> (size: CGSize, iconSize: CGFloat?) {
        var last: CGFloat?
        let size = DockPlacement.fittedSize(in: area, isVertical: isVertical, iconSize: 48) { iconSize in
            last = iconSize
            let length = CGFloat(icons) * ((iconSize ?? 48) + 8) + 40, depth = (iconSize ?? 48) + 20
            return isVertical ? CGSize(width: depth, height: length) : CGSize(width: length, height: depth)
        }
        return (size, last)
    }

    @Test(arguments: [false, true]) func keepsTheChosenSizeWhenItFits(isVertical: Bool) {
        #expect(fit(icons: 10, isVertical: isVertical).iconSize == nil)
    }

    @Test(arguments: [false, true]) func shrinksIconsNoMoreThanNeeded(isVertical: Bool) throws {
        let icons = 30
        let (size, fitted) = fit(icons: icons, isVertical: isVertical)
        let iconSize = try #require(fitted)
        let length = isVertical ? size.height : size.width
        let room = (isVertical ? area.height : area.width) - DockPlacement.margin * 2
        #expect(length <= room)
        #expect(length + CGFloat(icons) > room, "Icons one point larger would fit too")
        #expect(iconSize >= DockPlacement.smallestIcon)
    }

    @Test(arguments: [false, true]) func neverMakesIconsTiny(isVertical: Bool) {
        #expect(fit(icons: 500, isVertical: isVertical).iconSize == DockPlacement.smallestIcon)
    }
}

/// How icons grow around the pointer.
struct MagnificationTests {
    static let area = NSRect(x: 0, y: 0, width: 1400, height: 1400)
    static let icon: CGFloat = 48

    /// A dock with a divider in the middle, centred along the bottom or the left.
    private func dock(icons: Int, isVertical: Bool, at point: CGFloat, progress: CGFloat = 1)
        -> (dock: MagnifiedDock, rest: NSRect, tiles: [MagnificationLayout.Tile]) {
        var tiles = (0..<icons).map { MagnificationLayout.Tile(id: .app("\($0)"), growing: Self.icon) }
        tiles.insert(.init(id: .openAppsLine, fixed: 13), at: icons / 2)
        let length = MagnificationLayout(tiles: tiles, spacing: DockView.spacing, padding: DockView.padding,
                                         reach: 1, peak: 1, limits: 0...1).restLength
        let size = isVertical ? CGSize(width: 68, height: length) : CGSize(width: length, height: 68)
        let rest = DockPlacement.shownFrame(size: size, in: Self.area, edge: isVertical ? .left : .bottom, position: nil)
        return (MagnifiedDock(tiles: tiles, at: point, progress: progress, restFrame: rest, area: Self.area,
                              isVertical: isVertical, size: Self.icon, iconSize: Self.icon), rest, tiles)
    }

    @Test func addsUpTheLengthAtRest() {
        let tiles = [MagnificationLayout.Tile(id: .menuButton, fixed: 18), .init(id: .app("A"), fixed: 7, growing: 48)]
        let layout = MagnificationLayout(tiles: tiles, spacing: 8, padding: 10, reach: 100, peak: 1.6, limits: 0...500)
        // The tiles, one gap, and the padding at both ends.
        let expected: CGFloat = 18 + (7 + 48) + 8 + 20
        #expect(layout.restLength == expected)
    }

    @Test(arguments: [false, true]) func changesNothingAtRest(isVertical: Bool) throws {
        let (dock, rest, tiles) = dock(icons: 10, isVertical: isVertical, at: 200, progress: 0)
        #expect(tiles.allSatisfy { dock.shape.scales[$0.id] == 1 })
        let shown = try #require(dock.areas.first)
        #expect(isClose(shown.minX, rest.minX) && isClose(shown.minY, rest.minY))
        #expect(isClose(shown.width, rest.width) && isClose(shown.height, rest.height))
    }

    @Test(arguments: [false, true]) func growsTheIconUnderThePointerMost(isVertical: Bool) throws {
        // The middle of the third icon.
        let (dock, _, tiles) = dock(icons: 10, isVertical: isVertical, at: 10 + 2 * 56 + 24)
        let scales = try tiles.map { try #require(dock.shape.scales[$0.id]) }
        #expect(isClose(scales[2], 1.6))
        #expect(scales.max() == scales[2])
        #expect(isClose(scales[1], scales[3]))
        #expect(scales[1] > 1 && scales[1] < scales[2])
        // Out of reach.
        #expect(scales[9] == 1)
    }

    @Test(arguments: [false, true]) func dividersKeepTheirSize(isVertical: Bool) {
        let (dock, _, _) = dock(icons: 10, isVertical: isVertical, at: 10 + 5 * 56 + 6)
        #expect(dock.shape.scales[.openAppsLine] == 1)
    }

    /// 24 icons fill the display, so there is no room to grow at all.
    @Test(arguments: [3, 10, 24], [false, true])
    func staysInItsWindowAndOnTheDisplay(icons: Int, isVertical: Bool) {
        let length = CGFloat(icons) * 56 + 33
        for point in stride(from: -20, through: length + 20, by: 7) {
            let (dock, _, _) = dock(icons: icons, isVertical: isVertical, at: point)
            #expect(Self.area.insetBy(dx: -0.01, dy: -0.01).contains(dock.areas[0]), "Pointer at \(point)")
            for area in dock.areas {
                #expect(dock.window.insetBy(dx: -0.01, dy: -0.01).contains(area), "Pointer at \(point)")
            }
        }
    }

    /// Otherwise a click could open the icon beside the one that was pointed at.
    @Test(arguments: [3, 10], [false, true])
    func keepsTheSameIconUnderThePointer(icons: Int, isVertical: Bool) {
        for index in 0...icons {
            let (_, rest, tiles) = dock(icons: icons, isVertical: isVertical, at: 0)
            let start = DockView.padding + tiles[..<index].reduce(0) { $0 + $1.length + DockView.spacing }
            let point = start + tiles[index].length / 2
            let (dock, _, _) = dock(icons: icons, isVertical: isVertical, at: point)
            let pointer = isVertical ? NSPoint(x: rest.midX, y: rest.maxY - point) : NSPoint(x: rest.minX + point, y: rest.midY)
            #expect(dock.areas[index + 1].contains(pointer), "Tile \(index)")
        }
    }

    /// A dock that fills the display cannot shift, so icons slide past the pointer. The one under it is still the largest.
    @Test(arguments: [3, 10, 24], [false, true])
    func theIconUnderThePointerIsTheLargest(icons: Int, isVertical: Bool) {
        for point in stride(from: 0, through: CGFloat(icons) * 56 + 33, by: 5) {
            let (dock, rest, tiles) = dock(icons: icons, isVertical: isVertical, at: point)
            let pointer = isVertical ? NSPoint(x: rest.midX, y: rest.maxY - point) : NSPoint(x: rest.minX + point, y: rest.midY)
            guard let index = tiles.indices.first(where: { dock.areas[$0 + 1].contains(pointer) }),
                  tiles[index].growing > 0 else { continue }
            #expect(dock.shape.scales[tiles[index].id] == dock.shape.scales.values.max(), "Pointer at \(point)")
        }
    }

    @Test func growsAwayFromTheNearestSide() {
        #expect(dock(icons: 5, isVertical: true, at: 50).dock.shape.isNearStart)
        #expect(!dock(icons: 5, isVertical: false, at: 50).dock.shape.isNearStart)
    }
}

/// Lays out the real dock without a window, so nothing shows on screen.
@MainActor
struct DockViewTests {
    let settings: SettingsFolder
    let items = [app("A"), app("B"), DockItem(kind: .divider), folder("F", [app("C")]), DockItem(kind: .battery)]

    init() throws { settings = try SettingsFolder() }

    private func host(_ store: DockStore) -> NSHostingView<DockView> {
        let previews = PreviewPopover(store: store)
        return NSHostingView(rootView: DockView(store: store, folders: FolderPopover(store: store, previews: previews),
                                                previews: previews, magnifier: Magnifier()))
    }

    /// Magnification works out where each tile is without asking the view, so both have to agree on every length.
    @Test(arguments: [false, true], DockConfig.sizes.map(\.iconSize))
    func isAsLongAsItsTilesAddUpTo(isVertical: Bool, iconSize: Double) {
        let store = settings.store(items)
        store.update {
            $0.vertical = isVertical
            $0.iconSize = iconSize
        }
        let host = host(store)
        let size = host.fittingSize
        let length = isVertical ? size.height : size.width
        let tiles = host.rootView.restingTiles(length: length)
        let layout = MagnificationLayout(tiles: tiles, spacing: DockView.spacing, padding: DockView.padding,
                                         reach: 1, peak: 1, limits: 0...1)
        // The shelf and the menu button come after them.
        #expect(tiles.count == items.count + 2)
        #expect(isClose(layout.restLength, length, within: 0.5), "Tiles \(layout.restLength), dock \(length)")
    }

    @Test func leavesTheRestOfAHorizontalDockToTheClock() throws {
        let clock = DockItem(kind: .clock)
        let tiles = host(settings.store([app("A"), clock])).rootView.restingTiles(length: 300)
        // 300 less the padding, three gaps, an icon, the shelf and the menu button.
        #expect(try #require(tiles.first { $0.id == .item(clock.id) }).length == 300 - 20 - 24 - 48 - 48 - 18)
    }

    @Test(arguments: [false, true]) func shrinksALongDockToFit(isVertical: Bool) {
        let store = settings.store((0..<30).map { app("App \($0)") })
        store.update { $0.vertical = isVertical }
        let host = host(store)
        let area = NSRect(x: 0, y: 0, width: 1200, height: 1200)
        let size = DockPlacement.fittedSize(in: area, isVertical: isVertical, iconSize: 48) {
            host.rootView.fittedSize = $0
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }
        #expect(host.rootView.size < 48)
        #expect((isVertical ? size.height : size.width) <= 1200 - DockPlacement.margin * 2)
    }
}
