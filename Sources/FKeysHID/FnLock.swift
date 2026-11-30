// K375S_FN_INVERSION (0x40A3): whether the top row sends media keys or F1...F12 by default.
import FKeysKit

@MainActor
public final class FnLock {
    private let device: HIDPPDevice

    public init(device: HIDPPDevice) {
        self.device = device
    }

    public func read() async throws -> FnInversionState {
        let response = try await device.request(feature: HIDPPFeature.fnInversionK375s, function: 0,
                                                params: FnInversionState.readRequest)
        guard let state = FnInversionState(params: response) else { throw HIDPPDeviceError.badResponse("getFnInversion") }
        return state
    }

    /// true: top row = media/special keys, Fn + key = F1...F12.
    public func setInverted(_ inverted: Bool) async throws {
        _ = try await device.request(feature: HIDPPFeature.fnInversionK375s, function: 1,
                                     params: FnInversionState.setRequest(inverted: inverted))
    }
}
