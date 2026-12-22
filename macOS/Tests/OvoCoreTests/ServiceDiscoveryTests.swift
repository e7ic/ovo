import Foundation
import Testing
@testable import OvoCore

private let home = "/Users/someone"
private let shop = "\(home)/code/shop"

private func service(_ port: UInt16, _ project: String? = shop) -> DiscoveredService {
    DiscoveredService(processName: "node", projectPath: project, port: port)
}

private func site(_ port: UInt16, siblings: [UInt16] = [], project: String? = shop) -> GatewayRule {
    GatewayRule(domain: "shop-\(port).test", targetPort: port, scheme: .http, projectPath: project, siblingPorts: siblings)
}

@Suite
struct ServiceFilterTests {
    @Test(arguments: [
        ("\(home)/code/shop", true), ("/Volumes/Work/shop", true),
        (home, false), ("/", false), ("/Users", false), ("\(home)/Library/Caches/tool", false),
        ("\(home)/.vscode/extensions/server", false), ("\(home)/code/shop/node_modules/tool", false),
        ("/opt/homebrew/var/postgresql", false), ("/usr/local", false),
    ])
    func onlyProjectFoldersCount(path: String, expected: Bool) {
        #expect(ServiceFilter.isProjectDirectory(path, home: home) == expected)
    }

    @Test
    func knownRuntimesAndProjectBinariesAreDevelopmentServices() {
        func isDevelopment(_ name: String, _ path: String) -> Bool {
            ServiceFilter.isDevelopmentProcess(name: name, executablePath: path, projectPath: shop)
        }
        #expect(isDevelopment("node", "/opt/homebrew/bin/node"))
        #expect(isDevelopment("Python", "/Applications/Xcode.app/Contents/Python"))
        #expect(isDevelopment("python3.12", "/usr/local/bin/python3.12"))
        #expect(isDevelopment("shop", "\(shop)/target/debug/shop"))
        #expect(isDevelopment("main", "/private/var/folders/x/go-build123/b001/exe/main"))
        // Some tools rename themselves; the file they run from does not change.
        #expect(isDevelopment("next-server", "/opt/homebrew/bin/node"))
        #expect(!isDevelopment("Spotify", "/Applications/Spotify.app/Contents/MacOS/Spotify"))
        #expect(!isDevelopment("postgres", "/opt/homebrew/bin/postgres"))
        #expect(!isDevelopment("tool", "\(shop)-other/tool"))
    }

    @Test
    func databasesOwnPortsAndPrivateChannelsAreSkipped() {
        for port: UInt16 in [0, 80, 443, 9_080, 9_443, 5_432, 6_379, 9_229, 24_678, 49_152, 60_000] {
            #expect(!ServiceFilter.isServicePort(port))
        }
        for port: UInt16 in [3_000, 4_321, 5_173, 8_080] { #expect(ServiceFilter.isServicePort(port)) }
    }
}

@Suite
struct ServiceMatcherTests {
    private func target(_ rule: GatewayRule, _ services: [DiscoveredService], _ rules: [GatewayRule] = []) -> ServiceTarget {
        ServiceMatcher.target(for: rule, services: services, rules: rules + [rule])
    }

    @Test
    func aSingleNewPortIsFollowed() {
        #expect(target(site(5_173), [service(5_173)]) == .running(host: "127.0.0.1", port: 5_173))
        #expect(target(site(5_173), [service(5_174)]) == .running(host: "127.0.0.1", port: 5_174))
        #expect(target(site(5_173), []) == .notRunning)
    }

    @Test
    func aPortTakenByAnotherProjectIsNeverUsed() {
        let other = service(5_173, "\(home)/code/other")
        #expect(target(site(5_173), [other]) == .notRunning)
        #expect(target(site(5_173), [other, service(5_174)]) == .running(host: "127.0.0.1", port: 5_174))
        #expect(target(site(5_173), [service(5_173, nil)]) == .notRunning)
    }

    @Test
    func severalNewPortsNeedAChoice() {
        #expect(target(site(5_173), [service(3_001), service(5_174)]) == .ambiguous(ports: [3_001, 5_174]))
        // The known port settles it.
        #expect(target(site(5_173), [service(3_001), service(5_173)]) == .running(host: "127.0.0.1", port: 5_173))
    }

    @Test
    func otherServicesOfTheProjectDoNotReplaceAStoppedOne() {
        #expect(target(site(5_173, siblings: [3_001]), [service(3_001)]) == .notRunning)
        #expect(target(site(5_173, siblings: [3_001]), [service(3_001), service(5_174)]) == .running(host: "127.0.0.1", port: 5_174))
        #expect(target(site(5_173), [service(3_001)], [site(3_001)]) == .notRunning)
        #expect(ServiceMatcher.siblingPorts(of: site(5_173, siblings: [3_001]), connectedTo: 5_173, services: [service(5_173), service(8_080)]) == [3_001, 8_080])
        #expect(ServiceMatcher.candidatePorts(for: site(5_173, siblings: [3_001]), services: [service(3_001)], rules: []) == [3_001])
    }

    @Test
    func fixedSitesKeepTheirPort() {
        #expect(target(site(5_173, project: nil), [service(5_174)]) == .running(host: "127.0.0.1", port: 5_173))
    }

    @Test
    func onlyServicesWithoutASiteAreOffered() {
        let services = [service(3_001), service(5_173), service(8_080, nil), service(4_000, "\(home)/code/docs")]
        func offered(_ rules: [GatewayRule], ignored: Set<String> = []) -> [UInt16] {
            ServiceMatcher.unclaimed(services: services, rules: rules, ignored: ignored).map(\.port)
        }
        #expect(offered([]) == [3_001, 5_173, 8_080, 4_000])
        #expect(offered([site(5_173, siblings: [3_001])]) == [3_001, 8_080, 4_000])
        #expect(offered([site(8_080, project: nil), site(4_000, project: nil)]) == [3_001, 5_173])
        #expect(offered([], ignored: [shop]) == [8_080, 4_000])
    }

    @Test
    func followedProjectsSurviveSavingAndOldFilesStayFixed() throws {
        let rule = site(5_173, siblings: [3_001])
        #expect(try JSONDecoder().decode(GatewayRule.self, from: JSONEncoder().encode(rule)) == rule)
        let old = Data(#"{"id":"\#(UUID())","domain":"a.test","targetHost":"127.0.0.1","targetPort":3000,"scheme":"HTTPS","isEnabled":true}"#.utf8)
        #expect(try JSONDecoder().decode(GatewayRule.self, from: old).projectPath == nil)
    }
}

@Suite
struct SiteSuggestionTests {
    private func domain(_ path: String, existing: Set<String> = []) -> String {
        SiteSuggestion(projectPath: path, port: 3_000, existingDomains: existing).domain
    }

    @Test
    func folderNamesBecomeValidUniqueDomains() throws {
        #expect(domain("\(home)/code/Shop Admin_v2") == "shop-admin-v2.test")
        #expect(domain("\(home)/code/shop", existing: ["shop.test", "shop-2.test"]) == "shop-3.test")
        #expect(domain("\(home)/code/shop/web") == "shop-web.test")
        #expect(domain("\(home)/web") == "web.test")
        #expect(domain("\(home)/code/docs") == "docs.test")
        #expect(domain("\(home)/code/商店") == "dev-3000.test")
        for path in ["\(home)/code/\(String(repeating: "long-", count: 30))", "\(home)/code/-x-"] {
            _ = try SiteConfigurationValidator.validate(name: "x", domain: domain(path), upstreamURL: "3000", existingRules: [])
        }
    }
}

@Suite
struct PortStatusTests {
    @Test
    func readsTheProcessFromEveryNetstatLayout() {
        let old = """
        Active Internet connections (including servers)
        Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)      rhiwat  shiwat    pid   epid state  options
        tcp4       0      0  *.443                  *.*                    LISTEN       131072  131072    812      0 00000 00000006
        tcp4       0      0  127.0.0.1.8443         *.*                    LISTEN       131072  131072    900      0 00000 00000006
        """
        #expect(PortStatus.listeners(port: 443, netstat: old).map(\.pid) == [812])
        let new = """
        Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)      rxbytes  txbytes  rhiwat  shiwat    process:pid    state  options
        tcp4       0      0  127.0.0.1.80           *.*                    LISTEN             0        0  131072  131072  My Web Server:77 00100 00000106
        tcp4       0      0  127.0.0.1.80           127.0.0.1.50000        ESTABLISHED        0        0  131072  131072  curl:78 00100 00000106
        """
        let found = PortStatus.listeners(port: 80, netstat: new)
        #expect(found.map(\.pid) == [77] && found.first?.name == "My Web Server")
    }
}

/// These start real servers, so they prove what macOS actually reports.
@Suite(.serialized)
struct RunningServiceTests {
    private final class ProjectServer {
        let process = Process()

        init(project: URL, port: UInt16) throws {
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["python3", "-m", "http.server", String(port), "--bind", "127.0.0.1"]
            process.currentDirectoryURL = project
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        }

        func stop() {
            guard process.isRunning else { return }
            process.terminate()
            process.waitUntilExit()
        }
    }

    private func freePort() throws -> UInt16 {
        try #require((0..<50).lazy.map { _ in UInt16.random(in: 20_000..<45_000) }
            .first { !PortStatus.isListening(host: "127.0.0.1", port: $0) })
    }

    private func waitUntil(_ condition: () -> Bool) async throws -> TimeInterval {
        let started = Date()
        while !condition(), Date().timeIntervalSince(started) < 15 { try await Task.sleep(nanoseconds: 50_000_000) }
        return Date().timeIntervalSince(started)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSiteFollowsItsProjectToANewPortAndNeverToAnotherProject() async throws {
        let root = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
            .appendingPathComponent("ovo-discovery-tests-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shop = root.appendingPathComponent("shop"), other = root.appendingPathComponent("other")
        let (first, second, gatewayPort) = (try freePort(), try freePort(), try freePort())

        let server = try ProjectServer(project: shop, port: first)
        defer { server.stop() }
        _ = try await waitUntil { PortStatus.isListening(host: "127.0.0.1", port: first) }
        // The panel scans every 2 seconds, so a scan has to be quick and complete.
        let started = Date()
        let found = ServiceScanner.scan().first { $0.port == first }
        #expect(Date().timeIntervalSince(started) < 1)
        #expect(found?.projectPath == shop.path)
        #expect(found?.host == "127.0.0.1")

        let rule = GatewayRule(domain: "shop.test", targetPort: first, scheme: .http, projectPath: shop.path)
        let directory = ServiceDirectory()
        let gateway = HTTPGateway(
            ruleLookup: { host, _ in host == rule.domain ? rule : nil },
            targetLookup: { await directory.gatewayTarget(for: $0, rules: [rule]) },
            recordSink: { _ in }
        )
        defer { gateway.stop() }
        try await gateway.start(port: gatewayPort)
        func answer() async throws -> String {
            try await exchange(port: gatewayPort, host: "shop.test", headers: "Accept: text/html\r\n")
        }
        #expect(try await answer().contains("SimpleHTTP"))

        server.stop()
        let intruder = try ProjectServer(project: other, port: first)
        defer { intruder.stop() }
        _ = try await waitUntil { PortStatus.isListening(host: "127.0.0.1", port: first) }
        try await Task.sleep(nanoseconds: 1_100_000_000)
        let waiting = try await answer()
        #expect(waiting.hasPrefix("HTTP/1.1 503") && waiting.contains("项目 shop 没有在运行"))

        let moved = try ProjectServer(project: shop, port: second)
        defer { moved.stop() }
        _ = try await waitUntil { PortStatus.isListening(host: "127.0.0.1", port: second) }
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(try await answer().contains("SimpleHTTP"))
    }

    @Test
    func theEntryCheckRunsAgainstTheRealSystem() {
        // Nothing holds 80 or 443 on a test machine, or it is named.
        if let owner = PortStatus.entryOwner() { #expect(owner.port == 80 || owner.port == 443) }
    }
}
