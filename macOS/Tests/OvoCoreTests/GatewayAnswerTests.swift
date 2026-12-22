import Darwin
import Foundation
import Network
import Testing
@testable import OvoCore

@Suite
struct GatewayStatusPageTests {
    private func request(_ method: String = "GET", accept: String? = "text/html,*/*;q=0.8") throws -> ParsedHTTPRequestHead {
        let acceptLine = accept.map { "Accept: \($0)\r\n" } ?? ""
        return try HTTPMessageParser.request(from: Data("\(method) / HTTP/1.1\r\nHost: studio.test\r\n\(acceptLine)\r\n".utf8))
    }

    private func text(_ page: GatewayStatusPage, _ request: ParsedHTTPRequestHead) -> String {
        String(decoding: page.response(to: request), as: UTF8.self)
    }

    @Test
    func browserGetsAPageAndOtherClientsGetPlainText() throws {
        let page = GatewayStatusPage.waiting(host: "studio.test", target: "127.0.0.1:5173")
        let html = text(page, try request())
        #expect(html.hasPrefix("HTTP/1.1 503 Service Unavailable\r\n"))
        #expect(html.contains("Content-Type: text/html"))
        #expect(html.contains("X-OVO-Status: waiting"))
        #expect(html.contains("studio.test 在等你的服务"))
        #expect(html.contains("127.0.0.1:5173"))

        for other in [try request(accept: "application/json"), try request(accept: nil), try request("POST")] {
            let plain = text(page, other)
            #expect(plain.contains("Content-Type: text/plain"))
            #expect(!plain.contains("<html"))
        }
    }

    @Test
    func headHasNoBodyAndContentLengthMatchesBytes() throws {
        let page = GatewayStatusPage.paused(host: "studio.test")
        #expect(text(page, try request("HEAD")).hasSuffix("\r\n\r\n"))
        let parts = text(page, try request()).components(separatedBy: "\r\n\r\n")
        let body = parts.dropFirst().joined(separator: "\r\n\r\n")
        #expect(parts[0].contains("Content-Length: \(body.utf8.count)"))
    }

    @Test
    func hostIsEscaped() throws {
        let html = text(.unknown(host: "<img src=x onerror=alert(1)>"), try request())
        #expect(html.hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        #expect(!html.contains("<img"))
        #expect(html.contains("&lt;img"))
    }

    @Test
    func pagesOfferNoControlActions() throws {
        for page in [GatewayStatusPage.waiting(host: "a.test", target: "x:1"), .paused(host: "a.test"), .unknown(host: "a.test"),
                     .choosePort(host: "a.test", ports: [3_000, 5_173])] {
            let html = text(page, try request())
            #expect(!html.contains("<button") && !html.contains("<form") && !html.contains("<a "))
        }
    }
}

@Suite
struct GatewayPlanTests {
    private let studio = GatewayRule(domain: "studio.test", targetPort: 5173, scheme: .https)
    private let docs = GatewayRule(domain: "docs.test", targetPort: 4321, scheme: .https)

    @Test
    func onlyANameTheCertificateMissesNeedsANewOne() {
        let active = GatewayPlan.certificateDomains(rules: [studio, docs], isCertificateTrusted: true)
        var paused = docs
        paused.isEnabled = false
        let api = GatewayRule(domain: "api.test", targetPort: 3001, scheme: .https)
        func needsNew(_ rules: [GatewayRule]) -> Bool {
            GatewayPlan.needsNewCertificate(
                active: active,
                required: GatewayPlan.certificateDomains(rules: rules, isCertificateTrusted: true)
            )
        }
        #expect(!needsNew([studio, paused]))
        #expect(!needsNew([studio]))
        #expect(needsNew([studio, docs, api]))
        #expect(GatewayPlan.certificateDomains(rules: [studio], isCertificateTrusted: false).isEmpty)
    }

    @Test
    func pausingKeepsTheMappingAndLeftoversDoNotBlockAccess() {
        var paused = docs
        paused.isEnabled = false
        let hosts = HostsFileReader.parse(HostsFileReader.managedBlock(for: [studio, docs]))
        #expect(HostsFileReader.managedBlock(for: [studio, paused]) == HostsFileReader.managedBlock(for: [studio, docs]))
        #expect(ManagedHostsRecord.records(rules: [studio, paused], entries: hosts).allSatisfy { $0.status == .synced })
        #expect(ManagedHostsRecord.records(rules: [paused], entries: []).first?.status == .paused)
        #expect(ManagedHostsRecord.records(rules: [docs], entries: []).first?.status == .pendingAdd)

        let leftover = ManagedHostsRecord.records(rules: [studio], entries: hosts).first { $0.domain == docs.domain }
        #expect(leftover?.status == .pendingRemoval)
        #expect(leftover?.status.needsSync == true)
        #expect(leftover?.status.blocksAccess == false)
    }

    @Test
    func routeFindsPausedSitesButPrefersEnabledOnes() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ovo-route-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = RuleStore(fileURL: file)
        var paused = studio
        paused.isEnabled = false
        try await store.replace(with: [paused])
        #expect(await store.route(host: "STUDIO.test", scheme: .https) == paused)
        #expect(await store.route(host: "studio.test", scheme: .http) == nil)
        let enabled = GatewayRule(domain: "studio.test", targetPort: 1, scheme: .https)
        try await store.replace(with: [paused, enabled])
        #expect(await store.route(host: "studio.test", scheme: .https) == enabled)
    }
}

@Suite(.serialized)
struct GatewayAnswerTests {
    private static let page = "Accept: text/html\r\n"

    @Test(.timeLimit(.minutes(1)))
    func stoppedServiceAnswersWithinASecondAndRecoversOnItsOwn() async throws {
        let port = try unusedPort()
        for host in ["127.0.0.1", "localhost"] {
            let rule = GatewayRule(domain: "studio.test", targetHost: host, targetPort: port, scheme: .http)
            let running = try await RunningGateway(rules: [rule])
            defer { running.gateway.stop() }

            let started = Date()
            let waiting = try await exchange(port: running.port, host: "studio.test", headers: Self.page)
            #expect(Date().timeIntervalSince(started) < 1)
            #expect(waiting.hasPrefix("HTTP/1.1 503"))
            #expect(waiting.contains("在等你的服务"))

            let service = try SmallHTTPService(port: port)
            defer { service.stop() }
            try await service.start()
            #expect(try await exchange(port: running.port, host: "studio.test", headers: Self.page).contains("hello from service"))
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func pausedAndUnknownAddressesExplainThemselves() async throws {
        let paused = GatewayRule(domain: "docs.test", targetPort: try unusedPort(), scheme: .http, isEnabled: false)
        let running = try await RunningGateway(rules: [paused])
        defer { running.gateway.stop() }
        let docs = try await exchange(port: running.port, host: "docs.test", headers: Self.page)
        #expect(docs.hasPrefix("HTTP/1.1 503") && docs.contains("docs.test 已暂停"))
        let other = try await exchange(port: running.port, host: "other.test", headers: Self.page)
        #expect(other.hasPrefix("HTTP/1.1 404") && other.contains("other.test 还没有设置"))
    }

    @Test(.timeLimit(.minutes(1)))
    func httpDoesNotRedirectWhileHTTPSIsNotServed() async throws {
        let secure = GatewayRule(domain: "studio.test", targetPort: try unusedPort(), scheme: .https)
        let running = try await RunningGateway(rules: [secure])
        defer { running.gateway.stop() }
        #expect(try await exchange(port: running.port, host: "studio.test", headers: Self.page).hasPrefix("HTTP/1.1 404"))
    }

    @Test(.timeLimit(.minutes(1)))
    func restartOnTheSamePortEndsInTheRunningState() async throws {
        let port = try unusedPort()
        let states = StateLog()
        let gateway = HTTPGateway(ruleLookup: { _, _ in nil }, recordSink: { _ in }, stateSink: { await states.append($0) })
        defer { gateway.stop() }
        try await gateway.start(port: port)
        for _ in 0..<5 {
            // An idle browser connection must not keep the port busy.
            let idle = NWConnection(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            idle.start(queue: .global())
            try await Task.sleep(nanoseconds: 20_000_000)
            gateway.stop()
            try await gateway.start(port: port)
            idle.cancel()
        }
        #expect(try await exchange(port: port, host: "x.test", headers: "").hasPrefix("HTTP/1.1 404"))
        let cycle: [GatewayRuntimeState] = [.starting, .running(port: port)]
        let expected = cycle + Array(repeating: [.stopped] + cycle, count: 5).flatMap { $0 }
        for _ in 0..<200 where await states.values.count < expected.count {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(await states.values == expected)
    }

    @Test(.timeLimit(.minutes(1)))
    func httpsServesPausedPageAndHTTPRedirectsToIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ovo-https-\(UUID())", isDirectory: true)
        let manager = LocalCertificateManager(rootDirectory: root, keychainService: "dev.ovo.tests.\(UUID())")
        defer {
            try? manager.deleteLocalMaterial()
            try? FileManager.default.removeItem(at: root)
        }
        try manager.createRootIfNeeded()
        let paused = GatewayRule(domain: "docs.test", targetPort: 1, scheme: .https, isEnabled: false)
        let studio = GatewayRule(domain: "studio.test", targetPort: try unusedPort(), scheme: .https)
        let domains = GatewayPlan.certificateDomains(rules: [paused, studio], isCertificateTrusted: true)
        let identity = try manager.makeServerIdentity(domains: domains.sorted())
        let httpsPort = try unusedPort()
        let running = try await RunningGateway(rules: [paused, studio], httpsPort: httpsPort, identity: identity)
        defer { running.gateway.stop() }

        let redirect = try await exchange(port: running.port, host: "studio.test", path: "/a?b=1", headers: Self.page)
        #expect(redirect.hasPrefix("HTTP/1.1 307"))
        #expect(redirect.contains("Location: https://studio.test/a?b=1\r\n"))

        let rootPath = manager.rootCertificateURL.path
        #expect(try await curl("docs.test", port: httpsPort, root: rootPath).contains("docs.test 已暂停"))
        #expect(try await curl("studio.test", port: httpsPort, root: rootPath).contains("studio.test 在等你的服务"))
    }

    @Test(.timeLimit(.minutes(1)))
    func changingTheCertificateKeepsOpenConnections() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ovo-swap-\(UUID())", isDirectory: true)
        let manager = LocalCertificateManager(rootDirectory: root, keychainService: "dev.ovo.tests.\(UUID())")
        defer {
            try? manager.deleteLocalMaterial()
            try? FileManager.default.removeItem(at: root)
        }
        try manager.createRootIfNeeded()
        let service = try SmallHTTPService(port: try unusedPort(), secondPartDelay: 2.5)
        try await service.start()
        defer { service.stop() }
        let studio = GatewayRule(domain: "studio.test", targetPort: service.port, scheme: .https)
        let added = GatewayRule(domain: "added.test", targetPort: 1, scheme: .https, isEnabled: false)
        let httpsPort = try unusedPort()
        let running = try await RunningGateway(
            rules: [studio, added], httpsPort: httpsPort, identity: try manager.makeServerIdentity(domains: ["studio.test"])
        )
        defer { running.gateway.stop() }

        let rootPath = manager.rootCertificateURL.path
        let slow = Task { try await curl("studio.test", port: httpsPort, root: rootPath) }
        try await Task.sleep(nanoseconds: 700_000_000)
        #expect(try await curl("added.test", port: httpsPort, root: rootPath).contains("added.test 已暂停") == false)

        let identity = try manager.makeServerIdentity(domains: ["studio.test", "added.test"])
        let swapStarted = Date()
        try await running.gateway.updateHTTPS(port: httpsPort, tlsIdentity: identity)
        #expect(Date().timeIntervalSince(swapStarted) < 1)
        #expect(try await curl("added.test", port: httpsPort, root: rootPath).contains("added.test 已暂停"))
        #expect(service.hasSentSecondPart == false)
        #expect(try await slow.value.contains("hello from service"))
    }

    @Test(.timeLimit(.minutes(1)))
    func failedCertificateChangeKeepsHTTPRunning() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ovo-swap-fail-\(UUID())", isDirectory: true)
        let manager = LocalCertificateManager(rootDirectory: root, keychainService: "dev.ovo.tests.\(UUID())")
        defer {
            try? manager.deleteLocalMaterial()
            try? FileManager.default.removeItem(at: root)
        }
        try manager.createRootIfNeeded()
        let identity = try manager.makeServerIdentity(domains: ["studio.test"])
        let blocker = try SmallHTTPService(port: try unusedPort())
        try await blocker.start()
        defer { blocker.stop() }
        let running = try await RunningGateway(rules: [])
        await #expect(throws: (any Error).self) {
            try await running.gateway.updateHTTPS(port: blocker.port, tlsIdentity: identity)
        }
        #expect(try await exchange(port: running.port, host: "x.test", headers: "").hasPrefix("HTTP/1.1 404"))
        running.gateway.stop()
        await #expect(throws: (any Error).self) {
            try await running.gateway.updateHTTPS(port: try unusedPort(), tlsIdentity: identity)
        }
    }
}

private actor StateLog {
    private(set) var values: [GatewayRuntimeState] = []
    func append(_ state: GatewayRuntimeState) { values.append(state) }
}

private struct RunningGateway {
    let gateway: HTTPGateway
    let port: UInt16

    init(rules: [GatewayRule], httpsPort: UInt16? = nil, identity: GatewayTLSIdentity? = nil) async throws {
        port = try unusedPort()
        gateway = HTTPGateway(
            ruleLookup: { host, scheme in rules.first { $0.domain == host && $0.scheme == scheme } },
            recordSink: { _ in }
        )
        try await gateway.start(httpPort: port, httpsPort: httpsPort, tlsIdentity: identity)
    }
}

private final class SmallHTTPService: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "dev.ovo.tests.small-service")
    private let secondPartDelay: TimeInterval
    private var didSendSecondPart = false
    let port: UInt16

    var hasSentSecondPart: Bool { queue.sync { didSendSecondPart } }

    init(port: UInt16, secondPartDelay: TimeInterval = 0) throws {
        self.port = port
        self.secondPartDelay = secondPartDelay
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!)
        listener = try NWListener(using: parameters)
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: continuation.resume()
                case let .failed(error): continuation.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { [self] connection in
                connection.start(queue: queue)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] _, _, _, _ in
                    let body = "hello from service"
                    connection.send(
                        content: Data("HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\nhello ".utf8),
                        completion: .contentProcessed { _ in }
                    )
                    queue.asyncAfter(deadline: .now() + secondPartDelay) { [self] in
                        didSendSecondPart = true
                        connection.send(content: Data("from service".utf8), isComplete: true, completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                    }
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }
}

/// curl checks the certificate chain and names against the given test root only.
private func curl(_ host: String, port: UInt16, root: String) async throws -> String {
    try await Task.detached {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = ["-sS", "-i", "--max-time", "10", "--cacert", root,
                             "--resolve", "\(host):\(port):127.0.0.1", "-H", "Accept: text/html",
                             "https://\(host):\(port)/"]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }.value
}

private func loopback(_ port: UInt16) -> sockaddr_in {
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    return address
}

private func unusedPort() throws -> UInt16 {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw POSIXError(.ENOTSOCK) }
    defer { Darwin.close(descriptor) }
    var address = loopback(0)
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let result = withUnsafeMutablePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.bind(descriptor, $0, length) == 0 ? getsockname(descriptor, $0, &length) : -1
        }
    }
    guard result == 0 else { throw POSIXError(.EADDRNOTAVAIL) }
    return UInt16(bigEndian: address.sin_port)
}

func exchange(port: UInt16, host: String, path: String = "/", headers: String) async throws -> String {
    try await Task.detached {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.ENOTSOCK) }
        defer { Darwin.close(descriptor) }
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = loopback(port)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { throw POSIXError(.ECONNREFUSED) }
        let request = [UInt8]("GET \(path) HTTP/1.1\r\nHost: \(host)\r\n\(headers)Connection: close\r\n\r\n".utf8)
        guard Darwin.send(descriptor, request, request.count, 0) == request.count else { throw POSIXError(.EIO) }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 8_192)
        while true {
            let count = Darwin.recv(descriptor, &buffer, buffer.count, 0)
            guard count >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            if count == 0 { break }
            result.append(buffer, count: count)
        }
        return String(decoding: result, as: UTF8.self)
    }.value
}
