import AppKit
import RiftControl
import RiftCore
import SwiftUI

/// The map on the Map page: Apple Maps, the faint cable network, and the
/// estimated routes of the connections in the table.
struct LiveMapCanvas: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let displayed: [MonitorDisplayRow]
    let selectedCountry: String?
    let selectCountry: (String?) -> Void
    let originController: MapOriginController
    let selectedEventIDs: Set<String>
    /// Names the selected rows, so the map moves when the selection changes.
    let selectedRows: String?
    let position: NetworkMapPosition
    let windowIsVisible: Bool
    let isPreview: Bool
    /// The location prompt waits until the filter is on, so setup comes first.
    let promptsForLocation: Bool
    let style: NetworkMapStyle
    let fitRequest: Int
    let onReady: () -> Void
    private let store = NetworkMapStore.shared
    @State private var activity: [CountryActivity] = []
    @State private var destinations: [MapDestination] = []
    @State private var outOfView: [String] = []
    @State private var generation = 0
    /// MapKit holds a few hundred MB of tiles and textures. Keep the map while
    /// the window is only briefly hidden, then release it.
    @State private var keepsMap = true
    @State private var releaseTask: Task<Void, Never>?
    private static let releaseDelay: Duration = .seconds(30)

    private var highlighted: Set<String> {
        if let selectedCountry { return [selectedCountry] }
        guard !selectedEventIDs.isEmpty else { return [] }
        return Set(activity.filter { !selectedEventIDs.isDisjoint(with: $0.eventIDs) }.map(\.countryCode))
    }

    var body: some View {
        mapLayer
            .overlay(alignment: .top) { messageBar }
            .overlay(alignment: .bottomTrailing) { notes }
            .onAppear {
                store.load()
                onReady()
            }
            .onChange(of: windowIsVisible, initial: true) { _, visible in scheduleRelease(visible) }
            .onDisappear { releaseTask?.cancel() }
            .onChange(of: displayed, initial: true) { _, _ in recompute() }
            .onChange(of: originController.origin) { _, _ in recompute() }
            .onChange(of: store.resources != nil) { _, _ in recompute() }
    }

    @ViewBuilder
    private var mapLayer: some View {
        if keepsMap {
            networkMap
        } else {
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea(.container, edges: .top)
        }
    }

    private func scheduleRelease(_ visible: Bool) {
        releaseTask?.cancel()
        releaseTask = nil
        if visible {
            keepsMap = true
            return
        }
        releaseTask = Task {
            try? await Task.sleep(for: Self.releaseDelay)
            guard !Task.isCancelled else { return }
            keepsMap = false
        }
    }

    private var networkMap: some View {
        NetworkMapView(
            resources: store.resources,
            destinations: destinations,
            origin: originController.origin,
            isPlacingOrigin: originController.isPlacingManually,
            highlightedCountries: highlighted,
            selection: selectedCountry ?? selectedRows,
            position: position,
            style: style,
            reduceMotion: reduceMotion,
            fitRequest: fitRequest,
            placeOrigin: placeOrigin,
            selectCountry: selectCountry,
            outOfViewChanged: { outOfView = $0 }
        )
        // Only under the toolbar: under the sidebar and inspector, their glass
        // would pick up the color of the map.
        .ignoresSafeArea(.container, edges: .top)
    }

    @ViewBuilder
    private var messageBar: some View {
        if originController.isPlacingManually {
            RiftMessageBar(message: String(localized: "Click the map where this Mac is.")) {
                Button("Cancel") { originController.cancelPlacement() }
            }
        } else if store.loadFailed {
            RiftMessageBar(message: String(localized: "The cable map couldn’t load."), kind: .problem) { EmptyView() }
        } else if originController.origin == nil, promptsForLocation {
            RiftMessageBar(message: String(localized: "To see routes, set this Mac’s location.")) {
                Button("Set Location…") { originController.beginManualPlacement() }
            }
        }
    }

    private var notes: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if !outOfView.isEmpty {
                Text(outOfViewNote)
                    .font(.subheadline)
                    .foregroundStyle(style == .satellite ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .multilineTextAlignment(.trailing)
            }
            // The cable data's license asks for this.
            Text("© OpenStreetMap")
                .font(.caption)
                // Satellite imagery is dark whatever the window's appearance.
                .foregroundStyle(style == .satellite ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
        }
        .padding(.horizontal, RiftDesign.Spacing.s)
        .padding(.vertical, RiftDesign.Spacing.xs)
        .allowsHitTesting(false)
    }

    /// Names at most three countries, those with the most connections.
    private var outOfViewNote: String {
        let names = outOfView.prefix(3).joined(separator: ", ")
        let more = outOfView.count - 3
        return more > 0
            ? String(localized: "Not in view: \(names) and \(more) more")
            : String(localized: "Not in view: \(names)")
    }

    private func placeOrigin(_ coordinate: CoarseMapCoordinate) {
        originController.origin = CoarseMapOrigin(coordinate: coordinate)
        originController.cancelPlacement()
    }

    /// Groups rows by country off the main thread, then asks the store for
    /// routes. A newer request supersedes an older one.
    private func recompute() {
        generation &+= 1
        let current = generation
        let rows = displayed
        let origin = originController.origin?.coordinate
        guard let table = store.resources?.table else {
            activity = []; destinations = []
            return
        }
        let preview = isPreview
        Task {
            let grouped = await Task.detached(priority: .userInitiated) {
                CountryActivityBuilder.build(rows) { address in
#if DEBUG
                    if preview { return MonitorFixtureData.countryCode(for: address) }
#endif
                    return table.countryCode(for: address)
                }
            }.value
            guard current == generation else { return }
            if activity != grouped { activity = grouped }
            let result = await store.destinations(for: grouped, origin: origin)
            guard current == generation else { return }
            if destinations != result { destinations = result }
            if let selectedCountry, !result.contains(where: { $0.countryCode == selectedCountry }) {
                selectCountry(nil)
            }
        }
    }
}
