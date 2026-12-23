import AppKit
import MapKit
import RiftControl
import SwiftUI

/// Apple Maps with the faint undersea cable network, the user's location, and
/// the estimated routes of the connections in view.
struct NetworkMapView: NSViewRepresentable {
    let resources: NetworkMapResources?
    let destinations: [MapDestination]
    let origin: CoarseMapOrigin?
    let isPlacingOrigin: Bool
    let highlightedCountries: Set<String>
    /// The selected row or country. The map moves for a new selection, not for
    /// new connections in it.
    let selection: String?
    let style: NetworkMapStyle
    let reduceMotion: Bool
    let fitRequest: Int
    let placeOrigin: (CoarseMapCoordinate) -> Void
    let selectCountry: (String?) -> Void
    /// The names of countries that the map leaves out.
    let outOfViewChanged: ([String]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NetworkMapContainerView {
        let container = NetworkMapContainerView()
        let mapView = container.mapView
        mapView.delegate = context.coordinator
        mapView.preferredConfiguration = style.configuration
        mapView.isRotateEnabled = false
        mapView.isPitchEnabled = false
        mapView.showsCompass = false
        mapView.showsZoomControls = false
        mapView.showsScale = false
        // Rift never shows buildings; skipping them saves tile data when zoomed in.
        mapView.showsBuildings = false
        mapView.register(DestinationMarkerView.self, forAnnotationViewWithReuseIdentifier: DestinationMarkerView.reuseIdentifier)
        mapView.register(OriginMarkerView.self, forAnnotationViewWithReuseIdentifier: OriginMarkerView.reuseIdentifier)
        mapView.setAccessibilityLabel(String(localized: "Map of undersea cables and where connections go"))
        // Until there's something to show, start near the user's time zone.
        let longitude = Double(TimeZone.current.secondsFromGMT()) / 240
        mapView.setRegion(mapView.regionThatFits(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 25, longitude: min(max(longitude, -180), 180)),
            span: MKCoordinateSpan(latitudeDelta: 70, longitudeDelta: 120)
        )), animated: false)
        let click = NSClickGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleClick(_:))
        )
        click.delegate = context.coordinator
        mapView.addGestureRecognizer(click)
        context.coordinator.container = container
        container.appearanceChanged = { [weak coordinator = context.coordinator] in
            coordinator?.refreshStyle()
        }
        container.sizeWillChange = { [weak coordinator = context.coordinator] in
            coordinator?.paneWillResize()
        }
        return container
    }

    func updateNSView(_ container: NetworkMapContainerView, context: Context) {
        context.coordinator.update(with: self)
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, NSGestureRecognizerDelegate {
        /// What decides a route's geometry. Counts can change without touching it.
        struct RouteKey: Equatable {
            let route: CableRoute
            let allBlocked: Bool
        }

        private struct Entry {
            let key: RouteKey
            let legs: [RouteLegPolyline]
            let annotation: DestinationAnnotation
        }

        weak var container: NetworkMapContainerView?
        private var parent: NetworkMapView?
        private let muting = MapMutingOverlay.make()
        private var networkOverlays: [CableNetworkOverlay] = []
        private var entries: [String: Entry] = [:]
        private var originAnnotation: OriginAnnotation?
        private var shownDestinations: [MapDestination] = []
        private var shownHighlight: Set<String> = []
        private var shownSelection: String?
        /// The selection when the map last checked what's in view. It can come
        /// before the first routes do.
        private var framedSelection: String?
        private var shownStyle: NetworkMapStyle?
        private var shownOrigin: CoarseMapOrigin??
        private var shownFitRequest = 0
        private var fittedOrigin: CoarseMapOrigin?
        /// What the map is fitted to until the user moves it. Empty means every
        /// route.
        private var fittedCountries: Set<String>?
        /// The countries in view the last time every route was asked for.
        private var overview: Set<String> = []
        private var reportedOutOfView: [String] = []
        /// The selection moved the map away from showing every route.
        private var leftOverview = false
        private var fitting = false
        private var willMove = false
        private var needsOverview = false
        /// The map is around this Mac, before there are routes to show.
        private var hasRegion = false
        private var resizing = false
        private var refitTask: Task<Void, Never>?
        private var updatingSelection = false

        private var mapView: MKMapView? { container?.mapView }

        func update(with view: NetworkMapView) {
            parent = view
            guard let container, let mapView else { return }
            container.showsPlacementCursor = view.isPlacingOrigin
            if shownStyle != view.style {
                shownStyle = view.style
                mapView.preferredConfiguration = view.style.configuration
                refreshStyle()
            }
            if networkOverlays.isEmpty, let resources = view.resources {
                networkOverlays = [
                    CableNetworkOverlay.make(paths: resources.estimatedRoutes, estimated: true),
                    CableNetworkOverlay.make(paths: resources.mappedCables, estimated: false),
                ]
                mapView.addOverlays(networkOverlays, level: .aboveRoads)
            }
            if shownOrigin != .some(view.origin) {
                updateOrigin(view.origin, in: mapView)
            }
            let highlightChanged = shownHighlight != view.highlightedCountries
            if shownDestinations != view.destinations || highlightChanged || shownSelection != view.selection {
                shownDestinations = view.destinations
                shownHighlight = view.highlightedCountries
                shownSelection = view.selection
                syncRoutes(in: mapView, highlightChanged: highlightChanged)
                moveSoon()
            }
            if shownFitRequest != view.fitRequest {
                shownFitRequest = view.fitRequest
                needsOverview = true
                moveSoon()
            }
        }

        /// Moves the map once SwiftUI's update is over. MapKit lays out the
        /// whole window when it moves, and in the middle of an update that can
        /// go on forever.
        private func moveSoon() {
            guard !willMove else { return }
            willMove = true
            Task { [weak self] in
                guard let self else { return }
                willMove = false
                guard let mapView else { return }
                if needsOverview {
                    needsOverview = false
                    leftOverview = false
                    fit(countries: [], in: mapView, animated: true)
                }
                keepRoutesInView(in: mapView)
                reportOutOfView(in: mapView)
            }
        }

        /// Moves the map when the person selects something outside it, or when
        /// another view would show more countries. Once they move it themselves,
        /// it stays until they select something.
        private func keepRoutesInView(in mapView: MKMapView) {
            guard let origin = parent?.origin else { return }
            guard !shownDestinations.isEmpty else {
                if fittedOrigin == nil, !hasRegion, let point = originPoint {
                    hasRegion = true
                    let y = MapFrame.mercator(point.latitude)
                    move(mapView, to: MapFrame(longitude: point.longitude, y: y, width: 120), animated: false)
                }
                return
            }
            if fittedOrigin != origin {
                // The first fit jumps straight there: animating from the world
                // view loads tiles for every zoom level in between.
                fittedOrigin = origin
                fit(countries: [], in: mapView, animated: false)
            }
            if shownSelection != nil {
                guard framedSelection != shownSelection, !shownHighlight.isEmpty else { return }
                framedSelection = shownSelection
                guard !shows(countries: shownHighlight, in: mapView) else { return }
                if fittedCountries?.isEmpty == true { leftOverview = true }
                fit(countries: shownHighlight, in: mapView, animated: true)
            } else {
                framedSelection = nil
                guard leftOverview || fittedCountries?.isEmpty == true && !keepsOverview(in: mapView) else { return }
                leftOverview = false
                fit(countries: [], in: mapView, animated: true)
            }
        }

        func refreshStyle() {
            guard let mapView else { return }
            mapView.removeOverlays(mapView.overlays)
            if parent?.style == .standard { mapView.addOverlay(muting, level: .aboveRoads) }
            mapView.addOverlays(networkOverlays, level: .aboveRoads)
            addRoutes(entries.values.flatMap(\.legs), to: mapView)
            refreshEmphasis(in: mapView)
            if let originAnnotation {
                (mapView.view(for: originAnnotation) as? OriginMarkerView)?.style = parent?.style ?? .standard
            }
        }

        /// Blocked routes go lower: where they share a cable with an allowed
        /// one, the cable is in use.
        private func addRoutes(_ legs: [RouteLegPolyline], to mapView: MKMapView) {
            mapView.addOverlays(legs.filter(\.isBlocked), level: .aboveRoads)
            mapView.addOverlays(legs.filter { !$0.isBlocked }, level: .aboveLabels)
        }

        private func updateOrigin(_ origin: CoarseMapOrigin?, in mapView: MKMapView) {
            shownOrigin = .some(origin)
            if let originAnnotation { mapView.removeAnnotation(originAnnotation) }
            originAnnotation = nil
            guard let origin else { return }
            let annotation = OriginAnnotation(coordinate: origin.mapCoordinate)
            originAnnotation = annotation
            mapView.addAnnotation(annotation)
            moveSoon()
        }

        /// Adds, removes or replaces only the routes whose geometry changed, and
        /// updates counts and dimming in place for the rest.
        private func syncRoutes(in mapView: MKMapView, highlightChanged: Bool) {
            var byCountry: [String: MapDestination] = [:]
            for destination in shownDestinations where destination.route.destination != nil {
                byCountry[destination.countryCode] = destination
            }
            let diff = KeyedDiff(
                old: entries.mapValues(\.key),
                new: byCountry.mapValues { RouteKey(route: $0.route, allBlocked: $0.activity.allBlocked) }
            )
            for code in diff.removed + diff.changed {
                guard let entry = entries.removeValue(forKey: code) else { continue }
                mapView.removeOverlays(entry.legs)
                mapView.removeAnnotation(entry.annotation)
            }
            var addedLegs: [RouteLegPolyline] = []
            var addedAnnotations: [DestinationAnnotation] = []
            for code in diff.inserted + diff.changed {
                guard let destination = byCountry[code], let point = destination.route.destination else { continue }
                let legs = RouteLegPolyline.legs(to: destination)
                let annotation = DestinationAnnotation(destination: destination, point: point)
                entries[code] = Entry(
                    key: RouteKey(route: destination.route, allBlocked: destination.activity.allBlocked),
                    legs: legs, annotation: annotation
                )
                addedLegs += legs
                addedAnnotations.append(annotation)
            }
            for code in diff.unchanged {
                guard let destination = byCountry[code], let annotation = entries[code]?.annotation else { continue }
                annotation.update(destination)
                (mapView.view(for: annotation) as? DestinationMarkerView)?
                    .configure(destination, emphasis: emphasis(of: code), style: parent?.style ?? .standard)
            }
            addRoutes(addedLegs, to: mapView)
            if !addedAnnotations.isEmpty { mapView.addAnnotations(addedAnnotations) }
            if highlightChanged { refreshEmphasis(in: mapView) }
            syncSelection(in: mapView)
        }

        private func refreshEmphasis(in mapView: MKMapView) {
            for (code, entry) in entries {
                for leg in entry.legs {
                    guard let renderer = mapView.renderer(for: leg) as? MKPolylineRenderer else { continue }
                    style(renderer, for: leg, in: mapView)
                    renderer.setNeedsDisplay()
                }
                (mapView.view(for: entry.annotation) as? DestinationMarkerView)?.configure(
                    entry.annotation.destination, emphasis: emphasis(of: code), style: parent?.style ?? .standard
                )
            }
        }

        private func style(_ renderer: MKPolylineRenderer, for leg: RouteLegPolyline, in mapView: MKMapView) {
            let emphasis = emphasis(of: leg.countryCode)
            renderer.strokeColor = NetworkMapPalette.route(
                leg, emphasis: emphasis, style: parent?.style ?? .standard, appearance: mapView.effectiveAppearance
            )
            renderer.lineWidth = NetworkMapPalette.routeWidth(emphasis)
            renderer.lineDashPattern = NetworkMapPalette.routeDashes(blocked: leg.isBlocked)
        }

        private func emphasis(of countryCode: String) -> MapEmphasis {
            if shownHighlight.isEmpty { return .normal }
            return shownHighlight.contains(countryCode) ? .strong : .dimmed
        }

        private func syncSelection(in mapView: MKMapView) {
            updatingSelection = true
            defer { updatingSelection = false }
            let selected = shownHighlight.count == 1
                ? shownHighlight.first.flatMap { entries[$0]?.annotation } : nil
            if let selected {
                if !mapView.selectedAnnotations.contains(where: { $0 === selected }) {
                    mapView.selectAnnotation(selected, animated: false)
                }
            } else {
                for annotation in mapView.selectedAnnotations { mapView.deselectAnnotation(annotation, animated: false) }
            }
        }

        // MARK: Framing

        /// The edges leave room for a whole marker, and for the words This Mac
        /// above the Apple Maps logo.
        private func pane(of mapView: MKMapView) -> MapPane { mapView.pane(top: 16, side: 36, bottom: 48) }

        /// The origin and the routes to some countries, or to all of them.
        private func places(for countries: Set<String>, in pane: MapPane) -> [GeoPoint] {
            let shown = shownDestinations.filter { countries.isEmpty || countries.contains($0.countryCode) }
            return MapFraming.places(
                ends: shown.compactMap(\.route.destination),
                routes: shown.flatMap { destination -> [GeoPoint] in
                    guard case .undersea(let legs, _) = destination.route else { return [] }
                    return legs.flatMap(\.points)
                },
                keeping: originPoint,
                preferring: shown.filter { overview.contains($0.countryCode) }.compactMap(\.route.destination),
                in: pane
            )
        }

        private var originPoint: GeoPoint? {
            parent?.origin.map { GeoPoint(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
        }

        private func keepsOverview(in mapView: MKMapView) -> Bool {
            guard let origin = originPoint else { return true }
            return MapFraming.keeps(
                mapView.shownFrame, ends: shownDestinations.compactMap(\.route.destination),
                anchor: origin, in: pane(of: mapView)
            )
        }

        /// Says which countries the map leaves out, or which of the selected
        /// ones while something is selected.
        private func reportOutOfView(in mapView: MKMapView) {
            guard !resizing else { return }
            // Half a marker at the edge still counts as in view.
            let frame = mapView.shownFrame
            let edges = mapView.pane(top: 0, side: 0, bottom: 0)
            guard edges.width > 0, edges.height > 0 else { return }
            let names = shownDestinations.filter { destination in
                guard let point = destination.route.destination,
                      shownHighlight.isEmpty || shownHighlight.contains(destination.countryCode) else { return false }
                return !MapFraming.shows([point], in: frame, pane: edges)
            }.map(\.name)
            guard names != reportedOutOfView else { return }
            reportedOutOfView = names
            // This can run while SwiftUI is updating the map.
            Task { @MainActor [weak self] in self?.parent?.outOfViewChanged(names) }
        }

        private func shows(countries: Set<String>, in mapView: MKMapView) -> Bool {
            let pane = pane(of: mapView)
            return MapFraming.shows(places(for: countries, in: pane), in: mapView.shownFrame, pane: pane)
        }

        private func fit(countries: Set<String>, in mapView: MKMapView, animated: Bool) {
            let pane = pane(of: mapView)
            let places = places(for: countries, in: pane)
            fittedCountries = countries
            guard let frame = MapFraming.frame(places, in: pane) else { return }
            if countries.isEmpty {
                overview = Set(shownDestinations.filter {
                    $0.route.destination.map(places.contains) ?? false
                }.map(\.countryCode))
            }
            move(mapView, to: frame, animated: animated)
            reportOutOfView(in: mapView)
        }

        private func move(_ mapView: MKMapView, to frame: MapFrame, animated: Bool) {
            // MapKit calls regionWillChange before this returns, and not at all
            // if nothing moves.
            fitting = true
            mapView.show(frame, in: pane(of: mapView), animated: animated && parent?.reduceMotion == false)
            fitting = false
        }

        /// Fits again once the pane stops changing size, unless the user has moved
        /// the map.
        func paneWillResize() {
            resizing = true
            refitTask?.cancel()
            refitTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                self.resizing = false
                guard let mapView = self.mapView else { return }
                if let countries = self.fittedCountries {
                    self.fit(countries: countries, in: mapView, animated: true)
                } else {
                    self.reportOutOfView(in: mapView)
                }
            }
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            if let muting = overlay as? MapMutingOverlay { return muting.renderer(appearance: mapView.effectiveAppearance) }
            if let network = overlay as? CableNetworkOverlay {
                let renderer = MKMultiPolylineRenderer(multiPolyline: network)
                renderer.strokeColor = NetworkMapPalette.cable(
                    estimated: network.isEstimated, style: parent?.style ?? .standard,
                    appearance: mapView.effectiveAppearance
                )
                renderer.lineWidth = NetworkMapPalette.cableWidth
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            if let leg = overlay as? RouteLegPolyline {
                let renderer = MKPolylineRenderer(polyline: leg)
                style(renderer, for: leg, in: mapView)
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            if annotation is OriginAnnotation {
                let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: OriginMarkerView.reuseIdentifier, for: annotation
                )
                (view as? OriginMarkerView)?.style = parent?.style ?? .standard
                return view
            }
            guard let destination = annotation as? DestinationAnnotation,
                  let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: DestinationMarkerView.reuseIdentifier, for: annotation
                  ) as? DestinationMarkerView else { return nil }
            view.configure(
                destination.destination,
                emphasis: emphasis(of: destination.destination.countryCode),
                style: parent?.style ?? .standard
            )
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard !updatingSelection else { return }
            if let destination = view.annotation as? DestinationAnnotation {
                parent?.selectCountry(destination.destination.countryCode)
            }
        }

        func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView) {
            guard !updatingSelection, view.annotation is DestinationAnnotation else { return }
            Task { @MainActor [weak self, weak mapView] in
                guard let self, let mapView,
                      !mapView.selectedAnnotations.contains(where: { $0 is DestinationAnnotation }) else { return }
                parent?.selectCountry(nil)
            }
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            guard !fitting, !resizing else { return }
            fittedCountries = nil
            leftOverview = false
            framedSelection = shownSelection
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            reportOutOfView(in: mapView)
        }

        // MARK: Placing the user's location

        func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
            parent?.isPlacingOrigin == true
        }

        @objc func handleClick(_ recognizer: NSClickGestureRecognizer) {
            guard let mapView, parent?.isPlacingOrigin == true else { return }
            let coordinate = mapView.convert(recognizer.location(in: mapView), toCoordinateFrom: mapView)
            guard let coarse = try? CoarseMapCoordinate(
                latitude: coordinate.latitude, longitude: coordinate.longitude
            ) else { return }
            parent?.placeOrigin(coarse)
        }
    }
}
