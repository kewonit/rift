import AppKit
import MapKit
import RiftControl

enum NetworkMapStyle: String, CaseIterable, Identifiable {
    case standard
    case satellite

    var id: String { rawValue }
    var title: String { self == .standard ? String(localized: "Map") : String(localized: "Satellite") }

    var configuration: MKMapConfiguration {
        switch self {
        case .standard:
            let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            configuration.pointOfInterestFilter = .excludingAll
            configuration.showsTraffic = false
            return configuration
        case .satellite:
            let configuration = MKHybridMapConfiguration(elevationStyle: .flat)
            configuration.pointOfInterestFilter = .excludingAll
            configuration.showsTraffic = false
            return configuration
        }
    }
}

extension GeoPoint {
    var mapCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// A wash over the whole world that fades the map's own colors, which stay
/// bright even in its muted style. Labels and routes are above it.
final class MapMutingOverlay: MKPolygon {
    static func make() -> MapMutingOverlay {
        let world = MKMapRect.world
        let corners = [
            MKMapPoint(x: world.minX, y: world.minY), MKMapPoint(x: world.maxX, y: world.minY),
            MKMapPoint(x: world.maxX, y: world.maxY), MKMapPoint(x: world.minX, y: world.maxY),
        ]
        return MapMutingOverlay(points: corners, count: corners.count)
    }

    func renderer(appearance: NSAppearance) -> MKOverlayRenderer {
        let renderer = MKPolygonRenderer(polygon: self)
        let onDark = NetworkMapPalette.isOnDark(style: .standard, appearance: appearance)
        renderer.fillColor = NSColor(white: onDark ? 0.16 : 0.97, alpha: 0.65)
        return renderer
    }
}

/// The whole cable network, drawn as one faint overlay.
final class CableNetworkOverlay: MKMultiPolyline {
    private(set) var isEstimated = false

    static func make(paths: [[GeoPoint]], estimated: Bool) -> CableNetworkOverlay {
        let polylines = paths.map { path -> MKPolyline in
            let coordinates = path.map(\.mapCoordinate)
            return MKPolyline(coordinates: coordinates, count: coordinates.count)
        }
        let overlay = CableNetworkOverlay(polylines)
        overlay.isEstimated = estimated
        return overlay
    }
}

/// One leg of a route to a country.
final class RouteLegPolyline: MKPolyline {
    private(set) var countryCode = ""
    private(set) var isBlocked = false

    static func legs(to destination: MapDestination) -> [RouteLegPolyline] {
        guard case .undersea(let legs, _) = destination.route else { return [] }
        return legs.flatMap { NetworkMapGeometry.splitAtAntimeridian($0.points) }.map { part in
            let coordinates = RouteSmoothing.smoothed(part).map(\.mapCoordinate)
            let polyline = RouteLegPolyline(coordinates: coordinates, count: coordinates.count)
            polyline.countryCode = destination.countryCode
            polyline.isBlocked = destination.activity.allBlocked
            return polyline
        }
    }
}

final class OriginAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let title: String? = String(localized: "This Mac")

    init(coordinate: CLLocationCoordinate2D) { self.coordinate = coordinate }
}

final class DestinationAnnotation: NSObject, MKAnnotation {
    private(set) var destination: MapDestination
    let coordinate: CLLocationCoordinate2D
    private(set) var title: String?
    private(set) var subtitle: String?

    init(destination: MapDestination, point: GeoPoint) {
        self.destination = destination
        coordinate = point.mapCoordinate
        title = destination.name
        subtitle = destination.summary
    }

    /// Refreshes counts without moving the marker; the route key guarantees the
    /// position is unchanged.
    func update(_ destination: MapDestination) {
        self.destination = destination
        subtitle = destination.summary
    }
}

/// How much a route or marker stands out.
enum MapEmphasis {
    case normal
    /// The selected connection or country.
    case strong
    /// Something else is selected.
    case dimmed
}

/// The map's own colors: gray for allowed and red for blocked. Lines are
/// lighter than circles, and the selected one is as dark.
enum NetworkMapPalette {
    /// Satellite imagery is dark whatever the window's appearance.
    static func isOnDark(style: NetworkMapStyle, appearance: NSAppearance) -> Bool {
        style == .satellite || appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// Red changes with the appearance, and the map draws off the main thread,
    /// where the current one isn't known.
    static func mark(blocked: Bool, style: NetworkMapStyle, appearance: NSAppearance) -> NSColor {
        let onDark = isOnDark(style: style, appearance: appearance)
        guard blocked else { return NSColor(white: onDark ? 0.92 : 0.2, alpha: 1) }
        var color = NSColor.systemRed
        (NSAppearance(named: onDark ? .darkAqua : .aqua) ?? appearance).performAsCurrentDrawingAppearance {
            color = NSColor(cgColor: NSColor.systemRed.cgColor) ?? .systemRed
        }
        return color
    }

    /// The edge around markers and text, so they read on any part of the map.
    static func halo(style: NetworkMapStyle, appearance: NSAppearance) -> NSColor {
        NSColor(white: isOnDark(style: style, appearance: appearance) ? 0.1 : 1, alpha: 0.85)
    }

    static func cable(estimated: Bool, style: NetworkMapStyle, appearance: NSAppearance) -> NSColor {
        mark(blocked: false, style: style, appearance: appearance).withAlphaComponent(estimated ? 0.08 : 0.14)
    }

    static let cableWidth: CGFloat = 0.5

    /// About 4:1 against the sea in light and 6:1 in dark, or as strong as a
    /// selected route with Increase Contrast. Turning that on changes the map's
    /// appearance, which redraws the routes.
    static func route(_ leg: RouteLegPolyline, emphasis: MapEmphasis, style: NetworkMapStyle, appearance: NSAppearance) -> NSColor {
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let color = leg.isBlocked || emphasis == .strong || contrast
            ? mark(blocked: leg.isBlocked, style: style, appearance: appearance)
            : NSColor(white: isOnDark(style: style, appearance: appearance) ? 0.65 : 0.42, alpha: 1)
        return emphasis == .dimmed ? color.withAlphaComponent(contrast ? 0.5 : 0.35) : color
    }

    static func routeWidth(_ emphasis: MapEmphasis) -> CGFloat { emphasis == .strong ? 3 : 1.5 }

    /// Dashes tell a blocked route apart when color can't.
    static func routeDashes(blocked: Bool) -> [NSNumber]? {
        blocked && NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor ? [6, 5] : nil
    }
}

/// Rounds a path's corners, so routes read as curves instead of a string of
/// straight pieces. Call it after splitting at the antimeridian: averaging across
/// that line would send the path around the world.
enum RouteSmoothing {
    private static let passes = 2

    static func smoothed(_ points: [GeoPoint]) -> [GeoPoint] {
        guard points.count > 2 else { return points }
        var path = points.map { (lat: $0.latitude, lon: $0.longitude) }
        for _ in 0..<passes {
            var next = [path[0]]
            next.reserveCapacity(path.count * 2)
            for (start, end) in zip(path, path.dropFirst()) {
                next.append((start.lat * 0.75 + end.lat * 0.25, start.lon * 0.75 + end.lon * 0.25))
                next.append((start.lat * 0.25 + end.lat * 0.75, start.lon * 0.25 + end.lon * 0.75))
            }
            next.append(path[path.count - 1])
            path = next
        }
        return path.map { GeoPoint(latitude: $0.lat, longitude: $0.lon) }
    }
}

extension MKMapView {
    /// The part of the map below the toolbar. It's all that MapKit counts as
    /// visible, both when it's asked to show something and in what it reports.
    func pane(top: Double, side: Double, bottom: Double) -> MapPane {
        MapPane(
            width: bounds.width, height: bounds.height - safeAreaInsets.top,
            top: top, side: side, bottom: bottom
        )
    }

    /// What the map shows, or is moving to.
    var shownFrame: MapFrame {
        let degree = MKMapSize.world.width / 360
        let visible = visibleMapRect
        return MapFrame(
            longitude: NetworkMapGeometry.wrapLongitude(visible.midX / degree - 180),
            y: 180 - visible.midY / degree, width: visible.width / degree
        )
    }

    func show(_ frame: MapFrame, in pane: MapPane, animated: Bool) {
        let degree = MKMapSize.world.width / 360
        let width = frame.width * degree
        let height = width * pane.height / pane.width
        setVisibleMapRect(MKMapRect(
            x: (frame.longitude + 180) * degree - width / 2,
            y: (180 - frame.y) * degree - height / 2, width: width, height: height
        ), animated: animated)
    }
}

/// Hosts the map, and shows a crosshair while placing this Mac.
final class NetworkMapContainerView: NSView {
    let mapView = MKMapView()
    var appearanceChanged: (() -> Void)?
    /// Called before the map resizes, which it reports as a region change.
    var sizeWillChange: (() -> Void)?
    var showsPlacementCursor = false {
        didSet { if showsPlacementCursor != oldValue { window?.invalidateCursorRects(for: self) } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        mapView.frame = bounds
        mapView.autoresizingMask = [.width, .height]
        addSubview(mapView)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        appearanceChanged?()
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { sizeWillChange?() }
        super.setFrameSize(newSize)
    }

    override func resetCursorRects() {
        if showsPlacementCursor { addCursorRect(bounds, cursor: .crosshair) }
    }
}
