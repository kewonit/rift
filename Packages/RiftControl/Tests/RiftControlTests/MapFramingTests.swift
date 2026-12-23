import Foundation
import Testing
@testable import RiftControl

private let sanFrancisco = GeoPoint(latitude: 37.75, longitude: -122.5)
private let stockholm = GeoPoint(latitude: 59.3, longitude: 18.1)
private let dublin = GeoPoint(latitude: 53.3, longitude: -6.3)
private let frankfurt = GeoPoint(latitude: 50.1, longitude: 8.7)
private let kansas = GeoPoint(latitude: 39, longitude: -98)
private let tokyo = GeoPoint(latitude: 35.7, longitude: 139.7)
private let auckland = GeoPoint(latitude: -36.8, longitude: 174.8)

/// The Map page at its usual size: wide, short, and partly under the toolbar.
private let pane = MapPane(width: 1_160, height: 313, top: 72, side: 40, bottom: 26)

@Test func routesFitAWideShortMapClearOfItsEdges() throws {
    let ends = [stockholm, dublin, frankfurt, kansas]
    let places = MapFraming.places(ends: ends, routes: [], keeping: sanFrancisco, in: pane)
    #expect(places.count == 5)
    let frame = try #require(MapFraming.frame(places, in: pane))
    #expect(frame.width <= MapFraming.widest)
    #expect(MapFraming.shows(places, in: frame, pane: pane))
    let positions = places.map { MapFraming.position(of: $0, in: frame, pane: pane) }
    #expect(positions.allSatisfy { $0.y >= 72 - 0.01 && $0.y <= 287.01 && $0.x >= 39.99 && $0.x <= 1_120.01 })
}

@Test func placesTooFarApartKeepTheOriginAndTheMostCountries() throws {
    let ends = [tokyo, stockholm, dublin, frankfurt, kansas]
    let places = MapFraming.places(ends: ends, routes: [], keeping: sanFrancisco, in: pane)
    #expect(places.first == sanFrancisco)
    #expect(!places.contains(tokyo) && places.count == 5)
    #expect(MapFraming.frame([sanFrancisco] + ends, in: pane) == nil)
    let frame = try #require(MapFraming.frame(places, in: pane))
    #expect(!MapFraming.shows([tokyo], in: frame, pane: pane))
}

@Test func aFrameCrossesTheDateLineTheShortWay() throws {
    let frame = try #require(MapFraming.frame([sanFrancisco, tokyo], in: pane))
    #expect(MapFraming.shows([sanFrancisco, tokyo], in: frame, pane: pane))
    #expect(abs(frame.longitude) > 160)
    let position = MapFraming.position(of: tokyo, in: frame, pane: pane)
    #expect(position.x < MapFraming.position(of: sanFrancisco, in: frame, pane: pane).x)
    let south = try #require(MapFraming.frame([auckland, GeoPoint(latitude: -30, longitude: -170)], in: pane))
    #expect(south.width == MapFraming.closest)
}

@Test func aWholeRouteIsFramedOnlyWhenItFits() {
    let detour = GeoPoint(latitude: 30, longitude: -40)
    #expect(MapFraming.places(ends: [dublin], routes: [detour], keeping: kansas, in: pane) == [kansas, dublin, detour])
    let panama = GeoPoint(latitude: 9, longitude: -79)
    #expect(MapFraming.places(ends: [stockholm], routes: [panama], keeping: sanFrancisco, in: pane)
        == [sanFrancisco, stockholm])
}

@Test func onePlaceStillShowsTheCountriesAroundIt() throws {
    let frame = try #require(MapFraming.frame([kansas], in: pane))
    #expect(frame.width == MapFraming.closest)
    #expect(MapFraming.shows([kansas], in: frame, pane: pane))
    #expect(MapFraming.frame([], in: pane) == nil)
    #expect(MapFraming.frame([kansas], in: MapPane(width: 60, height: 40, top: 72, side: 40, bottom: 26)) == nil)
}

@Test func aRouteOutsideTheMapIsNoticed() throws {
    let frame = try #require(MapFraming.frame([dublin, frankfurt], in: pane))
    #expect(MapFraming.shows([dublin, frankfurt], in: frame, pane: pane))
    #expect(!MapFraming.shows([dublin, sanFrancisco], in: frame, pane: pane))
    // Under the toolbar counts as outside.
    let covered = MapFrame(longitude: frame.longitude, y: frame.y - 60 * frame.width / pane.width, width: frame.width)
    #expect(!MapFraming.shows([dublin, frankfurt], in: covered, pane: pane))
}
