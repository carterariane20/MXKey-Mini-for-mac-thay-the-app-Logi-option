// Battery (0x1004 / 0x1000) and backlight (0x1982) helpers on top of HIDPPDevice.
import FKeysKit

extension HIDPPDevice {
    /// Root ping: HID++ protocol version.
    public func protocolVersion() async throws -> ProtocolVersion {
        let response = try await request(featureIndex: 0, function: 1, params: [0, 0, 0x5A])
        guard let version = ProtocolVersion(params: response) else { throw HIDPPDeviceError.badResponse("ping") }
        return version
    }

    /// Every feature from FEATURE_SET (0x0001), index order.
    public func allFeatures() async throws -> [(index: UInt8, entry: FeatureSetEntry)] {
        let count = try await request(feature: HIDPPFeature.featureSet, function: 0)
        guard let total = count.first else { throw HIDPPDeviceError.badResponse("getCount") }
        var features: [(UInt8, FeatureSetEntry)] = []
        for index in 0...total {
            let response = try await request(feature: HIDPPFeature.featureSet, function: 1, params: [index])
            guard let entry = FeatureSetEntry(params: response) else { throw HIDPPDeviceError.badResponse("getFeatureID") }
            features.append((index, entry))
        }
        return features
    }

    /// Unified battery (0x1004 getStatus) if present, else BATTERY_STATUS (0x1000 getBatteryLevelStatus).
    public func battery() async throws -> (status: BatteryStatus, feature: UInt16) {
        do {
            let response = try await request(feature: HIDPPFeature.unifiedBattery, function: 1)
            guard let status = UnifiedBatteryStatus(params: response) else { throw HIDPPDeviceError.badResponse("getStatus") }
            return (status.batteryStatus, HIDPPFeature.unifiedBattery)
        } catch HIDPPDeviceError.featureNotSupported {
            let response = try await request(feature: HIDPPFeature.batteryStatus, function: 0)
            guard let status = BatteryLevelStatus(params: response) else { throw HIDPPDeviceError.badResponse("getBatteryLevelStatus") }
            return (status.batteryStatus, HIDPPFeature.batteryStatus)
        }
    }

    public func backlightConfig() async throws -> BacklightConfig {
        let response = try await request(feature: HIDPPFeature.backlight2, function: 0)
        guard let config = BacklightConfig(params: response) else { throw HIDPPDeviceError.badResponse("getBacklightConfig") }
        return config
    }

    public func backlightInfo() async throws -> BacklightInfo {
        let response = try await request(feature: HIDPPFeature.backlight2, function: 2)
        guard let info = BacklightInfo(params: response) else { throw HIDPPDeviceError.badResponse("getBacklightInfo") }
        return info
    }

    /// setBacklightConfig with `config.setRequest()` (permanent manual mode, all else as given).
    public func writeBacklightConfig(_ config: BacklightConfig) async throws {
        _ = try await request(feature: HIDPPFeature.backlight2, function: 1, params: config.setRequest())
    }
}
