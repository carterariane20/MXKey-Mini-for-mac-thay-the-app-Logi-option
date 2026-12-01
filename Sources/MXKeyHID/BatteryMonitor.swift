// Battery percent and charging state: read on connect, battery events, and a 10-minute poll.
import MXKeyKit
import os

@MainActor
public final class BatteryMonitor {
    /// Called when the status differs from the last one reported.
    public var onBatteryChanged: ((BatteryStatus) -> Void)?
    public private(set) var status: BatteryStatus?
    public var pollInterval: Duration = .seconds(600)
    /// false: the owner calls `refresh()` itself after connecting (to order it after other requests).
    public var refreshesOnConnect = true

    private let device: HIDPPDevice
    private var pollTask: Task<Void, Never>?
    private let log = Logger(subsystem: "com.huytam.mxkeymini", category: "battery")

    public init(device: HIDPPDevice) {
        self.device = device
        device.addNotificationHandler { [weak self] message in self?.handle(message) }
        device.addConnectionHandler { [weak self] connected in
            // Unknown while away, so the first reading after a reconnect is reported even if unchanged.
            if !connected { self?.status = nil }
            guard connected, let self, self.refreshesOnConnect else { return }
            Task { @MainActor in await self.refresh() }
        }
    }

    /// Starts the poll (also reads now when connected).
    public func start() {
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let interval = await self?.poll() else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func poll() async -> Duration {
        if device.isConnected { await refresh() }
        return pollInterval
    }

    public func refresh() async {
        do { publish(try await device.battery().status) } catch {
            log.error("battery read failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func handle(_ message: HIDPPMessage) {
        guard message.function == 0, message.softwareID == 0 else { return }
        if message.featureIndex == device.cachedFeatureIndex(of: HIDPPFeature.unifiedBattery),
           let status = UnifiedBatteryStatus(params: message.params) {
            publish(status.batteryStatus)
        } else if message.featureIndex == device.cachedFeatureIndex(of: HIDPPFeature.batteryStatus),
                  let status = BatteryLevelStatus(params: message.params) {
            publish(status.batteryStatus)
        }
    }

    private func publish(_ new: BatteryStatus) {
        guard new != status else { return }
        status = new
        onBatteryChanged?(new)
    }
}
