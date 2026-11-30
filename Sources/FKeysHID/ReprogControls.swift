// REPROG_CONTROLS_V4 (0x1B04): list controls, divert keys, report diverted key down/up.
import FKeysKit
import os

@MainActor
public final class ReprogControls {
    /// Called for every diverted key edge: (cid, isDown).
    public var onKey: ((UInt16, Bool) -> Void)?
    /// CIDs this object diverted and has not un-diverted; re-applied automatically after a reconnect.
    public private(set) var divertedCIDs: Set<UInt16> = []

    private let device: HIDPPDevice
    private var tracker = DivertedKeyTracker()
    private let log = Logger(subsystem: "com.huytam.fkeys", category: "reprog")

    public init(device: HIDPPDevice) {
        self.device = device
        device.addNotificationHandler { [weak self] message in self?.handle(message) }
        // Temporary diverts are lost on reconnect, wake and host switch: re-apply them.
        device.addConnectionHandler { [weak self] connected in
            guard let self else { return }
            if connected {
                Task { @MainActor in
                    do { try await self.reapplyDiverts() } catch {
                        self.log.error("re-divert failed: \(String(describing: error), privacy: .public)")
                    }
                }
            } else {
                self.releaseAll()
            }
        }
    }

    public func controlCount() async throws -> Int {
        let response = try await device.request(feature: HIDPPFeature.reprogControlsV4, function: 0)
        guard let count = response.first else { throw HIDPPDeviceError.badResponse("getCount") }
        return Int(count)
    }

    public func controlInfo(index: Int) async throws -> ControlInfo {
        let response = try await device.request(feature: HIDPPFeature.reprogControlsV4, function: 1, params: [UInt8(index)])
        guard let info = ControlInfo(params: response) else { throw HIDPPDeviceError.badResponse("getCidInfo") }
        return info
    }

    public func listControls() async throws -> [ControlInfo] {
        var controls: [ControlInfo] = []
        for index in 0..<(try await controlCount()) {
            controls.append(try await controlInfo(index: index))
        }
        return controls
    }

    public func reporting(cid: UInt16) async throws -> ControlReporting {
        let response = try await device.request(feature: HIDPPFeature.reprogControlsV4, function: 2,
                                                params: ControlReporting.getRequest(cid: cid),
                                                accept: { ControlReporting(params: $0)?.cid == cid })
        guard let reporting = ControlReporting(params: response), reporting.cid == cid else {
            throw HIDPPDeviceError.badResponse("getCidReporting \(cid)")
        }
        return reporting
    }

    /// Temporarily diverts (or restores) a key; the device drops temporary diverts on reconnect.
    /// `remap` defaults to the CID itself (not remapped), as Options+ writes it.
    public func setDivert(cid: UInt16, on: Bool, remap: UInt16? = nil) async throws {
        let response = try await device.request(feature: HIDPPFeature.reprogControlsV4, function: 3,
                                                params: ControlReporting.setDivertRequest(cid: cid, divert: on, remap: remap ?? cid),
                                                accept: { ControlReporting(params: $0)?.cid == cid })
        guard ControlReporting(params: response)?.cid == cid else { throw HIDPPDeviceError.badResponse("setCidReporting \(cid)") }
        if on { divertedCIDs.insert(cid) } else { divertedCIDs.remove(cid) }
    }

    /// Diverts again every CID diverted before a disconnect (done automatically on connect).
    /// A CID that fails is retried once after 300 ms; the others are diverted regardless.
    /// Throws the last error if any CID still failed.
    public func reapplyDiverts() async throws {
        var failed: [UInt16] = []
        var lastError: (any Error)?
        for cid in divertedCIDs.sorted() {
            do { try await setDivert(cid: cid, on: true) } catch {
                log.error("re-divert \(cid) failed: \(String(describing: error), privacy: .public)")
                failed.append(cid)
            }
        }
        if !failed.isEmpty { try await Task.sleep(for: .milliseconds(300)) }
        for cid in failed {
            do { try await setDivert(cid: cid, on: true) } catch {
                log.error("re-divert \(cid) failed again: \(String(describing: error), privacy: .public)")
                lastError = error
            }
        }
        if let lastError { throw lastError }
    }

    /// Releases keys still held (done automatically on disconnect so no key stays down).
    public func releaseAll() {
        for edge in tracker.reset() { onKey?(edge.cid, edge.isDown) }
    }

    private func handle(_ message: HIDPPMessage) {
        // Notifications only (swId 0, so byte 3 == 0x00): a fn-0 reply to a request is not a key event.
        guard let index = device.cachedFeatureIndex(of: HIDPPFeature.reprogControlsV4),
              message.featureIndex == index, message.function == 0, message.softwareID == 0 else { return }
        for edge in tracker.update(pressed: DivertedButtons.pressed(params: message.params)) {
            log.debug("cid \(edge.cid) \(edge.isDown ? "down" : "up")")
            onKey?(edge.cid, edge.isDown)
        }
    }
}
