/// Low battery rules: one notification per discharge, and battery saving (backlight off)
/// while low, restoring the previous backlight level afterwards.
public struct LowBatteryPolicy: Sendable {
    public enum Effect: Equatable, Sendable {
        /// Show the low battery notification.
        case notifyLow(percent: Int)
        /// Turn the backlight off; `savedLevel` is restored later.
        case backlightOff(savedLevel: Int)
        /// Battery saving ended: set the backlight back to this level.
        case restoreBacklight(level: Int)
    }

    /// Low means below this percent and not charging.
    public var threshold: Int
    /// The notification re-arms at threshold + rearmMargin percent or when charging.
    public var rearmMargin = 5
    /// Battery saving ends at this percent (but never below threshold + rearmMargin) or when charging.
    public var restorePercent = 25

    public private(set) var hasNotified = false
    /// Backlight level to restore while battery saving is on.
    public private(set) var savedBacklightLevel: Int?
    /// The user set the backlight while low: battery saving leaves it alone until the battery
    /// recovers (restore level or charging).
    public private(set) var userOverride = false
    /// Whether the last update saw a low battery.
    private var wasLow = false

    /// `hasNotified` / `savedBacklightLevel` restore a state saved before the app quit, so a
    /// relaunch neither repeats the notification nor forgets a backlight it switched off.
    public init(threshold: Int = 20, hasNotified: Bool = false, savedBacklightLevel: Int? = nil,
                userOverride: Bool = false) {
        self.threshold = threshold
        self.hasNotified = hasNotified
        self.savedBacklightLevel = savedBacklightLevel
        self.userOverride = userOverride
    }

    public mutating func update(_ status: BatteryStatus, backlightLevel: Int) -> [Effect] {
        var effects: [Effect] = []
        let isLow = !status.isCharging && status.percent < threshold
        wasLow = isLow

        if hasNotified, status.isCharging || status.percent >= threshold + rearmMargin {
            hasNotified = false
        }
        if isLow, !hasNotified {
            hasNotified = true
            effects.append(.notifyLow(percent: status.percent))
        }

        let restoreAt = max(restorePercent, threshold + rearmMargin)
        if status.isCharging || status.percent >= restoreAt { userOverride = false }
        if let saved = savedBacklightLevel, status.isCharging || status.percent >= restoreAt {
            savedBacklightLevel = nil
            effects.append(.restoreBacklight(level: saved))
        } else if isLow, !userOverride, savedBacklightLevel == nil, backlightLevel > 0 {
            // Backlight already off (by the user): nothing to save, nothing to restore later.
            savedBacklightLevel = backlightLevel
            effects.append(.backlightOff(savedLevel: backlightLevel))
        }
        return effects
    }

    /// The user set the backlight themself: battery saving no longer owns it, so nothing is restored.
    /// While the battery is low (or saving was active) this also stops saving from switching it off again.
    public mutating func userChangedBacklight() {
        if wasLow || savedBacklightLevel != nil { userOverride = true }
        savedBacklightLevel = nil
    }

    /// Restoring the backlight failed: keep the level so the restore is retried.
    public mutating func restoreFailed(level: Int) {
        if savedBacklightLevel == nil { savedBacklightLevel = level }
    }

    /// Battery saving was switched off by the user: returns the level to restore now, if saving was active.
    public mutating func cancelSaving() -> Int? {
        defer { savedBacklightLevel = nil }
        return savedBacklightLevel
    }
}
