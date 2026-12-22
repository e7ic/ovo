import Darwin
import Foundation
import Network
import Testing
@testable import OvoCore

@Test
func rulesNormalizeDomainsAndRespectProtocol() {
    let rule = GatewayRule(
        domain: " API.Dev.Test. ",
        targetPort: 3_000,
        scheme: .http
    )

    #expect(rule.domain == "api.dev.test")
    #expect(rule.matches(host: "API.DEV.TEST", scheme: .http))
    #expect(!rule.matches(host: "api.dev.test", scheme: .https))
}

@Test
func hostsParserPreservesManagedBlockOwnership() {
    let content = """
    127.0.0.1 localhost
    # OVO BEGIN
    127.0.0.1 api.dev.test assets.dev.test
    # OVO END
    ::1 localhost
    """

    let entries = HostsFileReader.parse(content)

    #expect(entries.count == 3)
    #expect(entries[1].isManagedByOvo)
    #expect(entries[1].hostnames == ["api.dev.test", "assets.dev.test"])
    #expect(!entries[2].isManagedByOvo)
}

@Test
func hostsReplacementOnlyChangesManagedBlock() {
    let content = """
    127.0.0.1 localhost
    # retained comment
    # OVO BEGIN
    127.0.0.1 old.dev.test
    # OVO END
    ::1 localhost
    """
    let rules = [
        GatewayRule(domain: "api.dev.test", targetPort: 3_000, scheme: .http),
        GatewayRule(domain: "secure.dev.test", targetPort: 8_443, scheme: .https),
    ]

    let replacement = HostsFileReader.replacingManagedBlock(in: content, rules: rules)

    #expect(replacement.contains("# retained comment"))
    #expect(replacement.contains("::1 localhost"))
    #expect(!replacement.contains("old.dev.test"))
    #expect(replacement.contains("127.0.0.1 api.dev.test"))
    #expect(replacement.contains("127.0.0.1 secure.dev.test"))
}

@Test
func requestParserExtractsHeadersHostAndQuery() throws {
    let request = Data((
        "GET /v1/users?page=1&limit=20 HTTP/1.1\r\n"
            + "Host: api.dev.test\r\n"
            + "Authorization: Bearer token\r\n"
            + "\r\n"
    ).utf8)

    let parsed = try HTTPMessageParser.request(from: request)

    #expect(parsed.method == "GET")
    #expect(parsed.host == "api.dev.test")
    #expect(parsed.queryItems.map(\.name) == ["page", "limit"])
    #expect(parsed.headers.first(where: { $0.name == "Authorization" })?.isSensitive == true)
}

@Test
func connectionHeaderIsRewrittenToClose() {
    let request = Data((
        "GET / HTTP/1.1\r\n"
            + "Host: api.dev.test\r\n"
            + "Connection: keep-alive\r\n"
            + "\r\n"
    ).utf8)

    let rewritten = HTTPMessageParser.replacingConnectionWithClose(in: request)
    let value = String(decoding: rewritten, as: UTF8.self)

    #expect(!value.contains("Connection: keep-alive"))
    #expect(value.contains("Connection: close"))
}

@Test
func sessionSaveMovesDataOutOfTemporaryStorage() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ovo-session-tests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let temporary = root.appendingPathComponent("temporary", isDirectory: true)
    let saved = root.appendingPathComponent("saved", isDirectory: true)
    let store = SessionStore(temporaryRoot: temporary, savedRoot: saved)
    let session = CaptureSessionManifest()

    try await store.writeTemporary(session)
    let persisted = try await store.save(session, named: "重要会话")
    let savedSessions = try await store.savedSessions()

    #expect(persisted.isSaved)
    #expect(savedSessions.map(\.name) == ["重要会话"])
    #expect((try? FileManager.default.contentsOfDirectory(atPath: temporary.path).isEmpty) == true)
}

@Test
func certificateManagerBuildsHTTPSIdentity() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ovo-certificate-tests-\(UUID().uuidString)", isDirectory: true)
    let manager = LocalCertificateManager(
        rootDirectory: root,
        keychainService: "dev.ovo.tests.\(UUID().uuidString)"
    )
    defer {
        try? manager.deleteLocalMaterial()
        try? FileManager.default.removeItem(at: root)
    }

    try manager.createRootIfNeeded()
    let identity = try manager.makeServerIdentity(domains: ["api.dev.test"])

    #expect(manager.currentState().isGenerated)
    _ = identity
}

@Test
func gatewayForwardsARealHTTPRequest() async throws {
    let server = try TestHTTPServer()
    let upstreamPort = try await server.start()
    let portProbe = GatewayPortProbe()
    let rule = GatewayRule(
        domain: "api.dev.test",
        targetHost: "127.0.0.1",
        targetPort: upstreamPort,
        scheme: .http
    )
    let gateway = HTTPGateway(
        ruleLookup: { host, scheme in
            rule.matches(host: host, scheme: scheme) ? rule : nil
        },
        recordSink: { _ in },
        stateSink: { state in await portProbe.receive(state) }
    )
    defer {
        gateway.stop()
        server.stop()
    }

    try await gateway.start(port: 0)
    let gatewayPort = await portProbe.port
    let response = try await Task.detached {
        try rawHTTPRequest(port: gatewayPort)
    }.value

    #expect(response.contains("HTTP/1.1 200 OK"))
    #expect(response.contains("{\"ready\":true}"))
}

@Test
func gatewayRelaysWebSocketUpgradeAndFrames() async throws {
    let server = try TestWebSocketServer()
    let upstreamPort = try await server.start()
    let portProbe = GatewayPortProbe()
    let rule = GatewayRule(
        domain: "socket.dev.test",
        targetHost: "127.0.0.1",
        targetPort: upstreamPort,
        scheme: .http
    )
    let gateway = HTTPGateway(
        ruleLookup: { host, scheme in
            rule.matches(host: host, scheme: scheme) ? rule : nil
        },
        recordSink: { _ in },
        stateSink: { state in await portProbe.receive(state) }
    )
    defer {
        gateway.stop()
        server.stop()
    }

    try await gateway.start(port: 0)
    let gatewayPort = await portProbe.port
    let result = try await Task.detached {
        try rawWebSocketRoundTrip(port: gatewayPort, payload: "ping")
    }.value

    #expect(result.handshake.contains("HTTP/1.1 101 Switching Protocols"))
    #expect(result.payload == "ping")
}

private actor GatewayPortProbe {
    private var storedPort: UInt16?
    private var waiters: [CheckedContinuation<UInt16, Never>] = []

    var port: UInt16 {
        get async {
            if let storedPort { return storedPort }
            return await withCheckedContinuation { waiters.append($0) }
        }
    }

    func receive(_ state: GatewayRuntimeState) {
        guard case let .running(port) = state else { return }
        storedPort = port
        waiters.forEach { $0.resume(returning: port) }
        waiters.removeAll()
    }
}

private final class TestHTTPServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.ovo.tests.upstream")
    private let listener: NWListener

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    continuation.resume(returning: listener?.port?.rawValue ?? 0)
                case let .failed(error):
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [queue] connection in
                connection.start(queue: queue)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1_024) { _, _, _, _ in
                    let body = "{\"ready\":true}"
                    let response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                    connection.send(
                        content: Data(response.utf8),
                        isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() }
                    )
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }
}

private final class TestWebSocketServer: @unchecked Sendable {
    private static let separator = Data("\r\n\r\n".utf8)
    private let queue = DispatchQueue(label: "dev.ovo.tests.websocket-upstream")
    private let listener: NWListener

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    continuation.resume(returning: listener?.port?.rawValue ?? 0)
                case let .failed(error):
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { return }
                connection.start(queue: self.queue)
                self.receiveHandshake(from: connection, buffer: Data())
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }

    private func receiveHandshake(from connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1_024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            guard error == nil, !isComplete else {
                connection.cancel()
                return
            }
            guard buffer.range(of: Self.separator) != nil else {
                self.receiveHandshake(from: connection, buffer: buffer)
                return
            }

            let request = String(decoding: buffer, as: UTF8.self).lowercased()
            guard request.contains("connection: upgrade"),
                  request.contains("upgrade: websocket")
            else {
                let response = "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                connection.send(
                    content: Data(response.utf8),
                    isComplete: true,
                    completion: .contentProcessed { _ in connection.cancel() }
                )
                return
            }

            let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] error in
                guard error == nil else {
                    connection.cancel()
                    return
                }
                self?.receiveFrame(from: connection)
            })
        }
    }

    private func receiveFrame(from connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 6, maximumLength: 4_096) { data, _, _, error in
            guard error == nil, let data, data.count >= 6 else {
                connection.cancel()
                return
            }
            let bytes = [UInt8](data)
            let payloadLength = Int(bytes[1] & 0x7F)
            guard bytes[1] & 0x80 != 0,
                  payloadLength <= 125,
                  bytes.count >= 6 + payloadLength
            else {
                connection.cancel()
                return
            }

            let mask = Array(bytes[2..<6])
            let payload = (0..<payloadLength).map { index in
                bytes[6 + index] ^ mask[index % 4]
            }
            let response = Data([0x81, UInt8(payloadLength)] + payload)
            connection.send(
                content: response,
                isComplete: true,
                completion: .contentProcessed { _ in connection.cancel() }
            )
        }
    }
}

private struct WebSocketRoundTripResult: Sendable {
    let handshake: String
    let payload: String
}

private func rawWebSocketRoundTrip(port: UInt16, payload: String) throws -> WebSocketRoundTripResult {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw POSIXError(.ENOTSOCK) }
    defer { Darwin.close(descriptor) }

    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    guard setsockopt(
        descriptor,
        SOL_SOCKET,
        SO_RCVTIMEO,
        &timeout,
        socklen_t(MemoryLayout<timeval>.size)
    ) == 0 else {
        throw POSIXError(.EINVAL)
    }

    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    let connectionResult = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard connectionResult == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ECONNREFUSED)
    }

    let request = "GET /socket HTTP/1.1\r\nHost: socket.dev.test\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n"
    try sendAll(Data(request.utf8), descriptor: descriptor)
    let handshakeData = try receiveUntilHTTPHeadEnds(descriptor: descriptor)
    let handshake = String(decoding: handshakeData, as: UTF8.self)
    guard handshake.contains("HTTP/1.1 101 Switching Protocols") else {
        return WebSocketRoundTripResult(handshake: handshake, payload: "")
    }

    let payloadBytes = [UInt8](payload.utf8)
    guard payloadBytes.count <= 125 else { throw POSIXError(.EMSGSIZE) }
    let mask: [UInt8] = [0x12, 0x34, 0x56, 0x78]
    let masked = payloadBytes.enumerated().map { index, byte in
        byte ^ mask[index % mask.count]
    }
    let frame = Data([0x81, 0x80 | UInt8(payloadBytes.count)] + mask + masked)
    try sendAll(frame, descriptor: descriptor)

    let responseHead = try receiveExactly(2, descriptor: descriptor)
    let responseBytes = [UInt8](responseHead)
    let responseLength = Int(responseBytes[1] & 0x7F)
    let responsePayload = try receiveExactly(responseLength, descriptor: descriptor)
    return WebSocketRoundTripResult(
        handshake: handshake,
        payload: String(decoding: responsePayload, as: UTF8.self)
    )
}

private func sendAll(_ data: Data, descriptor: Int32) throws {
    try data.withUnsafeBytes { bytes in
        guard let baseAddress = bytes.baseAddress else { return }
        var sent = 0
        while sent < bytes.count {
            let count = Darwin.send(descriptor, baseAddress.advanced(by: sent), bytes.count - sent, 0)
            guard count > 0 else { throw POSIXError(.EIO) }
            sent += count
        }
    }
}

private func receiveUntilHTTPHeadEnds(descriptor: Int32) throws -> Data {
    let separator = Data("\r\n\r\n".utf8)
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 1_024)
    while result.range(of: separator) == nil {
        let count = Darwin.recv(descriptor, &buffer, buffer.count, 0)
        guard count > 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ECONNRESET)
        }
        result.append(buffer, count: count)
    }
    return result
}

private func receiveExactly(_ length: Int, descriptor: Int32) throws -> Data {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: max(1, length))
    while result.count < length {
        let count = Darwin.recv(descriptor, &buffer, length - result.count, 0)
        guard count > 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ECONNRESET)
        }
        result.append(buffer, count: count)
    }
    return result
}

private func rawHTTPRequest(port: UInt16) throws -> String {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw POSIXError(.ENOTSOCK) }
    defer { Darwin.close(descriptor) }

    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    let connectionResult = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard connectionResult == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ECONNREFUSED) }

    let request = Data("GET /health HTTP/1.1\r\nHost: api.dev.test\r\nConnection: close\r\n\r\n".utf8)
    try request.withUnsafeBytes { bytes in
        guard let baseAddress = bytes.baseAddress else { return }
        var sent = 0
        while sent < bytes.count {
            let count = Darwin.send(descriptor, baseAddress.advanced(by: sent), bytes.count - sent, 0)
            guard count > 0 else { throw POSIXError(.EIO) }
            sent += count
        }
    }

    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 4_096)
    while true {
        let count = Darwin.recv(descriptor, &buffer, buffer.count, 0)
        if count == 0 { break }
        guard count > 0 else { throw POSIXError(.EIO) }
        result.append(buffer, count: count)
        if String(decoding: result, as: UTF8.self).contains("{\"ready\":true}") {
            break
        }
    }
    return String(decoding: result, as: UTF8.self)
}
