import Foundation
import OvoCore
import Security
import Testing
@testable import Ovo

@Suite @MainActor
struct SystemSetupTests {
    @Test
    func cancelledHostsApplyKeepsSystemFileAndStagesOnlyOwnedMappings() throws {
        let before = try String(contentsOfFile: "/etc/hosts", encoding: .utf8)
        let removed = GatewayRule(domain: "removed.ovo.test", targetPort: 3000, scheme: .http, managesHosts: false)
        let retained = GatewayRule(domain: "retained.ovo.test", targetPort: 3001, scheme: .http)
        let manager = SystemSetupManager(privilegedScriptRunner: { script, directory in
            let comparison = try #require(script.range(of: "/usr/bin/cmp -s"))
            let installation = try #require(script.range(of: "/usr/bin/install"))
            #expect(comparison.lowerBound < installation.lowerBound)
            #expect(try String(contentsOf: directory.appendingPathComponent("hosts-original"), encoding: .utf8) == before)
            let staged = try String(contentsOf: directory.appendingPathComponent("hosts"), encoding: .utf8)
            let entries = HostsFileReader.parse(staged)
            #expect(entries.filter(\.isManagedByOvo).flatMap(\.hostnames) == [retained.domain])
            let originalManual = HostsFileReader.parse(before).filter { !$0.isManagedByOvo }
            let stagedManual = entries.filter { !$0.isManagedByOvo }
            #expect(originalManual.map(\.address) == stagedManual.map(\.address))
            #expect(originalManual.map(\.hostnames) == stagedManual.map(\.hostnames))
            throw SystemSetupError.authorizationCancelled
        })
        #expect(throws: (any Error).self) {
            try manager.synchronizeHosts(rules: [removed, retained])
        }
        #expect(try String(contentsOfFile: "/etc/hosts", encoding: .utf8) == before)
    }

    @Test
    func certificateImportPrecedesGUITrustToAvoidSystemKeychainWriteDenial() async throws {
        let fixture = try SetupCertificateFixture()
        defer { fixture.remove() }
        let calls = SetupCalls()
        let presence = SetupCertificatePresence(expected: fixture.der)
        let manager = SystemSetupManager(
            privilegedScriptRunner: { script, directory in
                try fixture.checkImport(script: script, directory: directory)
                calls.append("import")
                presence.markPresent()
            },
            certificateTrust: { data in
                guard calls.values.contains("import") else {
                    throw RootCertificateTrustError.system(errSecWrPerm)
                }
                #expect(Thread.isMainThread)
                #expect(data == fixture.der)
                calls.append("trust")
            },
            certificatePresence: { presence.contains($0) }
        )

        try await manager.applyConfiguration(
            rules: [], certificateURL: fixture.url,
            installPortService: false, synchronizeHosts: false
        )
        #expect(calls.values == ["import", "trust"])
        #expect(presence.checkedData.allSatisfy { $0 == fixture.der })
    }

    @Test
    func certificateOnlyRetrySkipsImportWhenExactDERIsAlreadyPresent() async throws {
        let fixture = try SetupCertificateFixture()
        defer { fixture.remove() }
        var trustedData: [Data] = []
        let presence = SetupCertificatePresence(expected: fixture.der, present: true)
        let manager = SystemSetupManager(
            privilegedScriptRunner: { _, _ in
                Issue.record("An exact existing certificate must not be imported again")
            },
            certificateTrust: { trustedData.append($0) },
            certificatePresence: { presence.contains($0) }
        )

        try await manager.applyConfiguration(
            rules: [], certificateURL: fixture.url,
            installPortService: false, synchronizeHosts: false
        )
        #expect(trustedData == [fixture.der])
        #expect(!presence.checkedData.isEmpty)
        #expect(presence.checkedData.allSatisfy { $0 == fixture.der })
    }

    @Test
    func combinedSetupImportsThenTrustsBeforeHostsChanges() async throws {
        let fixture = try SetupCertificateFixture()
        defer { fixture.remove() }
        let calls = SetupCalls()
        let presence = SetupCertificatePresence(expected: fixture.der)
        let manager = SystemSetupManager(
            privilegedScriptRunner: { script, directory in
                if script.contains("add-certificates") {
                    try fixture.checkImport(script: script, directory: directory)
                    calls.append("import")
                    presence.markPresent()
                } else {
                    #expect(script.contains("/etc/hosts"))
                    #expect(!script.contains("add-trusted-cert"))
                    #expect(!script.contains("delete-certificate"))
                    calls.append("hosts")
                }
            },
            certificateTrust: { data in
                #expect(Thread.isMainThread)
                #expect(data == fixture.der)
                calls.append("trust")
            },
            certificatePresence: { presence.contains($0) }
        )
        try await manager.applyConfiguration(
            rules: [], certificateURL: fixture.url,
            installPortService: false, synchronizeHosts: true
        )
        #expect(calls.values == ["import", "trust", "hosts"])
    }

    @Test
    func standaloneCertificateActionUsesTheSameImportAndNativeTrustEntry() async throws {
        let fixture = try SetupCertificateFixture()
        defer { fixture.remove() }
        let calls = SetupCalls()
        let presence = SetupCertificatePresence(expected: fixture.der)
        let manager = SystemSetupManager(
            privilegedScriptRunner: { script, directory in
                try fixture.checkImport(script: script, directory: directory)
                calls.append("import")
                presence.markPresent()
            },
            certificateTrust: { data in
                #expect(data == fixture.der)
                calls.append("trust")
            },
            certificatePresence: { presence.contains($0) }
        )
        try await manager.trustRootCertificate(at: fixture.url)
        #expect(calls.values == ["import", "trust"])
    }

    @Test
    func cancelledImportStopsBeforeNativeTrustOrHostsChanges() async throws {
        let fixture = try SetupCertificateFixture()
        defer { fixture.remove() }
        let calls = SetupCalls()
        let presence = SetupCertificatePresence(expected: fixture.der)
        let manager = SystemSetupManager(
            privilegedScriptRunner: { script, directory in
                try fixture.checkImport(script: script, directory: directory)
                calls.append("import")
                // A concurrent importer must not override the user's cancellation.
                presence.markPresent()
                throw SystemSetupError.authorizationCancelled
            },
            certificateTrust: { _ in calls.append("trust") },
            certificatePresence: { presence.contains($0) }
        )
        do {
            try await manager.applyConfiguration(
                rules: [], certificateURL: fixture.url,
                installPortService: false, synchronizeHosts: true
            )
            Issue.record("A cancelled import must stop setup")
        } catch SystemSetupError.authorizationCancelled {
            #expect(calls.values == ["import"])
        }
    }

    @Test
    func cancelledNativeTrustKeepsImportedCertificateAndStopsBeforeHostsChanges() async throws {
        let fixture = try SetupCertificateFixture()
        defer { fixture.remove() }
        let calls = SetupCalls()
        let presence = SetupCertificatePresence(expected: fixture.der)
        let manager = SystemSetupManager(
            privilegedScriptRunner: { script, directory in
                try fixture.checkImport(script: script, directory: directory)
                calls.append("import")
                presence.markPresent()
            },
            certificateTrust: { _ in
                calls.append("trust")
                throw RootCertificateTrustError.cancelled
            },
            certificatePresence: { presence.contains($0) }
        )
        do {
            try await manager.applyConfiguration(
                rules: [], certificateURL: fixture.url,
                installPortService: false, synchronizeHosts: true
            )
            Issue.record("A cancelled trust request must stop setup")
        } catch SystemSetupError.authorizationCancelled {
            #expect(calls.values == ["import", "trust"])
            #expect(presence.contains(fixture.der))
        }
    }

    @Test
    func importFailureCanContinueWhenTheSameCertificateIsNowPresent() async throws {
        let fixture = try SetupCertificateFixture()
        defer { fixture.remove() }
        let calls = SetupCalls()
        let presence = SetupCertificatePresence(expected: fixture.der)
        let manager = SystemSetupManager(
            privilegedScriptRunner: { script, directory in
                try fixture.checkImport(script: script, directory: directory)
                calls.append("import")
                presence.markPresent()
                throw SystemSetupError.commandFailed("The specified item already exists in the keychain")
            },
            certificateTrust: { data in
                #expect(data == fixture.der)
                calls.append("trust")
            },
            certificatePresence: { presence.contains($0) }
        )
        try await manager.trustRootCertificate(at: fixture.url)
        #expect(calls.values == ["import", "trust"])
    }

    @Test
    func realImportFailurePropagatesWithoutTrustOrHostsChanges() async throws {
        let fixture = try SetupCertificateFixture()
        defer { fixture.remove() }
        let calls = SetupCalls()
        let presence = SetupCertificatePresence(expected: fixture.der)
        let message = "Import failed: system keychain could not be opened"
        let manager = SystemSetupManager(
            privilegedScriptRunner: { script, directory in
                try fixture.checkImport(script: script, directory: directory)
                calls.append("import")
                throw SystemSetupError.commandFailed(message)
            },
            certificateTrust: { _ in calls.append("trust") },
            certificatePresence: { presence.contains($0) }
        )
        do {
            try await manager.applyConfiguration(
                rules: [], certificateURL: fixture.url,
                installPortService: false, synchronizeHosts: true
            )
            Issue.record("A real import failure must stop setup")
        } catch let SystemSetupError.commandFailed(actual) {
            #expect(actual.hasPrefix("导入本机根证书失败："))
            #expect(actual.contains(message))
            #expect(calls.values == ["import"])
        }
    }

    @Test
    func successfulImportWithoutAnInstalledCertificateDoesNotRequestTrust() async throws {
        let fixture = try SetupCertificateFixture()
        defer { fixture.remove() }
        let calls = SetupCalls()
        let presence = SetupCertificatePresence(expected: fixture.der)
        let manager = SystemSetupManager(
            privilegedScriptRunner: { script, directory in
                try fixture.checkImport(script: script, directory: directory)
                calls.append("import")
            },
            certificateTrust: { _ in calls.append("trust") },
            certificatePresence: { presence.contains($0) }
        )
        await #expect(throws: (any Error).self) {
            try await manager.applyConfiguration(
                rules: [], certificateURL: fixture.url,
                installPortService: false, synchronizeHosts: true
            )
        }
        #expect(calls.values == ["import"])
    }

    @Test
    func sourceFileChangesCannotReplaceTheDERApprovedForImport() async throws {
        let fixture = try SetupCertificateFixture()
        defer { fixture.remove() }
        let presence = SetupCertificatePresence(expected: fixture.der)
        var trustedData: [Data] = []
        let manager = SystemSetupManager(
            privilegedScriptRunner: { script, directory in
                try fixture.checkImport(script: script, directory: directory)
                try Data("source changed after snapshot".utf8).write(to: fixture.url)
                presence.markPresent()
            },
            certificateTrust: { trustedData.append($0) },
            certificatePresence: { presence.contains($0) }
        )
        try await manager.trustRootCertificate(at: fixture.url)
        #expect(trustedData == [fixture.der])
        #expect(presence.checkedData.allSatisfy { $0 == fixture.der })
    }

    @Test(arguments: [false, true])
    func httpOnlySetupDoesNotRequestCertificatePermissions(synchronizeHosts: Bool) async throws {
        let calls = SetupCalls()
        let manager = SystemSetupManager(
            privilegedScriptRunner: { script, _ in
                #expect(script.contains("/etc/hosts"))
                #expect(!script.contains("add-certificates"))
                #expect(!script.contains("add-trusted-cert"))
                calls.append("hosts")
            },
            certificateTrust: { _ in Issue.record("HTTP-only setup must not request certificate trust") },
            certificatePresence: { _ in
                Issue.record("HTTP-only setup must not inspect a certificate for import")
                return false
            }
        )
        try await manager.applyConfiguration(
            rules: [], certificateURL: nil,
            installPortService: false, synchronizeHosts: synchronizeHosts
        )
        #expect(calls.values == (synchronizeHosts ? ["hosts"] : []))
    }
}

private final class SetupCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var values: [String] { lock.withLock { stored } }
    func append(_ value: String) { lock.withLock { stored.append(value) } }
}

private final class SetupCertificatePresence: @unchecked Sendable {
    private let lock = NSLock()
    private let expected: Data
    private var present: Bool
    private var checked: [Data] = []

    init(expected: Data, present: Bool = false) {
        self.expected = expected
        self.present = present
    }

    var checkedData: [Data] { lock.withLock { checked } }

    func contains(_ data: Data) -> Bool {
        lock.withLock {
            checked.append(data)
            return present && data == expected
        }
    }

    func markPresent() {
        lock.withLock { present = true }
    }
}

private struct SetupCertificateFixture {
    let directory: URL
    let url: URL
    let der: Data

    init() throws {
        let base64 = String(decoding: Self.pem, as: UTF8.self)
            .replacingOccurrences(of: "-----BEGIN CERTIFICATE-----", with: "")
            .replacingOccurrences(of: "-----END CERTIFICATE-----", with: "")
            .filter { !$0.isWhitespace }
        der = try #require(Data(base64Encoded: base64))
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        url = directory.appendingPathComponent("root.crt")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.pem.write(to: url)
        #expect(SecCertificateCreateWithData(nil, der as CFData) != nil)
    }

    func checkImport(script: String, directory: URL) throws {
        #expect(script.contains("/usr/bin/security add-certificates"))
        #expect(script.contains("/Library/Keychains/System.keychain"))
        #expect(!script.contains("add-trusted-cert"))
        #expect(!script.contains("delete-certificate"))
        #expect(!script.contains("authorizationdb"))
        #expect(!script.contains("/etc/hosts"))
        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent != "apply.sh" }
        #expect(files.count == 1)
        let staged = try #require(files.first)
        #expect(try Data(contentsOf: staged) == der)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }

    // Public parser fixture copied from the core trust tests; private key discarded.
    // Every system operation is injected, so the fixture is never installed.
    static let pem = Data("""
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
