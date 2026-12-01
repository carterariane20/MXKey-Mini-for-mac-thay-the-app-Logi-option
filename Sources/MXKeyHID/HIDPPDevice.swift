// HID++ 2.0 over IOKit HID for the MX Keys Mini (BLE vendor collection 0xFF43/0x0202).
import Foundation
import IOKit.hid
import os
import MXKeyKit

public enum HIDPPDeviceError: Error, CustomStringConvertible {
    case notConnected
    case timeout(featureIndex: UInt8, function: UInt8)
    case featureNotSupported(UInt16)
    case device(HIDPPErrorCode, featureIndex: UInt8, function: UInt8)
    case io(IOReturn, String)
    case badResponse(String)
    /// Several requests in a row timed out; requests fail fast until the keyboard answers again.
    case notResponding

    public var description: String {
        switch self {
        case .notConnected: "keyboard not connected"
        case .notResponding: "keyboard not responding"
        case let .timeout(index, function): "timeout (feature index \(index), fn \(function))"
        case let .featureNotSupported(id): "feature 0x\(hex4(id)) not supported"
        case let .device(code, index, function): "device error \(code) (feature index \(index), fn \(function))"
        case let .io(code, what): "\(what) failed: \(ioReturnString(code))"
        case let .badResponse(what): "bad response: \(what)"
        }
    }
}

/// "0xE00002E2 kIOReturnNotPermitted" style text for an IOReturn.
public func ioReturnString(_ code: IOReturn) -> String {
    let names: [IOReturn: String] = [
        kIOReturnSuccess: "kIOReturnSuccess", kIOReturnError: "kIOReturnError",
        kIOReturnNotPermitted: "kIOReturnNotPermitted", kIOReturnNotPrivileged: "kIOReturnNotPrivileged",
        kIOReturnExclusiveAccess: "kIOReturnExclusiveAccess", kIOReturnNotOpen: "kIOReturnNotOpen",
        kIOReturnNoDevice: "kIOReturnNoDevice", kIOReturnTimeout: "kIOReturnTimeout",
        kIOReturnBadArgument: "kIOReturnBadArgument", kIOReturnUnsupported: "kIOReturnUnsupported",
        kIOReturnNotResponding: "kIOReturnNotResponding", kIOReturnAborted: "kIOReturnAborted",
    ]
    let hex = String(UInt32(bitPattern: code), radix: 16, uppercase: true)
    return "0x\(hex) \(names[code] ?? "")".trimmingCharacters(in: .whitespaces)
}

/// One HID++ channel to the keyboard. Survives disconnects: IOHIDManager re-matches the device
/// when it comes back, and `onConnect` fires again. Call `start()` once; IOKit callbacks run on
/// the main run loop.
@MainActor
public final class HIDPPDevice {
    public var onConnect: (() -> Void)?
    public var onDisconnect: (() -> Void)?
    /// Last IOHIDDeviceOpen result that was not success (e.g. kIOReturnNotPermitted without Input
    /// Monitoring, kIOReturnExclusiveAccess when another app seized the device); nil after a successful open.
    public private(set) var lastOpenError: IOReturn? {
        didSet { if lastOpenError != oldValue { onOpenErrorChanged?(lastOpenError) } }
    }
    public var onOpenErrorChanged: ((IOReturn?) -> Void)?
    public private(set) var isConnected = false
    /// False after `unresponsiveAfter` requests in a row timed out; back to true on any report
    /// from the keyboard, a new match or `resetResponsiveness()`.
    public private(set) var isResponsive = true {
        didSet { if isResponsive != oldValue { onResponsivenessChanged?(isResponsive) } }
    }
    public var onResponsivenessChanged: ((Bool) -> Void)?
    public var unresponsiveAfter = 3
    private var consecutiveTimeouts = 0
    public let softwareID: UInt8
    /// Per attempt. BLE sometimes drops a reply (seen ~once per 100 requests), so requests are retried.
    public var requestTimeout: Duration = .milliseconds(700)
    public var requestAttempts = 4

    private let log = Logger(subsystem: "com.huytam.mxkeymini", category: "hidpp")
    private let manager: IOHIDManager
    private var device: IOHIDDevice?
    /// Input report buffer of the open device; freed on close (and with this object).
    private var reportBuffer: ReportBuffer?
    private var featureIndexes: [UInt16: UInt8] = [:]
    private var notificationHandlers: [(HIDPPMessage) -> Void] = []
    private var connectionHandlers: [(Bool) -> Void] = []
    private var started = false

    private struct Pending {
        var token: Int
        var featureIndex: UInt8
        var function: UInt8
        var accept: (([UInt8]) -> Bool)?
        var continuation: CheckedContinuation<[UInt8], any Error>
        var timeoutTask: Task<Void, Never>?
    }
    private var pending: Pending?
    private var nextToken = 0
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// `softwareID` (1...15) must differ per process talking to the keyboard:
    /// `HIDPP.appSoftwareID` for the app, `HIDPP.probeSoftwareID` for mxkey-probe.
    public init(softwareID: UInt8, vendorID: Int = MXKeysMini.vendorID, productID: Int = MXKeysMini.productID) {
        precondition((1...15).contains(softwareID), "software ID must be 1...15")
        self.softwareID = softwareID
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Int] = [
            kIOHIDVendorIDKey: vendorID,
            kIOHIDProductIDKey: productID,
            kIOHIDDeviceUsagePageKey: HIDPP.usagePage,
            kIOHIDDeviceUsageKey: HIDPP.usage,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
    }

    /// Starts watching for the keyboard. Matching runs once the main run loop spins.
    public func start() {
        guard !started else { return }
        started = true
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            let me = Unmanaged<HIDPPDevice>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { me.matched(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            let me = Unmanaged<HIDPPDevice>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { me.removed(device) }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        // Opening the manager would open every matched device; devices are opened one by one instead.
    }

    /// Stops watching and closes the device. Required before releasing this object.
    public func stop() {
        guard started else { return }
        started = false
        if let device { close(device) }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
    }

    /// Called with true after connect (after `onConnect`) and false after disconnect, e.g. to re-divert keys.
    public func addConnectionHandler(_ handler: @escaping (Bool) -> Void) {
        connectionHandlers.append(handler)
    }

    /// Input Monitoring (kIOHIDRequestTypeListenEvent) state, to explain an IOHIDDeviceOpen failure.
    public static func inputMonitoringAccess() -> String {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: "granted"
        case kIOHIDAccessTypeDenied: "denied"
        default: "unknown (not asked yet)"
        }
    }

    /// Receives every unsolicited report (software ID 0), e.g. diverted key events.
    public func addNotificationHandler(_ handler: @escaping (HIDPPMessage) -> Void) {
        notificationHandlers.append(handler)
    }

    // MARK: Requests

    /// Sends `function` of `feature` (looked up and cached) and returns the response params.
    /// `accept` rejects a reply meant for another request (e.g. a different CID); the request keeps waiting.
    public func request(feature: UInt16, function: UInt8, params: [UInt8] = [],
                        accept: (([UInt8]) -> Bool)? = nil) async throws -> [UInt8] {
        let index = try await featureIndex(of: feature)
        do {
            return try await request(featureIndex: index, function: function, params: params, accept: accept)
        } catch HIDPPDeviceError.device(let code, _, _) where code == .invalidFeatureIndex {
            // Cached index is stale (e.g. other firmware): look it up again once.
            featureIndexes[feature] = nil
            let fresh = try await featureIndex(of: feature)
            return try await request(featureIndex: fresh, function: function, params: params, accept: accept)
        }
    }

    /// Feature index from the root feature. Kept across reconnects (fixed per firmware) so
    /// events are recognised from the first report; dropped on an invalidFeatureIndex error.
    public func featureIndex(of feature: UInt16) async throws -> UInt8 {
        if feature == HIDPPFeature.root { return 0 }
        if let index = featureIndexes[feature] { return index }
        let response = try await request(featureIndex: 0, function: 0, params: FeatureLookup.request(feature: feature),
                                         accept: { FeatureLookup(params: $0) != nil })
        guard let lookup = FeatureLookup(params: response) else { throw HIDPPDeviceError.badResponse("getFeature") }
        guard lookup.index != 0 else { throw HIDPPDeviceError.featureNotSupported(feature) }
        featureIndexes[feature] = lookup.index
        return lookup.index
    }

    /// Cached feature index without asking the device.
    public func cachedFeatureIndex(of feature: UInt16) -> UInt8? { featureIndexes[feature] }

    /// Raw request by feature index. Requests are sent one at a time; timeouts are retried.
    /// After a timeout, replies to the earlier attempts may still arrive; the channel is kept
    /// quiet for one timeout so such a late reply cannot be taken as the answer to the next request.
    public func request(featureIndex: UInt8, function: UInt8, params: [UInt8] = [],
                        accept: (([UInt8]) -> Bool)? = nil) async throws -> [UInt8] {
        guard isResponsive else { throw HIDPPDeviceError.notResponding }
        await acquire()
        defer { release() }
        guard isResponsive else { throw HIDPPDeviceError.notResponding }
        var attempt = 1
        while true {
            do {
                let response = try await send(featureIndex: featureIndex, function: function, params: params, accept: accept)
                consecutiveTimeouts = 0
                if attempt > 1 { await drainLateReplies() }
                return response
            } catch HIDPPDeviceError.timeout {
                guard attempt < requestAttempts else {
                    await drainLateReplies()
                    consecutiveTimeouts += 1
                    if consecutiveTimeouts >= unresponsiveAfter, isResponsive {
                        log.error("\(self.consecutiveTimeouts) requests in a row timed out: keyboard not responding")
                        isResponsive = false
                    }
                    throw HIDPPDeviceError.timeout(featureIndex: featureIndex, function: function)
                }
                log.info("timeout feature index \(featureIndex) fn \(function), retry \(attempt)")
                attempt += 1
                do {
                    try await Task.sleep(for: .milliseconds(120))
                } catch {
                    // Cancelled: the late reply must still be drained before the next request.
                    await drainLateReplies()
                    throw error
                }
            }
        }
    }

    /// Lets requests through again after `isResponsive` went false (e.g. on wake).
    public func resetResponsiveness() {
        consecutiveTimeouts = 0
        isResponsive = true
    }

    /// With no request pending every reply is dropped, so waiting discards late replies.
    /// Sleeps in an unstructured task: a cancelled caller would otherwise skip the quiet period.
    private func drainLateReplies() async {
        let timeout = requestTimeout
        await Task { try? await Task.sleep(for: timeout) }.value
    }

    private func send(featureIndex: UInt8, function: UInt8, params: [UInt8],
                      accept: (([UInt8]) -> Bool)?) async throws -> [UInt8] {
        guard let device else { throw HIDPPDeviceError.notConnected }
        let message = HIDPPMessage(featureIndex: featureIndex, function: function, softwareID: softwareID, params: params)
        let bytes = message.encoded()
        return try await withCheckedThrowingContinuation { continuation in
            nextToken += 1
            let token = nextToken
            pending = Pending(token: token, featureIndex: featureIndex, function: function, accept: accept,
                              continuation: continuation, timeoutTask: nil)
            // Synchronous; replies are delivered on this run loop, so none can arrive before it returns.
            let result = bytes.withUnsafeBufferPointer { buffer in
                IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(bytes[0]), buffer.baseAddress!, buffer.count)
            }
            guard result == kIOReturnSuccess else {
                finish(token: token, .failure(HIDPPDeviceError.io(result, "IOHIDDeviceSetReport")))
                return
            }
            // The timeout starts once the report is out: a slow SetReport on a weak link is not a lost reply.
            let timeout = requestTimeout
            pending?.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.finish(token: token, .failure(HIDPPDeviceError.timeout(featureIndex: featureIndex, function: function)))
            }
        }
    }

    private func finish(token: Int, _ result: Result<[UInt8], any Error>) {
        guard let pending, pending.token == token else { return }
        self.pending = nil
        pending.timeoutTask?.cancel()
        pending.continuation.resume(with: result)
    }

    private func acquire() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    // MARK: IOKit

    /// When no device is open: tries every currently matching device (an earlier open may have
    /// failed for lack of Input Monitoring or because another app had exclusive access, or a
    /// new device ref matched before the old one was removed). Cheap; call on wake / app activation.
    public func retryOpen(excluding gone: IOHIDDevice? = nil) {
        guard started, device == nil,
              let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return }
        for candidate in devices where gone.map({ !CFEqual($0, candidate) }) ?? true {
            matched(candidate)
            if device != nil { return }
        }
    }

    private func matched(_ device: IOHIDDevice) {
        guard self.device == nil else { return }
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            lastOpenError = result
            log.error("IOHIDDeviceOpen failed: \(ioReturnString(result), privacy: .public), Input Monitoring \(Self.inputMonitoringAccess(), privacy: .public)")
            return
        }
        lastOpenError = nil
        self.device = device
        resetResponsiveness()
        let buffer = ReportBuffer()
        reportBuffer = buffer
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer.pointer, ReportBuffer.size, { context, result, _, _, _, report, length in
            guard let context, result == kIOReturnSuccess else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            let me = Unmanaged<HIDPPDevice>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { me.received(bytes) }
        }, context)
        log.info("HID++ device connected")
        // A freshly (re)connected keyboard needs a moment before it answers.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, let current = self.device, CFEqual(current, device) else { return }
            self.isConnected = true
            self.onConnect?()
            for handler in self.connectionHandlers { handler(true) }
        }
    }

    private func removed(_ device: IOHIDDevice) {
        guard let current = self.device, CFEqual(current, device) else { return }
        close(current)
        log.info("HID++ device disconnected")
        onDisconnect?()
        for handler in connectionHandlers { handler(false) }
        // Another matching ref (e.g. the same keyboard re-matched first) may already be there.
        // Not the removed one: opening it fails (kIOReturnBadArgument) and would show as an error.
        retryOpen(excluding: device)
    }

    private func close(_ device: IOHIDDevice) {
        if let reportBuffer {
            IOHIDDeviceRegisterInputReportCallback(device, reportBuffer.pointer, ReportBuffer.size, nil, nil)
        }
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        reportBuffer = nil
        self.device = nil
        isConnected = false
        if let pending { finish(token: pending.token, .failure(HIDPPDeviceError.notConnected)) }
    }

    private func received(_ bytes: [UInt8]) {
        guard let message = HIDPPMessage(bytes: bytes) else { return }
        if !isResponsive { resetResponsiveness() }
        if let pending, message.answers(featureIndex: pending.featureIndex, function: pending.function, softwareID: softwareID) {
            if let error = message.error {
                finish(token: pending.token, .failure(HIDPPDeviceError.device(error.code, featureIndex: error.featureIndex, function: error.function)))
            } else if pending.accept?(message.params) ?? true {
                finish(token: pending.token, .success(message.params))
            } else {
                log.debug("ignored reply for another request: \(message.description, privacy: .public)")
            }
            return
        }
        if message.isNotification {
            for handler in notificationHandlers { handler(message) }
        }
    }
}

/// 64-byte input report buffer handed to IOKit, freed when released.
private final class ReportBuffer {
    static let size = 64
    let pointer = UnsafeMutablePointer<UInt8>.allocate(capacity: ReportBuffer.size)
    deinit { pointer.deallocate() }
}
