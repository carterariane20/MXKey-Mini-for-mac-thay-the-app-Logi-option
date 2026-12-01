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

@Test func highThresholdDoesNotFlap() {
    // Threshold 40: saving must not end at the fixed 25 % (below the threshold) nor at 40 %.
    var policy = LowBatteryPolicy(threshold: 40)
    #expect(policy.update(battery(39), backlightLevel: 3) == [.notifyLow(percent: 39), .backlightOff(savedLevel: 3)])
    #expect(policy.update(battery(40), backlightLevel: 0) == [])
    #expect(policy.update(battery(39), backlightLevel: 0) == [])
    #expect(policy.update(battery(44), backlightLevel: 0) == [])
    #expect(policy.savedBacklightLevel == 3)
    #expect(policy.update(battery(45), backlightLevel: 0) == [.restoreBacklight(level: 3)])
}

@Test func thresholdThirtyRestoresAtThirtyFive() {
    var policy = LowBatteryPolicy(threshold: 30)
    _ = policy.update(battery(29), backlightLevel: 2)
    #expect(policy.update(battery(30), backlightLevel: 0) == [])
    #expect(policy.update(battery(34), backlightLevel: 0) == [])
    #expect(policy.update(battery(35), backlightLevel: 0) == [.restoreBacklight(level: 2)])
}

@Test func userChangeForgetsSavedBacklight() {
    var policy = LowBatteryPolicy(threshold: 20)
    _ = policy.update(battery(15), backlightLevel: 4)
    policy.userChangedBacklight()
    // Charging later leaves the backlight as the user set it.
    #expect(policy.update(battery(16, charging: true), backlightLevel: 0) == [])
}

@Test func cancelSavingReturnsLevelOnce() {
    var policy = LowBatteryPolicy(threshold: 20)
    #expect(policy.cancelSaving() == nil)
    _ = policy.update(battery(15), backlightLevel: 4)
    #expect(policy.cancelSaving() == 4)
    #expect(policy.cancelSaving() == nil)
    #expect(policy.update(battery(16, charging: true), backlightLevel: 0) == [])
}

@Test func restoredStateSurvivesRelaunch() {
    // Saved before quitting: notified, backlight 3 switched off.
    var policy = LowBatteryPolicy(threshold: 20, hasNotified: true, savedBacklightLevel: 3)
    #expect(policy.update(battery(15), backlightLevel: 0) == [])
    #expect(policy.update(battery(15, charging: true), backlightLevel: 0) == [.restoreBacklight(level: 3)])
}

@Test func userOverrideStopsBacklightOff() {
    var policy = LowBatteryPolicy()
    #expect(policy.update(battery(15), backlightLevel: 4) == [.notifyLow(percent: 15), .backlightOff(savedLevel: 4)])
    policy.userChangedBacklight()
    #expect(policy.userOverride && policy.savedBacklightLevel == nil)
    #expect(policy.update(battery(14), backlightLevel: 4) == [])
}

@Test func chargingClearsUserOverride() {
    var policy = LowBatteryPolicy()
    _ = policy.update(battery(15), backlightLevel: 4)
    policy.userChangedBacklight()
    #expect(policy.update(battery(16, charging: true), backlightLevel: 4) == [])
    #expect(!policy.userOverride)
    #expect(policy.update(battery(15), backlightLevel: 4) == [.notifyLow(percent: 15), .backlightOff(savedLevel: 4)])
}

@Test func userTurnsBacklightOnWhileLow() {
    var policy = LowBatteryPolicy()
    // Backlight was already off (by the user) when the battery got low.
    #expect(policy.update(battery(15), backlightLevel: 0) == [.notifyLow(percent: 15)])
    policy.userChangedBacklight()
    #expect(policy.update(battery(15), backlightLevel: 3) == [])
}

@Test func userChangeWhileNotLowIsNotAnOverride() {
    var policy = LowBatteryPolicy()
    _ = policy.update(battery(50), backlightLevel: 3)
    policy.userChangedBacklight()
    #expect(!policy.userOverride)
    #expect(policy.update(battery(15), backlightLevel: 3) == [.notifyLow(percent: 15), .backlightOff(savedLevel: 3)])
}

@Test func restoreFailedKeepsLevelForRetry() {
    var policy = LowBatteryPolicy()
    _ = policy.update(battery(15), backlightLevel: 4)
    #expect(policy.update(battery(30), backlightLevel: 0) == [.restoreBacklight(level: 4)])
    #expect(policy.savedBacklightLevel == nil)
    policy.restoreFailed(level: 4)
    #expect(policy.savedBacklightLevel == 4)
    #expect(policy.update(battery(30), backlightLevel: 0) == [.restoreBacklight(level: 4)])
    // A level saved meanwhile is not overwritten.
    policy.restoreFailed(level: 4)
    policy.restoreFailed(level: 2)
    #expect(policy.savedBacklightLevel == 4)
}
