import Foundation
import Network
import Testing
@testable import OvoCore

@Suite
struct SiteConfigurationTests {
    @Test
    func legacyRulesDecodeWithoutLosingRouting() throws {
        let id = UUID()
        let data = Data("""
        [{"id":"\(id)","domain":"API.Dev.Test.","targetHost":"127.0.0.1","targetPort":3000,"scheme":"HTTPS","isEnabled":false}]
        """.utf8)
        let rule = try #require(JSONDecoder().decode([GatewayRule].self, from: data).first)
        #expect(rule.id == id)
        #expect(rule.domain == "api.dev.test")
        #expect(rule.targetPort == 3_000)
        #expect(rule.scheme == .https)
        #expect(!rule.isEnabled)
        #expect(rule.managesHosts)
        #expect(rule.displayName == "api")
        #expect(!rule.isFavorite)
        #expect(rule.iconName == "globe")
    }

    @Test
    func metadataRoundTripsWithStableIdentity() throws {
        let rule = GatewayRule(domain: "docs.test", targetPort: 4_321, scheme: .https,
                               displayName: "团队文档", isFavorite: true, iconName: "docs")
        let decoded = try JSONDecoder().decode(GatewayRule.self, from: JSONEncoder().encode(rule))
        #expect(decoded == rule)
        #expect(decoded.accessURL?.absoluteString == "https://docs.test")
        #expect(decoded.upstreamURL?.absoluteString == "http://127.0.0.1:4321")
    }

    @Test(arguments: ["http://localhost:3000", "http://127.0.0.1:5173/", "http://127.10.20.30:4321", "http://[::1]:8080", "5173", "localhost:5173", "127.0.0.1:3000", "[::1]:8080"])
    func acceptsExplicitLocalHTTPOrigins(url: String) throws {
        let configuration = try SiteConfigurationValidator.validate(
            name: " Studio ", domain: "Studio.Test.", upstreamURL: url, existingRules: []
        )
        #expect(configuration.displayName == "Studio")
        #expect(configuration.domain == "studio.test")
        #expect(configuration.targetPort > 0)
    }

    @Test(arguments: [
        "https://localhost:3000", "http://localhost", "http://localhost:0", "http://localhost:65536",
        "http://example.com:3000", "http://192.168.1.2:3000", "http://0.0.0.0:3000",
        "http://127.0.0.1.evil.test:3000", "http://localhost:3000/path", "http://localhost:3000?x=1",
        "http://user:password@localhost:3000", "http://localhost:3000#fragment", "http://127.1:3000",
        "http://localhost:9080", "http://localhost:9443", "http://localhost:80", "http://localhost:443",
    ])
    func rejectsUnsupportedOrRecursiveOrigins(url: String) {
        #expect(throws: (any Error).self) {
            try SiteConfigurationValidator.validateUpstream(url)
        }
    }

    @Test(arguments: ["studio.test", "local.zjzw.cn", "example.com", "app.internal"])
    func acceptsCustomDevelopmentDomains(domain: String) throws {
        let configuration = try SiteConfigurationValidator.validate(
            name: "App", domain: " \(domain.uppercased()). ",
            upstreamURL: "localhost:1889", existingRules: []
        )
        #expect(configuration.domain == domain)
        let rule = GatewayRule(domain: configuration.domain, targetPort: configuration.targetPort, scheme: .https)
        #expect(HostsFileReader.managedBlock(for: [rule]) == "# OVO BEGIN\n127.0.0.1 \(domain)\n# OVO END")
    }

    @Test(arguments: ["test", ".app.test", "app..test", "-app.test", "app-.test", "*.test", "app_name.test", "应用.test", "app.test/path", "https://local.zjzw.cn", "local.zjzw.cn:1889", "local.zjzw.cn\n127.0.0.1 other.cn"])
    func rejectsInvalidDevelopmentDomains(domain: String) {
        #expect(throws: SiteConfigurationError.invalidDomain) {
            try SiteConfigurationValidator.validate(name: "App", domain: domain,
                                                    upstreamURL: "http://localhost:3000", existingRules: [])
        }
    }

    @Test
    func collisionsIgnoreCaseButAllowEditingSameRule() throws {
        let rule = GatewayRule(domain: "local.zjzw.cn", targetPort: 3_000, scheme: .http)
        #expect(throws: SiteConfigurationError.duplicateDomain) {
            try SiteConfigurationValidator.validate(name: "New", domain: "LOCAL.ZJZW.CN.",
                                                    upstreamURL: "http://localhost:5173", existingRules: [rule])
        }
        _ = try SiteConfigurationValidator.validate(name: "Renamed", domain: "LOCAL.ZJZW.CN",
                                                     upstreamURL: "http://localhost:5173",
                                                     existingRules: [rule], excludingID: rule.id)
    }

    @Test
    func existingLegacyDomainCanBeEditedWithoutForcedMigration() throws {
        let legacy = GatewayRule(domain: "local.example.com", targetPort: 3_000, scheme: .http)
        let value = try SiteConfigurationValidator.validate(
            name: "Existing app", domain: legacy.domain, upstreamURL: "5173",
            existingRules: [legacy], excludingID: legacy.id
        )
        #expect(value.domain == "local.example.com")
        #expect(value.targetPort == 5_173)
        let changed = try SiteConfigurationValidator.validate(
            name: "Changed app", domain: "other.example.com", upstreamURL: "5173",
            existingRules: [legacy], excludingID: legacy.id
        )
        #expect(changed.domain == "other.example.com")
    }

    @Test
    func failedDiskWriteDoesNotAlterLiveRoutes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ovo-rule-tests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("rules.json")
        let store = RuleStore(fileURL: file)
        let original = GatewayRule(domain: "studio.test", targetPort: 3_000, scheme: .http)
        try await store.replace(with: [original])
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)

        var updated = original
        updated.targetPort = 5_173
        await #expect(throws: (any Error).self) { try await store.upsert(updated) }
        #expect(await store.all() == [original])
        #expect(await store.matching(host: "studio.test", scheme: .http)?.targetPort == 3_000)
    }

    @Test
    func favoritePersistsAcrossStoreReload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ovo-favorite-tests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("rules.json")
        let store = RuleStore(fileURL: file)
        var rule = GatewayRule(domain: "studio.test", targetPort: 3_000, scheme: .http)
        try await store.upsert(rule)
        rule.isFavorite = true
        try await store.upsert(rule)
        let reloaded = try await RuleStore(fileURL: file).load()
        #expect(reloaded == [rule])
    }

    @Test
    func diagnosticRevisionIgnoresMetadataButTracksRouting() {
        let rule = GatewayRule(domain: "studio.test", targetPort: 3_000, scheme: .http)
        var changed = rule
        changed.displayName = "Renamed"
        changed.isFavorite = true
        #expect(SiteProbeRevision(rule: changed) == SiteProbeRevision(rule: rule))
        changed.targetPort = 5_173
        #expect(SiteProbeRevision(rule: changed) != SiteProbeRevision(rule: rule))
        changed = rule
        changed.isEnabled = false
        #expect(SiteProbeRevision(rule: changed) != SiteProbeRevision(rule: rule))
    }

    @Test
    func lateDiagnosticCannotReplaceANewerRequest() {
        let rule = GatewayRule(domain: "studio.test", targetPort: 3_000, scheme: .http)
        var tracker = SiteDiagnosticRequestTracker()
        let first = tracker.begin(rule: rule)
        let latest = tracker.begin(rule: rule)
        let acceptedFirst = tracker.accept(first, currentRule: rule)
        let acceptedLatest = tracker.accept(latest, currentRule: rule)
        let acceptedDuplicate = tracker.accept(latest, currentRule: rule)
        #expect(!acceptedFirst)
        #expect(acceptedLatest)
        #expect(!acceptedDuplicate)
    }

    @Test
    func diagnosticForAnEditedOrDeletedRouteIsRejected() {
        let original = GatewayRule(domain: "studio.test", targetPort: 3_000, scheme: .http)
        var tracker = SiteDiagnosticRequestTracker()
        let beforeEdit = tracker.begin(rule: original)
        var edited = original
        edited.targetPort = 5_173
        let acceptedbeforeEdit = tracker.accept(beforeEdit, currentRule: edited)
        #expect(!acceptedbeforeEdit)
        let beforeDelete = tracker.begin(rule: original)
        let acceptedbeforeDelete = tracker.accept(beforeDelete, currentRule: nil)
        #expect(!acceptedbeforeDelete)
        let beforePause = tracker.begin(rule: original)
        edited = original
        edited.isEnabled = false
        let acceptedbeforePause = tracker.accept(beforePause, currentRule: edited)
        #expect(!acceptedbeforePause)
    }

    @Test(arguments: [200, 302, 404, 503])
    func diagnosticsPreserveApplicationHTTPStatus(status: Int) async throws {
        let server = try DiagnosticHTTPServer(status: status)
        let port = try await server.start()
        defer { server.stop() }
        let rule = GatewayRule(domain: "probe.test", targetPort: port, scheme: .https)
        let diagnostic = await SiteHealthProbe.check(rule: rule, timeout: 2)
        guard case let .responding(statusCode, latency, _) = diagnostic else {
            Issue.record("Expected an HTTP response, got \(diagnostic)")
            return
        }
        #expect(statusCode == status)
        #expect(latency > 0)
    }
}

private final class DiagnosticHTTPServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "dev.ovo.tests.diagnostics")
    private let status: Int

    init(status: Int) throws {
        self.status = status
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready: continuation.resume(returning: listener?.port?.rawValue ?? 0)
                case let .failed(error): continuation.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { [queue, status] connection in
                connection.start(queue: queue)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { _, _, _, _ in
                    let redirect = status == 302 ? "Location: http://127.0.0.1:9/should-not-follow\r\n" : ""
                    let response = "HTTP/1.1 \(status) Result\r\n\(redirect)Content-Length: 0\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }
}
