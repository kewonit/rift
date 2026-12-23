import Foundation

/// What a map shows: a center, and how much longitude reaches across it.
/// Vertical distances use Web Mercator degrees, where one degree is as long as
/// a degree of longitude, so a single scale works in both directions.
public struct MapFrame: Sendable, Hashable {
    public let longitude: Double
    public let y: Double
    public let width: Double

    public init(longitude: Double, y: Double, width: Double) {
        self.longitude = longitude
        self.y = y
        self.width = width
    }

    public static func mercator(_ latitude: Double) -> Double {
        let clamped = min(max(latitude, -85), 85) * .pi / 180
        return log(tan(.pi / 4 + clamped / 2)) * 180 / .pi
    }
}

/// The size of a map in points, without the part under the toolbar, and the
/// edges where a marker would be cut off or covered.
public struct MapPane: Sendable, Hashable {
    public let width: Double
    public let height: Double
    public let top: Double
    public let side: Double
    public let bottom: Double

    public init(width: Double, height: Double, top: Double, side: Double, bottom: Double) {
        self.width = width
        self.height = height
        self.top = top
        self.side = side
        self.bottom = bottom
    }

    var clearWidth: Double { width - side * 2 }
    var clearHeight: Double { height - top - bottom }
}

/// Fits routes into a map that can be much wider than it is tall.
public enum MapFraming {
    /// MapKit never shows more than half the world across.
    public static let widest = 179.5
    /// Closer than this, a single country has nothing around it to recognize.
    public static let closest = 60.0

    /// The places to frame: the whole routes when they fit, otherwise where
    /// they start and end, otherwise as many of those as fit at once. `anchor`
    /// is always one of them. When several groups are as large, `current`, the
    /// one on screen, wins, so the map doesn't swing to another ocean.
    public static func places(
        ends: [GeoPoint], routes: [GeoPoint], keeping anchor: GeoPoint?,
        preferring current: [GeoPoint] = [], in pane: MapPane
    ) -> [GeoPoint] {
        let ends = (anchor.map { [$0] } ?? []) + ends
        if frame(ends + routes, in: pane) != nil { return ends + routes }
        if frame(ends, in: pane) != nil { return ends }
        let best = most(of: ends, keepingFirst: anchor != nil, in: pane)
        let kept = ends.enumerated()
            .filter { (anchor != nil && $0.offset == 0) || current.contains($0.element) }
            .map(\.element)
        return kept.count >= best.count && frame(kept, in: pane) != nil ? kept : best
    }

    /// Whether the map can stay where it is: it shows `anchor`, and no other
    /// view would show more places.
    public static func keeps(
        _ frame: MapFrame, ends: [GeoPoint], anchor: GeoPoint, in pane: MapPane
    ) -> Bool {
        guard shows([anchor], in: frame, pane: pane) else { return false }
        let shown = ends.filter { shows([$0], in: frame, pane: pane) }.count
        return shown + 1 >= places(ends: ends, routes: [], keeping: anchor, in: pane).count
    }

    /// The closest frame that shows every place, or nil when they're too far
    /// apart.
    public static func frame(_ places: [GeoPoint], in pane: MapPane) -> MapFrame? {
        guard pane.clearWidth > 0, pane.clearHeight > 0,
              let x = narrowestArc(places.map(\.longitude)) else { return nil }
        let ys = places.map { MapFrame.mercator($0.latitude) }
        guard let south = ys.min(), let north = ys.max() else { return nil }
        let scale = max(closest / pane.width, x.span / pane.clearWidth, (north - south) / pane.clearHeight)
        guard scale * pane.width <= widest + tolerance else { return nil }
        return MapFrame(
            longitude: NetworkMapGeometry.wrapLongitude(x.west + x.span / 2),
            // The clear area sits off center when the edges differ.
            y: (south + north) / 2 + (pane.top - pane.bottom) / 2 * scale,
            width: scale * pane.width
        )
    }

    /// Whether `frame` shows every place clear of the edges.
    public static func shows(_ places: [GeoPoint], in frame: MapFrame, pane: MapPane) -> Bool {
        places.allSatisfy { place in
            let position = position(of: place, in: frame, pane: pane)
            return position.x >= pane.side - 1 && position.x <= pane.width - pane.side + 1
                && position.y >= pane.top - 1 && position.y <= pane.height - pane.bottom + 1
        }
    }

    /// Where a place is in the pane, in points from the top left.
    static func position(of place: GeoPoint, in frame: MapFrame, pane: MapPane) -> (x: Double, y: Double) {
        let scale = frame.width / pane.width
        let x = NetworkMapGeometry.wrapLongitude(place.longitude - frame.longitude)
        return (
            pane.width / 2 + x / scale,
            pane.height / 2 - (MapFrame.mercator(place.latitude) - frame.y) / scale
        )
    }

    private static let tolerance = 1e-9

    /// The narrowest stretch of longitude holding every value, which on a
    /// circle is everything but the widest empty gap.
    private static func narrowestArc(_ longitudes: [Double]) -> (west: Double, span: Double)? {
        let sorted = longitudes.map(NetworkMapGeometry.wrapLongitude).sorted()
        guard let first = sorted.first, let last = sorted.last else { return nil }
        var gap = first + 360 - last
        var west = first
        for (start, end) in zip(sorted, sorted.dropFirst()) where end - start > gap {
            gap = end - start
            west = end
        }
        return (west, 360 - gap)
    }

    /// The largest group of places one frame can hold, and of those the group
    /// closest together. A map has a dozen places at most, so trying a window
    /// at every place is quick.
    private static func most(of places: [GeoPoint], keepingFirst: Bool, in pane: MapPane) -> [GeoPoint] {
        let reach = (x: pane.clearWidth * widest / pane.width, y: pane.clearHeight * widest / pane.width)
        let ys = places.map { MapFrame.mercator($0.latitude) }
        var best: (places: [GeoPoint], width: Double) = ([], .infinity)
        for west in places.flatMap({ [$0.longitude, $0.longitude - reach.x] }) {
            let offsets = places.map { offset(of: $0.longitude, from: west) }
            for south in ys.flatMap({ [$0, $0 - reach.y] }) {
                let inside = places.indices.filter {
                    offsets[$0] <= reach.x + tolerance
                        && ys[$0] >= south - tolerance && ys[$0] <= south + reach.y + tolerance
                }
                guard inside.count >= best.places.count, !keepingFirst || inside.first == 0 else { continue }
                let group = inside.map { places[$0] }
                guard let frame = frame(group, in: pane),
                      group.count > best.places.count || frame.width < best.width else { continue }
                best = (group, frame.width)
            }
        }
        return best.places
    }

    /// Degrees east of `west`, from 0 to 360.
    private static func offset(of longitude: Double, from west: Double) -> Double {
        let offset = (longitude - west).truncatingRemainder(dividingBy: 360)
        let positive = offset < 0 ? offset + 360 : offset
        return positive > 360 - tolerance ? 0 : positive
    }
}
