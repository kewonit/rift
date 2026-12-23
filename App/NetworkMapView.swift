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
    let style: NetworkMapStyle
    let reduceMotion: Bool
    let fitRequest: Int
    let placeOrigin: (CoarseMapCoordinate) -> Void
    let selectCountry: (String?) -> Void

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
        /// The highlight when the map last checked what's in view. A selection
        /// can come before the first routes do.
        private var framedHighlight: Set<String> = []
        private var shownStyle: NetworkMapStyle?
        private var shownOrigin: CoarseMapOrigin??
        private var shownFitRequest = 0
        private var fittedOrigin: CoarseMapOrigin?
        /// What the map is fitted to until the user moves it. Empty means every
        /// route.
        private var fittedCountries: Set<String>?
        /// The selection moved the map away from showing every route.
        private var leftOverview = false
        private var fitting = false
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
            if shownDestinations != view.destinations || highlightChanged {
                shownDestinations = view.destinations
                shownHighlight = view.highlightedCountries
                syncRoutes(in: mapView, highlightChanged: highlightChanged)
                keepRoutesInView(in: mapView)
            }
            if shownFitRequest != view.fitRequest {
                shownFitRequest = view.fitRequest
                fit(countries: view.highlightedCountries, in: mapView, animated: true)
            }
        }

        /// Moves the map only when what it should show is outside it.
        private func keepRoutesInView(in mapView: MKMapView) {
            guard let origin = parent?.origin, !shownDestinations.isEmpty else { return }
            let highlightChanged = framedHighlight != shownHighlight
            framedHighlight = shownHighlight
            if fittedOrigin != origin {
                // The first fit jumps straight there: animating from the world
                // view loads tiles for every zoom level in between.
                fittedOrigin = origin
                fit(countries: [], in: mapView, animated: false)
            }
            if !shownHighlight.isEmpty {
                if highlightChanged, !shows(countries: shownHighlight, in: mapView) {
                    if fittedCountries?.isEmpty == true { leftOverview = true }
                    fit(countries: shownHighlight, in: mapView, animated: true)
                }
            } else if leftOverview || fittedCountries?.isEmpty == true && !shows(countries: [], in: mapView) {
                // Nothing is selected any more, or a new country is outside.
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
            let wasSet = shownOrigin.flatMap { $0 } != nil
            shownOrigin = .some(origin)
            if let originAnnotation { mapView.removeAnnotation(originAnnotation) }
            originAnnotation = nil
            guard let origin else { return }
            let annotation = OriginAnnotation(coordinate: origin.mapCoordinate)
            originAnnotation = annotation
            mapView.addAnnotation(annotation)
            if !wasSet {
                let region = MKCoordinateRegion(
                    center: origin.mapCoordinate,
                    span: MKCoordinateSpan(latitudeDelta: 70, longitudeDelta: 120)
                )
                mapView.setRegion(mapView.regionThatFits(region), animated: false)
            }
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
                var legs: [RouteLegPolyline] = []
                if case .undersea(let routeLegs, _) = destination.route {
                    for leg in routeLegs {
                        let isCable = if case .cable = leg.kind { true } else { false }
                        for part in NetworkMapGeometry.splitAtAntimeridian(leg.points) {
                            legs.append(RouteLegPolyline.make(
                                RouteSmoothing.smoothed(part), countryCode: code,
                                isCable: isCable, isBlocked: destination.activity.allBlocked
                            ))
                        }
                    }
                }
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

        /// The map's size, less the toolbar and enough room at each edge for a
        /// whole marker and the words This Mac.
        private func pane(of mapView: MKMapView) -> MapPane {
            MapPane(
                width: mapView.bounds.width, height: mapView.bounds.height,
                top: mapView.safeAreaInsets.top + 16, side: 36, bottom: 26
            )
        }

        /// The origin and the routes to some countries, or to all of them.
        private func places(for countries: Set<String>, in pane: MapPane) -> [GeoPoint] {
            let shown = shownDestinations.filter { countries.isEmpty || countries.contains($0.countryCode) }
            let origin = parent?.origin.map {
                GeoPoint(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
            }
            return MapFraming.places(
                ends: shown.compactMap(\.route.destination),
                routes: shown.flatMap { destination -> [GeoPoint] in
                    guard case .undersea(let legs, _) = destination.route else { return [] }
                    return legs.flatMap(\.points)
                },
                keeping: origin, in: pane
            )
        }

        private func shows(countries: Set<String>, in mapView: MKMapView) -> Bool {
            let pane = pane(of: mapView)
            let degree = MKMapSize.world.width / 360
            let visible = mapView.visibleMapRect
            let frame = MapFrame(
                longitude: NetworkMapGeometry.wrapLongitude(visible.midX / degree - 180),
                y: 180 - visible.midY / degree, width: visible.width / degree
            )
            return MapFraming.shows(places(for: countries, in: pane), in: frame, pane: pane)
        }

        private func fit(countries: Set<String>, in mapView: MKMapView, animated: Bool) {
            let pane = pane(of: mapView)
            guard let frame = MapFraming.frame(places(for: countries, in: pane), in: pane) else { return }
            let degree = MKMapSize.world.width / 360
            let width = frame.width * degree
            let height = width * pane.height / pane.width
            let rect = MKMapRect(
                x: (frame.longitude + 180) * degree - width / 2,
                y: (180 - frame.y) * degree - height / 2, width: width, height: height
            )
            fittedCountries = countries
            // MapKit calls regionWillChange before this returns, and not at all
            // if nothing moves.
            fitting = true
            mapView.setVisibleMapRect(rect, animated: animated && parent?.reduceMotion == false)
            fitting = false
        }

        /// Fits again once the pane stops changing size, unless the user has moved
        /// the map.
        func paneWillResize() {
            guard fittedCountries != nil else { return }
            resizing = true
            refitTask?.cancel()
            refitTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                self.resizing = false
                guard let mapView = self.mapView, let countries = self.fittedCountries else { return }
                self.fit(countries: countries, in: mapView, animated: true)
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
