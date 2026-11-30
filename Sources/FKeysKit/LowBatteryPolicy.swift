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

    public init(threshold: Int = 20) {
        self.threshold = threshold
    }

    public mutating func update(_ status: BatteryStatus, backlightLevel: Int) -> [Effect] {
        var effects: [Effect] = []
        let isLow = !status.isCharging && status.percent < threshold

        if hasNotified, status.isCharging || status.percent >= threshold + rearmMargin {
            hasNotified = false
        }
        if isLow, !hasNotified {
            hasNotified = true
            effects.append(.notifyLow(percent: status.percent))
        }

        let restoreAt = max(restorePercent, threshold + rearmMargin)
        if let saved = savedBacklightLevel, status.isCharging || status.percent >= restoreAt {
            savedBacklightLevel = nil
            effects.append(.restoreBacklight(level: saved))
        } else if isLow, savedBacklightLevel == nil, backlightLevel > 0 {
            // Backlight already off (by the user): nothing to save, nothing to restore later.
            savedBacklightLevel = backlightLevel
            effects.append(.backlightOff(savedLevel: backlightLevel))
        }
        return effects
    }

    /// The user set the backlight themself: battery saving no longer owns it, so nothing is restored.
    public mutating func forgetSavedBacklight() {
        savedBacklightLevel = nil
    }
}
