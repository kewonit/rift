import MapKit
import RiftControl
import SwiftUI

struct CoarseMapOrigin: Hashable {
    let coordinate: CoarseMapCoordinate

    var mapCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

/// The user's own map location. Rift never looks it up; the user places it on the map.
@MainActor
@Observable
final class MapOriginController {
    private static let defaultsKey = "liveMapOriginCoordinateV2"

    var origin: CoarseMapOrigin? {
        didSet { if persists { save() } }
    }
    var isPlacingManually = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let persists: Bool

    init(defaults: UserDefaults = .standard, persists: Bool = true) {
        self.defaults = defaults
        self.persists = persists
        guard persists,
              let stored = defaults.array(forKey: Self.defaultsKey) as? [Double],
              stored.count == 2,
              let coordinate = try? CoarseMapCoordinate(latitude: stored[0], longitude: stored[1])
        else { return }
        origin = CoarseMapOrigin(coordinate: coordinate)
    }

    func beginManualPlacement() { isPlacingManually = true }
    func cancelPlacement() { isPlacingManually = false }
    func clearOrigin() {
        isPlacingManually = false
        origin = nil
    }

    private func save() {
        if let origin {
            defaults.set(
                [origin.coordinate.latitude, origin.coordinate.longitude],
                forKey: Self.defaultsKey
            )
        } else {
            defaults.removeObject(forKey: Self.defaultsKey)
        }
    }
}

struct LiveMapInformation: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("About the Map").font(.headline)
            Text("Faint lines are undersea internet cables. Darker lines are the cables each connection most likely uses. Rift estimates routes on your Mac and can’t see the real ones.")
            Text("A red circle means Rift blocked every connection to a country. A red ring means it blocked some.")
            Text("The map shows the 12 countries with the most connections. It leaves out local connections and servers without a known country.")
            Text("Your location stays on this Mac. Apple Maps draws the map and gets no connection details from Rift.")
            Text("Cable data © OpenStreetMap contributors (ODbL). Country data from ip-location-db (public domain) and Natural Earth.")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 340, alignment: .leading)
        .padding(16)
    }
}
