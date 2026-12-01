import Foundation
import Testing
@testable import MXKeyKit

private let t0 = Date(timeIntervalSince1970: 1_000_000)

// `#expect` cannot call mutating members directly.
private func lostAfter(_ alerts: inout HiddenIconAlerts) -> Bool { alerts.connectionChanged(false) }
private func reconnect(_ alerts: inout HiddenIconAlerts) -> Bool { alerts.connectionChanged(true) }
private func wake(_ alerts: inout HiddenIconAlerts, _ now: Date) -> Bool { alerts.didWake(now: now) }

@Test func iconShownPostsNothing() {
    var alerts = HiddenIconAlerts()
    let r1 = alerts.problemChanged("lỗi", iconHidden: false)
    #expect(r1 == [])
    let r2 = alerts.divertFailuresChanged(isEmpty: false, iconHidden: false)
    #expect(r2 == [])
    _ = alerts.connectionChanged(true)
    #expect(lostAfter(&alerts))
    let r3 = alerts.disconnectTimerFired(iconHidden: false, now: t0)
    #expect(r3 == [])
}

@Test func errorPostsOnceAndRearms() {
    var alerts = HiddenIconAlerts()
    let r1 = alerts.problemChanged("A", iconHidden: true)
    #expect(r1 == [.error("A")])
    let r2 = alerts.problemChanged("A", iconHidden: true)
    #expect(r2 == [])
    let r3 = alerts.problemChanged("B", iconHidden: true)
    #expect(r3 == [.error("B")])
    let r4 = alerts.problemChanged(nil, iconHidden: true)
    #expect(r4 == [])
    let r5 = alerts.problemChanged("B", iconHidden: true)
    #expect(r5 == [.error("B")])
}

@Test func divertFailuresPostOnlyOnEmptyToNonEmpty() {
    var alerts = HiddenIconAlerts()
    let r1 = alerts.divertFailuresChanged(isEmpty: false, iconHidden: true)
    #expect(r1 == [.divertFailed])
    let r2 = alerts.divertFailuresChanged(isEmpty: false, iconHidden: true)
    #expect(r2 == [])
    let r3 = alerts.divertFailuresChanged(isEmpty: true, iconHidden: true)
    #expect(r3 == [])
    let r4 = alerts.divertFailuresChanged(isEmpty: false, iconHidden: true)
    #expect(r4 == [.divertFailed])
}

@Test func hidingLaterDoesNotDumpOldAlerts() {
    var alerts = HiddenIconAlerts()
    let r1 = alerts.problemChanged("A", iconHidden: false)
    #expect(r1 == [])
    let r2 = alerts.divertFailuresChanged(isEmpty: false, iconHidden: false)
    #expect(r2 == [])
    // Icon hidden now: the same state repeats, nothing new.
    let r3 = alerts.problemChanged("A", iconHidden: true)
    #expect(r3 == [])
    let r4 = alerts.divertFailuresChanged(isEmpty: false, iconHidden: true)
    #expect(r4 == [])
    let r5 = alerts.problemChanged("B", iconHidden: true)
    #expect(r5 == [.error("B")])
}

@Test func neverConnectedNeverNotifiesDisconnect() {
    var alerts = HiddenIconAlerts()
    #expect(!lostAfter(&alerts))
    let r1 = alerts.disconnectTimerFired(iconHidden: true, now: t0)
    #expect(r1 == [])
}

@Test func disconnectPostsOnceAfterTimer() {
    var alerts = HiddenIconAlerts()
    _ = alerts.connectionChanged(true)
    #expect(lostAfter(&alerts))
    let r1 = alerts.disconnectTimerFired(iconHidden: true, now: t0)
    #expect(r1 == [.disconnected])
    let r2 = alerts.disconnectTimerFired(iconHidden: true, now: t0)
    #expect(r2 == [])
    // Reconnect re-arms; a second loss notifies again.
    #expect(!reconnect(&alerts))
    #expect(lostAfter(&alerts))
    let r3 = alerts.disconnectTimerFired(iconHidden: true, now: t0)
    #expect(r3 == [.disconnected])
}

@Test func reconnectBeforeTimerPostsNothing() {
    var alerts = HiddenIconAlerts()
    _ = alerts.connectionChanged(true)
    _ = alerts.connectionChanged(false)
    _ = alerts.connectionChanged(true)
    let r1 = alerts.disconnectTimerFired(iconHidden: true, now: t0)
    #expect(r1 == [])
}

@Test func quittingSuppressesDisconnect() {
    var alerts = HiddenIconAlerts()
    _ = alerts.connectionChanged(true)
    _ = alerts.connectionChanged(false)
    alerts.quitting()
    let r1 = alerts.disconnectTimerFired(iconHidden: true, now: t0)
    #expect(r1 == [])
}

@Test func sleepAndWakeGraceSuppressDisconnect() {
    var alerts = HiddenIconAlerts()
    _ = alerts.connectionChanged(true)
    alerts.willSleep()
    _ = alerts.connectionChanged(false)
    let r1 = alerts.disconnectTimerFired(iconHidden: true, now: t0)
    #expect(r1 == [])
    // Woke, still lost: timer restarts; it must not fire inside the grace.
    #expect(wake(&alerts, t0))
    let r2 = alerts.disconnectTimerFired(iconHidden: true, now: t0.addingTimeInterval(9))
    #expect(r2 == [])
    let r3 = alerts.disconnectTimerFired(iconHidden: true, now: t0.addingTimeInterval(10))
    #expect(r3 == [.disconnected])
}

@Test func wakeWithKeyboardBackNeedsNoTimer() {
    var alerts = HiddenIconAlerts()
    _ = alerts.connectionChanged(true)
    alerts.willSleep()
    _ = alerts.connectionChanged(false)
    _ = alerts.connectionChanged(true)
    #expect(!wake(&alerts, t0))
}
