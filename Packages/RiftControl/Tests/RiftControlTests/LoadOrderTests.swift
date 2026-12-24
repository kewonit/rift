import Testing
@testable import RiftControl

@Test func anEarlierLoadNeverReplacesALaterOne() {
    var order = LoadOrder()
    let first = order.start(), second = order.start()
    let showsSecond = order.finish(second), showsFirst = order.finish(first)
    #expect(showsSecond && !showsFirst)
    // A later load that fails doesn't stop an earlier one.
    let third = order.start()
    _ = order.start()
    let showsThird = order.finish(third)
    #expect(showsThird)
}

@Test func droppedLoadsAreIgnoredAndNewOnesAreNot() {
    var order = LoadOrder()
    let old = order.start()
    order.dropAll()
    let showsOld = order.finish(old)
    #expect(!showsOld)
    let new = order.start()
    let showsNew = order.finish(new)
    #expect(showsNew)
}
