// K375S_FN_INVERSION (0x40A3): whether the top row sends media keys or F1...F12 by default.
import FKeysKit

@MainActor
public final class FnLock {
    /// Any 0x40A3 notification (e.g. Fn+Esc on the keyboard). The payload format is not
    /// documented, so the receiver re-reads the state.
    public var onEvent: (() -> Void)?
    private let device: HIDPPDevice

    public init(device: HIDPPDevice) {
        self.device = device
        device.addNotificationHandler { [weak self] message in
            guard let self, let index = device.cachedFeatureIndex(of: HIDPPFeature.fnInversionK375s),
                  message.featureIndex == index, message.softwareID == 0 else { return }
            self.onEvent?()
        }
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
