import Testing
@testable import FKeysKit

private func battery(_ percent: Int, charging: Bool = false) -> BatteryStatus {
    BatteryStatus(percent: percent, charging: charging ? .charging : .discharging)
}

@Test func notifiesOnceWhenLow() {
    var policy = LowBatteryPolicy()
    #expect(policy.update(battery(35), backlightLevel: 4) == [])
    #expect(policy.update(battery(20), backlightLevel: 4) == [])
    #expect(policy.update(battery(19), backlightLevel: 4) == [.notifyLow(percent: 19), .backlightOff(savedLevel: 4)])
    #expect(policy.update(battery(18), backlightLevel: 0) == [])
    #expect(policy.update(battery(10), backlightLevel: 0) == [])
    #expect(policy.hasNotified && policy.savedBacklightLevel == 4)
}

@Test func rearmsOnlyAtThresholdPlusFive() {
    var policy = LowBatteryPolicy()
    _ = policy.update(battery(19), backlightLevel: 2)
    // 24 % (e.g. a reading bouncing up) neither re-arms nor restores.
    #expect(policy.update(battery(24), backlightLevel: 0) == [])
    #expect(policy.update(battery(19), backlightLevel: 0) == [])
    // 25 %: re-armed and battery saving ends.
    #expect(policy.update(battery(25), backlightLevel: 0) == [.restoreBacklight(level: 2)])
    #expect(!policy.hasNotified && policy.savedBacklightLevel == nil)
    #expect(policy.update(battery(19), backlightLevel: 3) == [.notifyLow(percent: 19), .backlightOff(savedLevel: 3)])
}

@Test func chargingRearmsAndRestores() {
    var policy = LowBatteryPolicy()
    _ = policy.update(battery(15), backlightLevel: 5)
    #expect(policy.update(battery(15, charging: true), backlightLevel: 0) == [.restoreBacklight(level: 5)])
    #expect(!policy.hasNotified)
    // Charging while low is not low.
    #expect(policy.update(battery(16, charging: true), backlightLevel: 5) == [])
    // Unplugged again while still low: notify again.
    #expect(policy.update(battery(16), backlightLevel: 5) == [.notifyLow(percent: 16), .backlightOff(savedLevel: 5)])
}

@Test func fullOnPowerCountsAsCharging() {
    var policy = LowBatteryPolicy()
    #expect(policy.update(BatteryStatus(percent: 10, charging: .full), backlightLevel: 1) == [])
    #expect(policy.update(BatteryStatus(percent: 10, charging: .error), backlightLevel: 1)
            == [.notifyLow(percent: 10), .backlightOff(savedLevel: 1)])
}

@Test func customThreshold() {
    var policy = LowBatteryPolicy(threshold: 10)
    #expect(policy.update(battery(15), backlightLevel: 1) == [])
    #expect(policy.update(battery(9), backlightLevel: 1) == [.notifyLow(percent: 9), .backlightOff(savedLevel: 1)])
    // Notification re-arms at 15 %, battery saving still ends at restorePercent (25 %).
    #expect(policy.update(battery(15), backlightLevel: 0) == [])
    #expect(!policy.hasNotified && policy.savedBacklightLevel == 1)
}

@Test func backlightAlreadyOffIsLeftAlone() {
    var policy = LowBatteryPolicy(threshold: 20)
    #expect(policy.update(battery(15), backlightLevel: 0) == [.notifyLow(percent: 15)])
    #expect(policy.savedBacklightLevel == nil)
    // Charging later must not switch on a backlight the user had turned off.
    #expect(policy.update(battery(16, charging: true), backlightLevel: 0) == [])
}
