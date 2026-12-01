/// Charging notifications: started, reached 80 %, fully charged. Each fires once per charging
/// session and re-arms when charging stops. The first reading after launch or `reset()` (a
/// reconnect) is only a baseline: it never fires anything.
public struct ChargeAlerts: Sendable {
    public enum Alert: Equatable, Sendable {
        case started(percent: Int)
        case reached80
        case full
    }

    public static let reachedPercent = 80

    /// The previous reading; nil until the first one after launch / reset.
    private var last: BatteryStatus?
    private var firedStarted = false
    private var fired80 = false
    private var firedFull = false

    public init() {}

    /// Forget the previous reading (keyboard disconnected): the next one is a baseline again.
    public mutating func reset() { self = ChargeAlerts() }

    public mutating func update(_ status: BatteryStatus) -> [Alert] {
        defer { last = status }
        guard status.isCharging else {
            firedStarted = false
            fired80 = false
            firedFull = false
            return []
        }
        let reached = status.percent >= Self.reachedPercent
        guard let last else {
            // Baseline while already charging: whatever is already true does not fire later.
            firedStarted = true
            fired80 = reached
            firedFull = status.isFull
            return []
        }
        var alerts: [Alert] = []
        if !last.isCharging {
            // A new session. Already past 80 % on its first reading: no 80 % alert.
            firedStarted = true
            fired80 = reached
            // Plugged in while already full: the full alert alone says it.
            if !status.isFull { alerts.append(.started(percent: status.percent)) }
        }
        if status.isFull, !firedFull {
            firedFull = true
            alerts.append(.full)
        }
        // Not after the full alert: it already says more.
        if reached, !fired80, !firedFull {
            alerts.append(.reached80)
        }
        if reached { fired80 = true }
        return alerts
    }
}
