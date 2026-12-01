import Foundation

/// Decides which system notifications to post while the menu bar icon is hidden (its menu is
/// the only place these warnings show). State always tracks every change; only the posting is
/// gated by `iconHidden`, so hiding the icon later does not dump old alerts.
public struct HiddenIconAlerts: Sendable {
    public enum Alert: Equatable, Sendable {
        /// A device problem, with its text.
        case error(String)
        /// Some keys could not be diverted.
        case divertFailed
        /// The keyboard stayed disconnected.
        case disconnected
    }

    /// The keyboard must stay disconnected this long before the alert (seconds).
    public static let disconnectDelay: TimeInterval = 10
    /// Alerts stay suppressed this long after the Mac wakes (seconds).
    public static let wakeGrace: TimeInterval = 10

    private var problem: String?
    private var hasDivertFailures = false
    private var isConnected = false
    private var hasConnected = false
    private var disconnectPosted = false
    private var isQuitting = false
    private var isSleeping = false
    private var suppressedUntil = Date.distantPast

    public init() {}

    /// The current device problem (nil: none). Posts once per distinct text.
    public mutating func problemChanged(_ text: String?, iconHidden: Bool) -> [Alert] {
        defer { problem = text }
        guard let text, text != problem, iconHidden else { return [] }
        return [.error(text)]
    }

    /// Whether any key is failing to divert. Posts when it goes from none to some.
    public mutating func divertFailuresChanged(isEmpty: Bool, iconHidden: Bool) -> [Alert] {
        defer { hasDivertFailures = !isEmpty }
        guard !isEmpty, !hasDivertFailures, iconHidden else { return [] }
        return [.divertFailed]
    }

    /// Returns true when the keyboard was just lost after being connected: start the
    /// `disconnectDelay` timer. A reconnect (false) cancels it and re-arms the alert.
    public mutating func connectionChanged(_ connected: Bool) -> Bool {
        defer { isConnected = connected }
        if connected {
            hasConnected = true
            disconnectPosted = false
            return false
        }
        return isConnected
    }

    /// The `disconnectDelay` timer fired.
    public mutating func disconnectTimerFired(iconHidden: Bool, now: Date) -> [Alert] {
        guard !isConnected, hasConnected, !disconnectPosted, iconHidden,
              !isQuitting, !isSleeping, now >= suppressedUntil else { return [] }
        disconnectPosted = true
        return [.disconnected]
    }

    public mutating func quitting() { isQuitting = true }

    public mutating func willSleep() { isSleeping = true }

    /// Returns true when the keyboard is still lost and not yet reported: restart the timer,
    /// so it fires once the wake grace is over.
    public mutating func didWake(now: Date) -> Bool {
        isSleeping = false
        suppressedUntil = now.addingTimeInterval(Self.wakeGrace)
        return !isConnected && hasConnected && !disconnectPosted
    }
}
