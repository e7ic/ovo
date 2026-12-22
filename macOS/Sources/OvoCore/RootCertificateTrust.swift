import Foundation
import Security

public enum RootCertificateTrustError: LocalizedError, Equatable, Sendable {
    case invalidCertificate
    case cancelled
    case interactionUnavailable
    case system(OSStatus)
    case keychainRead(OSStatus)
    case verificationFailed

    public var errorDescription: String? {
        switch self {
        case .invalidCertificate:
            "无法读取 OVO 本机根证书"
        case .cancelled:
            "已取消证书信任授权，站点配置已保留"
        case .interactionUnavailable:
            "macOS 无法显示证书信任授权，请返回 OVO 后重试"
        case let .system(status):
            "证书信任失败：\(SecCopyErrorMessageString(status, nil) as String? ?? "系统错误")（\(status)）"
        case let .keychainRead(status):
            "读取系统钥匙串失败：\(SecCopyErrorMessageString(status, nil) as String? ?? "系统错误")（\(status)）"
        case .verificationFailed:
            "证书尚未获得 HTTPS 信任，请重新授权后再启动"
        }
    }
}

public enum RootCertificateTrust {
    /// Trust changes must originate in the interactive app, not a privileged shell.
    @MainActor
    public static func install(at certificateURL: URL) async throws {
        try await install(certificateData: certificateData(at: certificateURL))
    }

    /// The caller must import this certificate with system-keychain write privileges first.
    @MainActor
    public static func install(certificateData: Data) async throws {
        try await install(certificateData: certificateData, operations: .live)
    }

    public static func certificateData(at certificateURL: URL) throws -> Data {
        let certificate = try certificate(from: Data(contentsOf: certificateURL))
        return SecCertificateCopyData(certificate) as Data
    }

    public static func containsInSystemKeychain(certificateData: Data) throws -> Bool {
        try containsInSystemKeychain(
            certificateData: certificateData,
            operations: RootCertificateKeychainOperations<SecKeychain>.live
        )
    }

    static func containsInSystemKeychain<Keychain>(
        certificateData: Data,
        operations: RootCertificateKeychainOperations<Keychain>
    ) throws -> Bool {
        let certificate = try certificate(from: certificateData)
        let der = SecCertificateCopyData(certificate) as Data
        let opened = operations.openKeychain("/Library/Keychains/System.keychain")
        guard opened.status == errSecSuccess, let keychain = opened.keychain else {
            throw RootCertificateTrustError.keychainRead(
                opened.status == errSecSuccess ? errSecNoSuchKeychain : opened.status
            )
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecMatchSearchList as String: [keychain],
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        let copied = operations.copyMatching(query as CFDictionary)
        if copied.status == errSecItemNotFound { return false }
        guard copied.status == errSecSuccess else {
            throw RootCertificateTrustError.keychainRead(copied.status)
        }
        guard let certificates = copied.result as? [Data] else {
            throw RootCertificateTrustError.keychainRead(errSecDecode)
        }
        return certificates.contains(der)
    }

    @MainActor
    static func install(
        certificateData: Data,
        operations: RootCertificateTrustOperations
    ) async throws {
        let certificate = try certificate(from: certificateData)
        // Match the existing SSL-only trust scope; nil settings would trust all uses.
        let settings: [String: Any] = [
            kSecTrustSettingsPolicy as String: SecPolicyCreateSSL(true, nil),
            kSecTrustSettingsResult as String: SecTrustSettingsResult.trustRoot.rawValue,
        ]
        try check(operations.setTrustSettings(certificate, .admin, settings as CFDictionary))
        // trustd can take a moment to expose new settings to a fresh SSL evaluation.
        for attempt in 0...20 {
            try Task.checkCancellation()
            if operations.verifyTrust(certificate) { return }
            if attempt < 20 { try await operations.waitForTrustPropagation() }
        }
        throw RootCertificateTrustError.verificationFailed
    }

    static func certificate(from data: Data) throws -> SecCertificate {
        let certificateData: Data
        if let text = String(data: data, encoding: .utf8),
           text.contains("-----BEGIN CERTIFICATE-----") {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let begin = "-----BEGIN CERTIFICATE-----"
            let end = "-----END CERTIFICATE-----"
            guard trimmed.hasPrefix(begin), trimmed.hasSuffix(end) else {
                throw RootCertificateTrustError.invalidCertificate
            }
            let body = trimmed.dropFirst(begin.count).dropLast(end.count)
            let base64 = body.filter { !$0.isWhitespace }
            guard let decoded = Data(base64Encoded: base64) else {
                throw RootCertificateTrustError.invalidCertificate
            }
            certificateData = decoded
        } else {
            certificateData = data
        }
        guard let certificate = SecCertificateCreateWithData(nil, certificateData as CFData) else {
            throw RootCertificateTrustError.invalidCertificate
        }
        return certificate
    }

    private static func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess:
            return
        case errAuthorizationCanceled, errSecUserCanceled:
            throw RootCertificateTrustError.cancelled
        case errAuthorizationInteractionNotAllowed, errSecInteractionNotAllowed:
            throw RootCertificateTrustError.interactionUnavailable
        default:
            throw RootCertificateTrustError.system(status)
        }
    }
}

/// The test boundary never opens or mutates a real keychain or trust store.
@MainActor
struct RootCertificateTrustOperations {
    var setTrustSettings: (SecCertificate, SecTrustSettingsDomain, CFDictionary) -> OSStatus
    var verifyTrust: (SecCertificate) -> Bool
    var waitForTrustPropagation: () async throws -> Void = {
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    static var live: Self {
        Self(
            setTrustSettings: { certificate, domain, settings in
                SecTrustSettingsSetTrustSettings(certificate, domain, settings)
            },
            verifyTrust: { certificate in
                var trust: SecTrust?
                guard SecTrustCreateWithCertificates(
                    certificate,
                    SecPolicyCreateSSL(true, nil),
                    &trust
                ) == errSecSuccess, let trust else {
                    return false
                }
                SecTrustSetNetworkFetchAllowed(trust, false)
                return SecTrustEvaluateWithError(trust, nil)
            }
        )
    }
}

/// A generic keychain handle lets tests inspect the complete query without opening a keychain.
struct RootCertificateKeychainOperations<Keychain> {
    var openKeychain: (String) -> (status: OSStatus, keychain: Keychain?)
    var copyMatching: (CFDictionary) -> (status: OSStatus, result: CFTypeRef?)
}

extension RootCertificateKeychainOperations where Keychain == SecKeychain {
    static var live: Self {
        Self(
            openKeychain: { path in
                var keychain: SecKeychain?
                let status = SecKeychainOpen(path, &keychain)
                return (status, keychain)
            },
            copyMatching: { query in
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query, &result)
                return (status, result)
            }
        )
    }
}
