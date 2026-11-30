// BACKLIGHT2 (0x1982) controller: level, on/off, power save, lit duration, level-changed events.
import FKeysKit
import os

@MainActor
public final class Backlight {
    /// (level, number of levels) when the keyboard reports a change (event 0 of 0x1982),
    /// e.g. from its own backlight keys or from a setBacklightConfig.
    public var onLevelChanged: ((Int, Int) -> Void)?
    public private(set) var levelCount = 8
    public private(set) var level: Int?

    private let device: HIDPPDevice
    private let log = Logger(subsystem: "com.huytam.fkeys", category: "backlight")

    public init(device: HIDPPDevice) {
        self.device = device
        device.addNotificationHandler { [weak self] message in self?.handle(message) }
        // The feature index must be cached for events to be recognised.
        device.addConnectionHandler { [weak self] connected in
            guard connected, let self else { return }
            Task { @MainActor in
                do { _ = try await self.info() } catch {
                    self.log.error("backlight info failed: \(String(describing: error), privacy: .public)")
                }
            }
        }
    }

    public func config() async throws -> BacklightConfig {
        try await device.backlightConfig()
    }

    /// Reads getBacklightInfo and updates `level` / `levelCount`.
    @discardableResult
    public func info() async throws -> BacklightInfo {
        let info = try await device.backlightInfo()
        levelCount = Int(info.levelCount)
        level = Int(info.currentLevel)
        return info
    }

    /// Read-modify-write of the config; returns what was written.
    @discardableResult
    public func modify(_ change: (inout BacklightConfig) -> Void) async throws -> BacklightConfig {
        var config = try await device.backlightConfig()
        change(&config)
        try await device.writeBacklightConfig(config)
        return config
    }

    /// Sets the level, clamped to 0..<levelCount.
    public func setLevel(_ newLevel: Int) async throws {
        let clamped = UInt8(min(max(newLevel, 0), levelCount - 1))
        try await modify { $0.level = clamped }
        level = Int(clamped)
    }

    /// Moves the level by `delta`, clamped; returns the new level.
    @discardableResult
    public func step(_ delta: Int) async throws -> Int {
        let current = try await config()
        let target = min(max(Int(current.level) + delta, 0), levelCount - 1)
        if target != Int(current.level) { try await setLevel(target) }
        return target
    }

    /// The keyboard sets the level to 0 while disabled, so enabling also writes `level`
    /// (default: the level before disabling if known, else 1).
    public func setEnabled(_ on: Bool, level restoreLevel: Int? = nil) async throws {
        let previous = level
        let target = UInt8(min(max(restoreLevel ?? previous.flatMap { $0 > 0 ? $0 : nil } ?? 1, 0), levelCount - 1))
        let written = try await modify { config in
            config.isEnabled = on
            if on, restoreLevel != nil || config.level == 0 { config.level = target }
        }
        level = Int(written.level)
    }

    public func setPowerSave(_ on: Bool) async throws {
        try await modify { $0.powerSave = on }
    }

    /// Hands out / hands in / powered timeouts, 5 s steps, 5 s...30 min.
    public func setLitDuration(seconds: Int) async throws {
        try await modify { $0.setLitDuration(seconds: seconds) }
    }

    private func handle(_ message: HIDPPMessage) {
        guard let index = device.cachedFeatureIndex(of: HIDPPFeature.backlight2),
              message.featureIndex == index, message.function == 0, message.softwareID == 0,
              let info = BacklightInfo(params: message.params) else { return }
        levelCount = Int(info.levelCount)
        level = Int(info.currentLevel)
        onLevelChanged?(Int(info.currentLevel), Int(info.levelCount))
    }
}
