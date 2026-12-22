import Foundation
import Security
import Testing
@testable import OvoCore

struct CertificateTrustPolicyTests {
    @Test
    func rootTrustCheckUsesTheInstalledSSLServerPolicy() throws {
        let properties = try #require(
            SecPolicyCopyProperties(LocalCertificateManager.rootTrustPolicy()) as? [String: Any]
        )

        // Installation trusts the root for HTTPS. A Basic X.509 check does not
        // ask Security.framework to evaluate that same policy-scoped grant.
        #expect(properties[kSecPolicyOid as String] as? String == kSecPolicyAppleSSL as String)
        #expect(properties[kSecPolicyClient as String] as? Bool != true)
        #expect(properties[kSecPolicyName as String] == nil)
    }
}
