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

/// The Map page at its usual size: wide and short.
private let pane = MapPane(width: 1_160, height: 261, top: 20, side: 40, bottom: 26)

@Test func routesFitAWideShortMapClearOfItsEdges() throws {
    let ends = [stockholm, dublin, frankfurt, kansas]
    let places = MapFraming.places(ends: ends, routes: [], keeping: sanFrancisco, in: pane)
    #expect(places.count == 5)
    let frame = try #require(MapFraming.frame(places, in: pane))
    #expect(frame.width <= MapFraming.widest)
    #expect(MapFraming.shows(places, in: frame, pane: pane))
    let positions = places.map { MapFraming.position(of: $0, in: frame, pane: pane) }
    #expect(positions.allSatisfy { $0.y >= 19.99 && $0.y <= 235.01 && $0.x >= 39.99 && $0.x <= 1_120.01 })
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
    #expect(MapFraming.frame([kansas], in: MapPane(width: 60, height: 40, top: 20, side: 40, bottom: 26)) == nil)
}

@Test func aRouteOutsideTheMapIsNoticed() throws {
    let frame = try #require(MapFraming.frame([dublin, frankfurt], in: pane))
    #expect(MapFraming.shows([dublin, frankfurt], in: frame, pane: pane))
    #expect(!MapFraming.shows([dublin, sanFrancisco], in: frame, pane: pane))
    // Too close to the top edge counts as outside.
    let covered = MapFrame(longitude: frame.longitude, y: frame.y - 60 * frame.width / pane.width, width: frame.width)
    #expect(!MapFraming.shows([dublin, frankfurt], in: covered, pane: pane))
}

private let seoul = GeoPoint(latitude: 37.6, longitude: 127)

@Test func theMapStaysWhileNoOtherViewShowsMoreCountries() throws {
    // Two countries across the Atlantic, then as many across the Pacific.
    let atlantic = [dublin, frankfurt]
    let frame = try #require(MapFraming.frame([sanFrancisco] + atlantic, in: pane))
    for ends in [atlantic, atlantic + [tokyo], [tokyo] + atlantic + [seoul], [seoul, tokyo, frankfurt, dublin]] {
        #expect(MapFraming.keeps(frame, ends: ends, anchor: sanFrancisco, in: pane))
        let places = MapFraming.places(ends: ends, routes: [], keeping: sanFrancisco, preferring: atlantic, in: pane)
        #expect(Set(places) == Set([sanFrancisco] + atlantic))
    }
    // The other ocean wins only with more countries.
    let honolulu = GeoPoint(latitude: 21.3, longitude: -157.9)
    let more = atlantic + [tokyo, seoul, honolulu]
    #expect(!MapFraming.keeps(frame, ends: more, anchor: sanFrancisco, in: pane))
    let places = MapFraming.places(ends: more, routes: [], keeping: sanFrancisco, preferring: atlantic, in: pane)
    #expect(Set(places) == [sanFrancisco, tokyo, seoul, honolulu])
}

@Test func theMapMovesForACountryThatFitsWithTheOthersOrWhenThisMacIsOutOfView() throws {
    let frame = try #require(MapFraming.frame([sanFrancisco, kansas], in: pane))
    #expect(MapFraming.keeps(frame, ends: [kansas], anchor: sanFrancisco, in: pane))
    #expect(!MapFraming.keeps(frame, ends: [kansas, dublin], anchor: sanFrancisco, in: pane))
    #expect(!MapFraming.keeps(frame, ends: [kansas], anchor: frankfurt, in: pane))
    // A country that goes away is no reason to move.
    let wide = try #require(MapFraming.frame([sanFrancisco, kansas, dublin], in: pane))
    #expect(MapFraming.keeps(wide, ends: [kansas], anchor: sanFrancisco, in: pane))
}
