import Testing
@testable import MXKeyKit

private func reading(_ percent: Int, _ charging: BatteryStatus.Charging = .charging) -> BatteryStatus {
    BatteryStatus(percent: percent, charging: charging)
}

@Test func isFullOnlyForFullStatus() {
    #expect(reading(100, .full).isFull)
    #expect(!reading(99, .nearlyFull).isFull)
    #expect(!reading(50).isFull)
    #expect(!reading(50, .discharging).isFull)
}

@Test func firstReadingIsBaseline() {
    var alerts = ChargeAlerts()
    #expect(alerts.update(reading(50)) == [])
    // Still charging: nothing new.
    #expect(alerts.update(reading(60)) == [])
}

@Test func startedFiresOnPlugIn() {
    var alerts = ChargeAlerts()
    #expect(alerts.update(reading(50, .discharging)) == [])
    #expect(alerts.update(reading(50)) == [.started(percent: 50)])
    #expect(alerts.update(reading(51)) == [])
}

@Test func reached80FiresOnceOnCrossing() {
    var alerts = ChargeAlerts()
    _ = alerts.update(reading(70, .discharging))
    _ = alerts.update(reading(70))
    #expect(alerts.update(reading(79)) == [])
    #expect(alerts.update(reading(80)) == [.reached80])
    #expect(alerts.update(reading(81)) == [])
    // Dipping below and crossing again in the same session does not repeat.
    #expect(alerts.update(reading(79)) == [])
    #expect(alerts.update(reading(80)) == [])
}

@Test func reached80SkippedWhenFirstChargingReadingIsAbove() {
    var alerts = ChargeAlerts()
    _ = alerts.update(reading(90, .discharging))
    #expect(alerts.update(reading(90)) == [.started(percent: 90)])
    #expect(alerts.update(reading(95)) == [])
}

@Test func baselineAbove80DoesNotFire80() {
    var alerts = ChargeAlerts()
    #expect(alerts.update(reading(85)) == [])
    #expect(alerts.update(reading(90)) == [])
}

@Test func baselineBelow80StillFires80() {
    var alerts = ChargeAlerts()
    #expect(alerts.update(reading(75)) == [])
    #expect(alerts.update(reading(80)) == [.reached80])
}

@Test func fullFiresOnceThenNoReached80() {
    var alerts = ChargeAlerts()
    _ = alerts.update(reading(60, .discharging))
    _ = alerts.update(reading(60))
    #expect(alerts.update(reading(100, .full)) == [.full])
    #expect(alerts.update(reading(100, .full)) == [])
    // Slipping back to charging and reaching 80 again after full: nothing.
    #expect(alerts.update(reading(79)) == [])
    #expect(alerts.update(reading(80)) == [])
}

@Test func nearlyFullThenFull() {
    var alerts = ChargeAlerts()
    _ = alerts.update(reading(70))
    #expect(alerts.update(reading(98, .nearlyFull)) == [.reached80])
    #expect(alerts.update(reading(100, .full)) == [.full])
}

@Test func baselineFullDoesNotFire() {
    var alerts = ChargeAlerts()
    #expect(alerts.update(reading(100, .full)) == [])
    #expect(alerts.update(reading(100, .full)) == [])
}

@Test func rearmsWhenChargingStops() {
    var alerts = ChargeAlerts()
    _ = alerts.update(reading(70, .discharging))
    _ = alerts.update(reading(70))
    _ = alerts.update(reading(80))
    _ = alerts.update(reading(100, .full))
    #expect(alerts.update(reading(99, .discharging)) == [])
    #expect(alerts.update(reading(99)) == [.started(percent: 99)])
    #expect(alerts.update(reading(100, .full)) == [.full])
}

@Test func resetMakesNextReadingABaseline() {
    var alerts = ChargeAlerts()
    _ = alerts.update(reading(50, .discharging))
    alerts.reset()
    // Reconnected while charging: no "started".
    #expect(alerts.update(reading(50)) == [])
    #expect(alerts.update(reading(80)) == [.reached80])
    alerts.reset()
    // Reconnected at full: no "full".
    #expect(alerts.update(reading(100, .full)) == [])
}

@Test func chargingErrorCountsAsStopped() {
    var alerts = ChargeAlerts()
    _ = alerts.update(reading(50))
    #expect(alerts.update(reading(50, .error)) == [])
    #expect(alerts.update(reading(50)) == [.started(percent: 50)])
}

@Test func pluggedInAlreadyFullPostsOnlyFull() {
    var alerts = ChargeAlerts()
    #expect(alerts.update(reading(100, .discharging)) == [])
    #expect(alerts.update(reading(100, .full)) == [.full])
}
