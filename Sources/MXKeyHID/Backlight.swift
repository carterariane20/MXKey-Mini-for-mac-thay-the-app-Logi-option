// BACKLIGHT2 (0x1982) controller: level, on/off, power save, lit duration, level-changed events.
import MXKeyKit
import os

@MainActor
public final class Backlight {
    /// (level, number of levels) when the keyboard reports a change (event 0 of 0x1982).
    /// Verified on the MX Keys Mini: host writes (setBacklightConfig) send no event, and the
    /// hands-out timeout sends none either (getBacklightInfo keeps the configured level).
    public var onLevelChanged: ((Int, Int) -> Void)?
    /// At least 1, whatever the device reports.
    public private(set) var levelCount = 8
    public private(set) var level: Int?

    private let device: HIDPPDevice
    private let log = Logger(subsystem: "com.huytam.mxkeymini", category: "backlight")
    /// Last config read or written; every write starts from it, so a step needs one request.
    private var cached: BacklightConfig?
    /// Read-modify-write operations run one at a time (battery saving, F4/F5 repeat, Settings).
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// Level writes: one in flight, only the newest pending one is written next.
    private var levelWrites = LatestValueCoalescer<Int>()

    public init(device: HIDPPDevice) {
        self.device = device
        device.addNotificationHandler { [weak self] message in self?.handle(message) }
        device.addConnectionHandler { [weak self] _ in
            // Another app may have changed it while we were away.
            self?.cached = nil
            self?.levelWrites.reset()
        }
    }

    /// Reads the config (and refreshes the cache).
    public func config() async throws -> BacklightConfig {
        try await serialized {
            let config = try await self.device.backlightConfig()
            self.cached = config
            return config
        }
    }

    /// Reads getBacklightInfo and updates `level` / `levelCount`.
    @discardableResult
    public func info() async throws -> BacklightInfo {
        let info = try await device.backlightInfo()
        levelCount = max(1, Int(info.levelCount))
        level = Int(info.currentLevel)
        return info
    }

    /// Read-modify-write of the config (read skipped when cached); returns what was written.
    @discardableResult
    public func modify(_ change: (inout BacklightConfig) -> Void) async throws -> BacklightConfig {
        try await serialized {
            var config: BacklightConfig
            if let cached = self.cached { config = cached } else { config = try await self.device.backlightConfig() }
            change(&config)
            do {
                try await self.device.writeBacklightConfig(config)
            } catch {
                self.cached = nil
                throw error
            }
            self.cached = config
            return config
        }
    }

    /// The level being written or waiting to be written, else the last known one.
    public var targetLevel: Int? { levelWrites.latest ?? level }

    /// A level write is in flight (its optimistic level must not be overwritten by a re-read).
    public var isWritingLevel: Bool { levelWrites.inFlight != nil }

    private func clamp(_ value: Int) -> Int { min(max(value, 0), levelCount - 1) }

    /// Sets the level, clamped to 0..<levelCount. Rapid calls coalesce: while a write is in
    /// flight only the newest level waits, and a call whose level waits returns at once.
    public func setLevel(_ newLevel: Int) async throws {
        guard var value = levelWrites.submit(clamp(newLevel)) else { return }
        while true {
            do {
                let written = try await modify { $0.level = UInt8(value) }
                level = Int(written.level)
            } catch {
                levelWrites.reset()
                throw error
            }
            guard let next = levelWrites.finish() else { return }
            value = next
        }
    }

    /// The keyboard sets the level to 0 while disabled, so enabling also writes `level`
    /// (default: the level before disabling if known, else 1).
    public func setEnabled(_ on: Bool, level restoreLevel: Int? = nil) async throws {
        let previous = level
        let target = UInt8(clamp(restoreLevel ?? previous.flatMap { $0 > 0 ? $0 : nil } ?? 1))
        let written = try await modify { config in
            config.isEnabled = on
            if on, restoreLevel != nil || config.level == 0 { config.level = target }
        }
        level = Int(written.level)
    }

    public func setPowerSave(_ on: Bool) async throws {
        try await modify { $0.powerSave = on }
    }

    /// Hands-out timeout, 5 s steps, 5 s...30 min.
    public func setLitDuration(seconds: Int) async throws {
        try await modify { $0.setLitDuration(seconds: seconds) }
    }

    private func serialized<T: Sendable>(_ body: @MainActor () async throws -> T) async throws -> T {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
        defer {
            if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
        }
        return try await body()
    }

    private func handle(_ message: HIDPPMessage) {
        guard let index = device.cachedFeatureIndex(of: HIDPPFeature.backlight2),
              message.featureIndex == index, message.function == 0, message.softwareID == 0,
              let info = BacklightInfo(params: message.params) else { return }
        levelCount = max(1, Int(info.levelCount))
        level = Int(info.currentLevel)
        cached = nil
        onLevelChanged?(Int(info.currentLevel), levelCount)
    }
}
