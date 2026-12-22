import Foundation
import Security
import Testing
@testable import OvoCore

@Suite
@MainActor
struct RootCertificateTrustTests {
    @Test
    func GUITrustDoesNotAttemptProtectedSystemKeychainImport() async throws {
        let spy = TrustOperationsSpy()
        try await RootCertificateTrust.install(certificateData: Self.fixturePEM, operations: spy.operations)
        #expect(spy.calls == ["trust", "verify"])
    }

    @Test
    func waitsForTrustPropagationWithoutRepeatingAuthorization() async throws {
        let spy = TrustOperationsSpy(verificationResults: [false, false, true])
        try await RootCertificateTrust.install(certificateData: Self.fixturePEM, operations: spy.operations)
        #expect(spy.calls == ["trust", "verify", "wait", "verify", "wait", "verify"])
    }

    @Test
    func acceptsPEMAndDERWithoutReadingTheKeychain() throws {
        let pemCertificate = try RootCertificateTrust.certificate(from: Self.fixturePEM)
        let der = SecCertificateCopyData(pemCertificate) as Data
        let derCertificate = try RootCertificateTrust.certificate(from: der)
        #expect(SecCertificateCopyData(derCertificate) as Data == der)
    }

    @Test
    func normalizesCertificateFileToValidatedDER() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ovo-public-certificate-\(UUID().uuidString).crt")
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.fixturePEM.write(to: url)
        let der = try RootCertificateTrust.certificateData(at: url)
        let certificate = try RootCertificateTrust.certificate(from: Self.fixturePEM)
        #expect(der == SecCertificateCopyData(certificate) as Data)
        try der.write(to: url)
        #expect(try RootCertificateTrust.certificateData(at: url) == der)
    }

    @Test
    func systemKeychainLookupIsReadOnlyAndMatchesExactDER() throws {
        let der = SecCertificateCopyData(try RootCertificateTrust.certificate(from: Self.fixturePEM)) as Data
        let spy = KeychainReadSpy(result: [Data([0]), der] as CFArray)
        #expect(try RootCertificateTrust.containsInSystemKeychain(
            certificateData: Self.fixturePEM, operations: spy.operations
        ))
        #expect(spy.paths == ["/Library/Keychains/System.keychain"])
        let query = try #require(spy.query)
        #expect(Set(query.keys) == [
            kSecClass as String, kSecMatchSearchList as String,
            kSecReturnData as String, kSecMatchLimit as String,
        ])
        #expect(query[kSecClass as String] as? String == kSecClassCertificate as String)
        #expect(query[kSecMatchSearchList as String] as? [String] == ["test-system-keychain"])
        #expect(query[kSecReturnData as String] as? Bool == true)
        #expect(query[kSecMatchLimit as String] as? String == kSecMatchLimitAll as String)
    }

    @Test
    func aDifferentCertificateDoesNotCountAsAlreadyInstalled() throws {
        var differentDER = SecCertificateCopyData(try RootCertificateTrust.certificate(from: Self.fixturePEM)) as Data
        // Same certificate subject and serial, different signature: only exact DER may match.
        differentDER[differentDER.count - 1] ^= 1
        let spy = KeychainReadSpy(result: [differentDER] as CFArray)
        #expect(try !RootCertificateTrust.containsInSystemKeychain(
            certificateData: Self.fixturePEM, operations: spy.operations
        ))
    }

    @Test
    func anEmptySystemKeychainDoesNotCountAsInstalled() throws {
        let spy = KeychainReadSpy(copyStatus: errSecItemNotFound)
        #expect(try !RootCertificateTrust.containsInSystemKeychain(
            certificateData: Self.fixturePEM, operations: spy.operations
        ))
    }

    @Test
    func reportsOpeningPermissionErrorWithoutRunningAQuery() {
        let spy = KeychainReadSpy(openStatus: errSecWrPerm)
        #expect(throws: RootCertificateTrustError.keychainRead(errSecWrPerm)) {
            try RootCertificateTrust.containsInSystemKeychain(
                certificateData: Self.fixturePEM, operations: spy.operations
            )
        }
        #expect(spy.query == nil)
    }

    @Test
    func reportsQueryPermissionErrorInsteadOfTreatingItAsMissing() {
        let spy = KeychainReadSpy(copyStatus: errSecWrPerm)
        #expect(throws: RootCertificateTrustError.keychainRead(errSecWrPerm)) {
            try RootCertificateTrust.containsInSystemKeychain(
                certificateData: Self.fixturePEM, operations: spy.operations
            )
        }
        #expect(RootCertificateTrustError.keychainRead(errSecWrPerm).localizedDescription.contains("读取系统钥匙串"))
    }

    @Test
    func reportsUnexpectedQueryResultInsteadOfTreatingItAsMissing() {
        let spy = KeychainReadSpy(result: "unexpected" as CFString)
        #expect(throws: RootCertificateTrustError.keychainRead(errSecDecode)) {
            try RootCertificateTrust.containsInSystemKeychain(
                certificateData: Self.fixturePEM, operations: spy.operations
            )
        }
    }

    @Test
    func validatesCertificateBeforeOpeningSystemKeychain() {
        let spy = KeychainReadSpy()
        #expect(throws: RootCertificateTrustError.invalidCertificate) {
            try RootCertificateTrust.containsInSystemKeychain(
                certificateData: Data(), operations: spy.operations
            )
        }
        #expect(spy.paths.isEmpty)
        #expect(spy.query == nil)
    }

    @Test(arguments: [
        "not a certificate",
        "-----BEGIN CERTIFICATE-----\ninvalid!\n-----END CERTIFICATE-----",
        "-----BEGIN CERTIFICATE-----\nYWJj",
    ])
    func rejectsMalformedCertificatesBeforeSecurityOperations(text: String) async {
        let spy = TrustOperationsSpy()
        await #expect(throws: RootCertificateTrustError.invalidCertificate) {
            try await RootCertificateTrust.install(certificateData: Data(text.utf8), operations: spy.operations)
        }
        #expect(spy.calls.isEmpty)
    }

    @Test
    func rejectsMultiplePEMCertificatesBeforeSecurityOperations() async {
        let spy = TrustOperationsSpy()
        await #expect(throws: RootCertificateTrustError.invalidCertificate) {
            try await RootCertificateTrust.install(
                certificateData: Self.fixturePEM + Self.fixturePEM,
                operations: spy.operations
            )
        }
        #expect(spy.calls.isEmpty)
    }

    @Test
    func installationKeepsExactCertificateAndSSLTrustScope() async throws {
        let spy = TrustOperationsSpy()
        try await RootCertificateTrust.install(certificateData: Self.fixturePEM, operations: spy.operations)
        #expect(spy.calls == ["trust", "verify"])
        #expect(spy.domain == .admin)
        #expect(spy.certificates.count == 2)
        #expect(Set(spy.certificates).count == 1)
        let settings = try #require(spy.settings)
        #expect(Set(settings.keys) == [kSecTrustSettingsPolicy as String, kSecTrustSettingsResult as String])
        #expect((settings[kSecTrustSettingsResult as String] as? NSNumber)?.uint32Value
            == SecTrustSettingsResult.trustRoot.rawValue)
        let policy = try #require(settings[kSecTrustSettingsPolicy as String]) as! SecPolicy
        let properties = try #require(SecPolicyCopyProperties(policy)) as NSDictionary
        #expect(properties[kSecPolicyOid] as? String == kSecPolicyAppleSSL as String)
        #expect(properties[kSecPolicyClient] as? Bool != true)
        #expect(properties[kSecPolicyName] == nil)
    }

    @Test(arguments: [errAuthorizationCanceled, errSecUserCanceled])
    func cancellingTrustDoesNotVerifyOrRemoveTheCertificate(status: OSStatus) async {
        let spy = TrustOperationsSpy(trustStatus: status)
        await #expect(throws: RootCertificateTrustError.cancelled) {
            try await RootCertificateTrust.install(certificateData: Self.fixturePEM, operations: spy.operations)
        }
        #expect(spy.calls == ["trust"])
    }

    @Test(arguments: [errAuthorizationInteractionNotAllowed, errSecInteractionNotAllowed])
    func missingAuthorizationUIStopsTheFlow(status: OSStatus) async {
        let spy = TrustOperationsSpy(trustStatus: status)
        await #expect(throws: RootCertificateTrustError.interactionUnavailable) {
            try await RootCertificateTrust.install(certificateData: Self.fixturePEM, operations: spy.operations)
        }
        #expect(spy.calls == ["trust"])
    }

    @Test
    func doesNotReportSuccessWhenTrustVerificationFails() async {
        let spy = TrustOperationsSpy(verified: false)
        await #expect(throws: RootCertificateTrustError.verificationFailed) {
            try await RootCertificateTrust.install(certificateData: Self.fixturePEM, operations: spy.operations)
        }
        #expect(spy.calls == ["trust", "verify"] + Array(repeating: ["wait", "verify"], count: 20).flatMap { $0 })
    }

    @Test
    func cancellingPropagationWaitStopsVerificationAndPreservesCancellation() async {
        let spy = TrustOperationsSpy(verified: false, cancelWait: true)
        await #expect(throws: CancellationError.self) {
            try await RootCertificateTrust.install(certificateData: Self.fixturePEM, operations: spy.operations)
        }
        #expect(spy.calls == ["trust", "verify", "wait"])
    }

    @Test
    func preservesOtherSecurityErrorCodes() async {
        let spy = TrustOperationsSpy(trustStatus: errSecAuthFailed)
        await #expect(throws: RootCertificateTrustError.system(errSecAuthFailed)) {
            try await RootCertificateTrust.install(certificateData: Self.fixturePEM, operations: spy.operations)
        }
        #expect(spy.calls == ["trust"])
    }

    // Public certificate generated for parser tests; its private key was discarded.
    // Every installation test injects the spy, so this is never installed or trusted.
    private static let fixturePEM = Data("""
    -----BEGIN CERTIFICATE-----
    MIICyjCCAbICCQD49JiypjMjeDANBgkqhkiG9w0BAQsFADAnMSUwIwYDVQQDDBxP
    Vk8gVHJ1c3QgUmVncmVzc2lvbiBGaXh0dXJlMB4XDTI2MDkyMDA5NDMyMloXDTM2
    MDkxNzA5NDMyMlowJzElMCMGA1UEAwwcT1ZPIFRydXN0IFJlZ3Jlc3Npb24gRml4
    dHVyZTCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBAM6BdaltD65MmVzX
    jqNTPnIWSOhSzdkOoNxW70mK+9hvfLN8HjJL3QzqIw6OslhGeHYJmgm1EpsB9x0d
    iT+UYqJkld+sugzgyj2AudJIwL+YruSX3N5hBRg33zAtwxDmGWmpIFVrrxi/eEBZ
    65kI7p15srvuLf7MUTyUGzhFUhz5Q02BMJm5+/3T0cqINjQmIJm7QKIhh+m46MLX
    91QMWUN03aAQddkco9UG3KSl/wbBodezVRNNJNA62jckYZiJga57c5qyVeMw0Mzx
    ppHxpxsuc7Y7+3vA43aQFRsHsrmfWyP7xrv2mmSQGoZIl4z9a3minvl0t5xFosoc
    r5rJc4UCAwEAATANBgkqhkiG9w0BAQsFAAOCAQEAPm+I56svuAHNWFzmRSllo2qF
    NBYjEr1QEVVQPgHBbiNwzQy7McUKeBNr9g7T2J5bAE9Cdk5tZL9nC4sy0s7Qe2MO
    32I7azCXfr/PhC7njKKlmFYy5MYCumaWYG1oeNHzuG89NwrFouxYFdYGxE/jmOwM
    B3+GO9KuOHFA6GXN17PQS4FKy605YpICTgFfD0Fm7P0XuMqwuEL25WVHlwq55BZz
    aNUMfEItQvYvXY4G1yGSIdmyWI2T4jmxQn9xnRwK1s+JQhCVoQMSRlKCCjfkx+F9
    Oz/RAkck6kT0xEnUewj2oda4sKQlZagODqPxe/OpnrUMi6H29Nijt8/DRS4E6w==
    -----END CERTIFICATE-----
    """.utf8)
}

@MainActor
private final class TrustOperationsSpy {
    var calls: [String] = []
    var certificates: [Data] = []
    var domain: SecTrustSettingsDomain?
    var settings: [String: Any]?
    let trustStatus: OSStatus
    let verified: Bool
    let verificationResults: [Bool]
    let cancelWait: Bool
    var verificationCount = 0

    init(
        trustStatus: OSStatus = errSecSuccess,
        verified: Bool = true,
        verificationResults: [Bool] = [],
        cancelWait: Bool = false
    ) {
        self.trustStatus = trustStatus
        self.verified = verified
        self.verificationResults = verificationResults
        self.cancelWait = cancelWait
    }

    var operations: RootCertificateTrustOperations {
        RootCertificateTrustOperations(
            setTrustSettings: { certificate, domain, settings in
                self.calls.append("trust")
                self.certificates.append(SecCertificateCopyData(certificate) as Data)
                self.domain = domain
                self.settings = settings as NSDictionary as? [String: Any]
                return self.trustStatus
            },
            verifyTrust: { certificate in
                self.calls.append("verify")
                self.certificates.append(SecCertificateCopyData(certificate) as Data)
                let index = self.verificationCount
                self.verificationCount += 1
                if !self.verificationResults.isEmpty {
                    return self.verificationResults[min(index, self.verificationResults.count - 1)]
                }
                return self.verified
            },
            waitForTrustPropagation: {
                self.calls.append("wait")
                if self.cancelWait { throw CancellationError() }
            }
        )
    }
}

private final class KeychainReadSpy {
    var paths: [String] = []
    var query: [String: Any]?
    let openStatus: OSStatus
    let copyStatus: OSStatus
    let result: CFTypeRef?

    init(
        openStatus: OSStatus = errSecSuccess,
        copyStatus: OSStatus = errSecSuccess,
        result: CFTypeRef? = nil
    ) {
        self.openStatus = openStatus
        self.copyStatus = copyStatus
        self.result = result
    }

    var operations: RootCertificateKeychainOperations<String> {
        RootCertificateKeychainOperations(
            openKeychain: { path in
                self.paths.append(path)
                return (self.openStatus, self.openStatus == errSecSuccess ? "test-system-keychain" : nil)
            },
            copyMatching: { query in
                self.query = query as NSDictionary as? [String: Any]
                return (self.copyStatus, self.result)
            }
        )
    }
}
