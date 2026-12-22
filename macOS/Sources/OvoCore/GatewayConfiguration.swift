import Security

public struct GatewayOptions: Equatable, Sendable {
    public var maximumCapturedBodyBytes: Int
    public var corsOverrideEnabled: Bool

    public init(
        maximumCapturedBodyBytes: Int = 1 * 1_024 * 1_024,
        corsOverrideEnabled: Bool = false
    ) {
        self.maximumCapturedBodyBytes = max(0, maximumCapturedBodyBytes)
        self.corsOverrideEnabled = corsOverrideEnabled
    }
}

public final class GatewayTLSIdentity: @unchecked Sendable {
    let value: sec_identity_t

    public init(identity: SecIdentity) throws {
        guard let value = sec_identity_create(identity) else {
            throw CertificateManagerError.invalidIdentity
        }
        self.value = value
    }
}
