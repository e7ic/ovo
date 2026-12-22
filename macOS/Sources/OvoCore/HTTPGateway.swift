import Foundation
import Network
import Security

public enum GatewayRuntimeState: Equatable, Sendable {
    case stopped
    case starting
    case running(port: UInt16)
    case failed(message: String)
}

public enum GatewayRuntimeError: LocalizedError, Sendable {
    case alreadyRunning
    case invalidPort(UInt16)
    case missingTLSIdentity
    case listenerFailed(String)
    case notRunning

    public var errorDescription: String? {
        switch self {
        case .alreadyRunning:
            "网关已经在运行"
        case let .invalidPort(port):
            "无效监听端口：\(port)"
        case .missingTLSIdentity:
            "HTTPS 入口缺少服务证书"
        case let .listenerFailed(message):
            message
        case .notRunning:
            "网关没有运行"
        }
    }
}

public final class HTTPGateway: @unchecked Sendable {
    /// Returns the site for an address. A paused site is returned too, so the
    /// gateway can say that it is paused instead of reporting an unknown address.
    public typealias RuleLookup = @Sendable (
        _ host: String,
        _ scheme: GatewayScheme
    ) async -> GatewayRule?
    public enum Target: Equatable, Sendable {
        case address(host: String, port: UInt16)
        case notRunning(label: String)
        case ambiguous(ports: [UInt16])
    }
    /// Resolves the service behind an enabled site for each new connection.
    public typealias TargetLookup = @Sendable (_ rule: GatewayRule) async -> Target
    public typealias RecordSink = @Sendable (_ record: TrafficRecord) async -> Void
    public typealias StateSink = @Sendable (_ state: GatewayRuntimeState) async -> Void

    private struct ListenerConfiguration {
        let scheme: GatewayScheme
        let port: UInt16
        let parameters: NWParameters
    }

    private let queue = DispatchQueue(label: "dev.ovo.gateway", qos: .userInitiated)
    private let lock = NSLock()
    private let ruleLookup: RuleLookup
    private let targetLookup: TargetLookup
    private let recordSink: RecordSink
    private let stateUpdates: AsyncStream<GatewayRuntimeState>.Continuation
    private struct ActiveListener {
        let scheme: GatewayScheme
        let listener: NWListener
        /// Completes when the port is free again. Cancelling is asynchronous.
        let released: DispatchGroup

        func start(queue: DispatchQueue) {
            released.enter()
            listener.start(queue: queue)
        }
    }

    private var listeners: [ActiveListener] = []
    private var closingListeners: [DispatchGroup] = []
    private var activeConnections: [UUID: HTTPConnectionBridge] = [:]
    private var retainedTLSIdentity: GatewayTLSIdentity?
    private var options = GatewayOptions()
    private var nextSequence: Int64 = 0

    public init(
        ruleLookup: @escaping RuleLookup,
        targetLookup: @escaping TargetLookup = { .address(host: $0.targetHost, port: $0.targetPort) },
        recordSink: @escaping RecordSink,
        stateSink: @escaping StateSink = { _ in }
    ) {
        self.ruleLookup = ruleLookup
        self.targetLookup = targetLookup
        self.recordSink = recordSink
        // One consumer delivers states in order. Separate tasks could report an old
        // `.stopped` after the `.running` of a quick restart.
        let (states, updates) = AsyncStream.makeStream(of: GatewayRuntimeState.self)
        stateUpdates = updates
        Task {
            for await state in states { await stateSink(state) }
        }
    }

    deinit {
        stateUpdates.finish()
    }

    public func updateOptions(_ options: GatewayOptions) {
        lock.withLock {
            self.options = options
        }
    }

    public func start(port: UInt16 = 80) async throws {
        try await start(httpPort: port, httpsPort: nil, tlsIdentity: nil)
    }

    public func start(
        httpPort: UInt16,
        httpsPort: UInt16?,
        tlsIdentity: GatewayTLSIdentity?
    ) async throws {
        if lock.withLock({ listeners.isEmpty }) { await waitForReleasedPorts() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let configurations: [ListenerConfiguration]
            do {
                configurations = try makeConfigurations(
                    httpPort: httpPort,
                    httpsPort: httpsPort,
                    tlsIdentity: tlsIdentity
                )
            } catch {
                continuation.resume(throwing: error)
                return
            }

            let canStart = lock.withLock { listeners.isEmpty }
            guard canStart else {
                continuation.resume(throwing: GatewayRuntimeError.alreadyRunning)
                return
            }

            stateUpdates.yield(.starting)
            let startGate = MultiListenerStartGate(expectedReadyCount: configurations.count)

            do {
                let newListeners = try configurations.map { configuration in
                    try makeListener(configuration) { [weak self] state, listener in
                        guard let self else { return }
                        switch state {
                        case .ready:
                            if startGate.markReady() {
                                let actualHTTPPort = self.lock.withLock {
                                    self.listeners.first?.listener.port?.rawValue ?? httpPort
                                }
                                self.stateUpdates.yield(.running(port: actualHTTPPort))
                                startGate.resume(continuation, result: .success(()))
                            }
                        case let .failed(error):
                            let message = Self.failureMessage(error, configuration: configuration, listener: listener)
                            self.stop()
                            self.stateUpdates.yield(.failed(message: message))
                            startGate.resume(
                                continuation,
                                result: .failure(GatewayRuntimeError.listenerFailed(message))
                            )
                        default:
                            break
                        }
                    }
                }

                lock.withLock {
                    listeners = newListeners
                    retainedTLSIdentity = tlsIdentity
                }
                newListeners.forEach { $0.start(queue: queue) }
            } catch {
                lock.withLock {
                    listeners = []
                    retainedTLSIdentity = nil
                }
                continuation.resume(throwing: error)
            }
        }
    }

    public func stop() {
        let current = lock.withLock { () -> ([ActiveListener], [HTTPConnectionBridge]) in
            let value = (listeners, Array(activeConnections.values))
            closingListeners += listeners.map(\.released)
            listeners = []
            activeConnections = [:]
            retainedTLSIdentity = nil
            return value
        }
        current.0.forEach { $0.listener.cancel() }
        current.1.forEach { $0.cancel() }
        stateUpdates.yield(.stopped)
    }

    /// A restart on the same port fails while the previous listener is closing.
    private func waitForReleasedPorts() async {
        let closing = lock.withLock { () -> [DispatchGroup] in
            defer { closingListeners = [] }
            return closingListeners
        }
        for released in closing {
            let gate = MultiListenerStartGate(expectedReadyCount: 1)
            try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                released.notify(queue: queue) { gate.resume(continuation, result: .success(())) }
                queue.asyncAfter(deadline: .now() + 2) { gate.resume(continuation, result: .success(())) }
            }
        }
    }

    /// Changes the HTTPS certificate, or adds HTTPS, while the gateway keeps running.
    /// Connections that are already open, including WebSockets, stay open.
    public func updateHTTPS(port: UInt16, tlsIdentity: GatewayTLSIdentity) async throws {
        let (previous, previousIdentity, isRunning) = lock.withLock {
            () -> (ActiveListener?, GatewayTLSIdentity?, Bool) in
            let index = listeners.firstIndex { $0.scheme == .https }
            let value = (index.map { listeners[$0] }, retainedTLSIdentity, !listeners.isEmpty)
            if let index { closingListeners.append(listeners.remove(at: index).released) }
            return value
        }
        guard isRunning else { throw GatewayRuntimeError.notRunning }
        previous?.listener.cancel()
        await waitForReleasedPorts()
        do {
            try await openHTTPS(port: port, tlsIdentity: tlsIdentity)
        } catch {
            // Sites that worked before must not lose HTTPS because of the change.
            await waitForReleasedPorts()
            if previous != nil, let previousIdentity {
                try? await openHTTPS(port: port, tlsIdentity: previousIdentity)
            }
            throw error
        }
    }

    private func openHTTPS(port: UInt16, tlsIdentity: GatewayTLSIdentity) async throws {
        let configuration = ListenerConfiguration(
            scheme: .https,
            port: port,
            parameters: try listenerParameters(port: port, tlsIdentity: tlsIdentity)
        )
        let gate = MultiListenerStartGate(expectedReadyCount: 1)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            do {
                let active = try makeListener(configuration) { [weak self] state, listener in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        gate.resume(continuation, result: .success(()))
                    case let .failed(error):
                        let message = Self.failureMessage(error, configuration: configuration, listener: listener)
                        let failure = GatewayRuntimeError.listenerFailed(message)
                        if gate.resume(continuation, result: .failure(failure)) {
                            self.discardHTTPSListener()
                        } else {
                            self.stop()
                            self.stateUpdates.yield(.failed(message: message))
                        }
                    default:
                        break
                    }
                }
                let isStillRunning = lock.withLock { () -> Bool in
                    guard !listeners.isEmpty else { return false }
                    listeners.append(active)
                    retainedTLSIdentity = tlsIdentity
                    return true
                }
                guard isStillRunning else { throw GatewayRuntimeError.notRunning }
                active.start(queue: queue)
            } catch {
                gate.resume(continuation, result: .failure(error))
            }
        }
    }

    private func discardHTTPSListener() {
        let discarded = lock.withLock { () -> ActiveListener? in
            guard let index = listeners.firstIndex(where: { $0.scheme == .https }) else { return nil }
            retainedTLSIdentity = nil
            closingListeners.append(listeners[index].released)
            return listeners.remove(at: index)
        }
        discarded?.listener.cancel()
    }

    private func makeListener(
        _ configuration: ListenerConfiguration,
        onState: @escaping @Sendable (NWListener.State, NWListener?) -> Void
    ) throws -> ActiveListener {
        let listener = try NWListener(using: configuration.parameters)
        let released = DispatchGroup()
        listener.stateUpdateHandler = { [weak listener] state in
            if case .cancelled = state { released.leave() }
            onState(state, listener)
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection, scheme: configuration.scheme)
        }
        return ActiveListener(scheme: configuration.scheme, listener: listener, released: released)
    }

    private static func failureMessage(
        _ error: NWError,
        configuration: ListenerConfiguration,
        listener: NWListener?
    ) -> String {
        let port = configuration.port == 0 ? listener?.port?.rawValue ?? 0 : configuration.port
        return friendlyListenerMessage(error: error, port: port)
    }

    private func makeConfigurations(
        httpPort: UInt16,
        httpsPort: UInt16?,
        tlsIdentity: GatewayTLSIdentity?
    ) throws -> [ListenerConfiguration] {
        var configurations = [
            ListenerConfiguration(
                scheme: .http,
                port: httpPort,
                parameters: try listenerParameters(port: httpPort, tlsIdentity: nil)
            ),
        ]

        if let httpsPort {
            guard let tlsIdentity else { throw GatewayRuntimeError.missingTLSIdentity }
            configurations.append(
                ListenerConfiguration(
                    scheme: .https,
                    port: httpsPort,
                    parameters: try listenerParameters(port: httpsPort, tlsIdentity: tlsIdentity)
                )
            )
        }
        return configurations
    }

    private func listenerParameters(
        port: UInt16,
        tlsIdentity: GatewayTLSIdentity?
    ) throws -> NWParameters {
        let endpointPort: NWEndpoint.Port
        if port == 0 {
            endpointPort = .any
        } else if let value = NWEndpoint.Port(rawValue: port) {
            endpointPort = value
        } else {
            throw GatewayRuntimeError.invalidPort(port)
        }

        let parameters: NWParameters
        if let tlsIdentity {
            let tlsOptions = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(
                tlsOptions.securityProtocolOptions,
                tlsIdentity.value
            )
            parameters = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        } else {
            parameters = .tcp
        }
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.loopback),
            port: endpointPort
        )
        return parameters
    }

    private func handle(_ client: NWConnection, scheme: GatewayScheme) {
        let (sequence, currentOptions, servesHTTPS): (Int64, GatewayOptions, Bool) = lock.withLock {
            nextSequence += 1
            return (nextSequence, options, retainedTLSIdentity != nil)
        }
        let connectionID = UUID()
        let bridge = HTTPConnectionBridge(
            sequence: sequence,
            scheme: scheme,
            client: client,
            queue: queue,
            options: currentOptions,
            servesHTTPS: servesHTTPS,
            ruleLookup: ruleLookup,
            targetLookup: targetLookup,
            recordSink: recordSink,
            completionSink: { [weak self] in
                self?.removeConnection(connectionID)
            }
        )
        lock.withLock { activeConnections[connectionID] = bridge }
        bridge.start()
    }

    private func removeConnection(_ id: UUID) {
        lock.withLock { activeConnections[id] = nil }
    }

    private static func friendlyListenerMessage(error: NWError, port: UInt16) -> String {
        if case let .posix(code) = error, code == .EACCES || code == .EPERM {
            return "端口 \(port) 需要授权。请安装并启用 OVO 端口服务。"
        }
        if case let .posix(code) = error, code == .EADDRINUSE {
            return "端口 \(port) 已被其他应用占用。"
        }
        return "无法监听端口 \(port)：\(error.localizedDescription)"
    }
}

private final class HTTPConnectionBridge: @unchecked Sendable {
    private static let connectionTimeoutSeconds = 5
    private static let maximumHeadBytes = 64 * 1_024
    private static let headSeparator = Data("\r\n\r\n".utf8)

    private let sequence: Int64
    private let scheme: GatewayScheme
    private let client: NWConnection
    private let queue: DispatchQueue
    private let options: GatewayOptions
    private let servesHTTPS: Bool
    private let ruleLookup: HTTPGateway.RuleLookup
    private let targetLookup: HTTPGateway.TargetLookup
    private let recordSink: HTTPGateway.RecordSink
    private let completionSink: @Sendable () -> Void
    private let startedAt = Date()
    private let lock = NSLock()

    private var upstream: NWConnection?
    private var isUpstreamConnected = false
    private var requestData = Data()
    private var responseData = Data()
    private var responseHeadBuffer = Data()
    private var parsedRequest: ParsedHTTPRequestHead?
    private var matchedRule: GatewayRule?
    private var uploadedBytes: Int64 = 0
    private var downloadedBytes: Int64 = 0
    private var didForwardResponseHead = false
    private var didFinish = false

    init(
        sequence: Int64,
        scheme: GatewayScheme,
        client: NWConnection,
        queue: DispatchQueue,
        options: GatewayOptions,
        servesHTTPS: Bool,
        ruleLookup: @escaping HTTPGateway.RuleLookup,
        targetLookup: @escaping HTTPGateway.TargetLookup,
        recordSink: @escaping HTTPGateway.RecordSink,
        completionSink: @escaping @Sendable () -> Void
    ) {
        self.sequence = sequence
        self.scheme = scheme
        self.client = client
        self.queue = queue
        self.options = options
        self.servesHTTPS = servesHTTPS
        self.ruleLookup = ruleLookup
        self.targetLookup = targetLookup
        self.recordSink = recordSink
        self.completionSink = completionSink
    }

    func start() {
        client.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case let .failed(error) = state {
                self.finish(error: error.localizedDescription)
            }
        }
        client.start(queue: queue)
        receiveRequestHead()
    }

    func cancel() {
        finish(error: "Gateway stopped")
    }

    private func receiveRequestHead() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1_024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.requestData.append(data)
                self.uploadedBytes += Int64(data.count)
            }
            if let error {
                self.finish(error: error.localizedDescription)
                return
            }

            do {
                let parsed = try HTTPMessageParser.request(from: self.requestData)
                self.parsedRequest = parsed
                Task { await self.route(parsed) }
            } catch HTTPMessageParserError.incompleteHead {
                if self.requestData.count >= Self.maximumHeadBytes {
                    self.reject(status: 431, message: "Request headers are too large")
                } else if isComplete {
                    self.reject(status: 400, message: "Incomplete HTTP request")
                } else {
                    self.receiveRequestHead()
                }
            } catch {
                self.reject(status: 400, message: "Invalid HTTP request")
            }
        }
    }

    private func route(_ parsed: ParsedHTTPRequestHead) async {
        let rule = await ruleLookup(parsed.host, scheme)
        // Someone who types the bare address over HTTP should still reach an HTTPS site.
        let secureRule = rule == nil && scheme == .http ? await ruleLookup(parsed.host, .https) : nil
        let target: HTTPGateway.Target? = if let rule, rule.isEnabled { await targetLookup(rule) } else { nil }
        queue.async { [self] in
            if let rule {
                connectUpstream(parsed: parsed, rule: rule, target: target)
            } else if let secureRule {
                matchedRule = secureRule
                if !secureRule.isEnabled {
                    respond(with: .paused(host: parsed.host), to: parsed)
                } else if servesHTTPS {
                    redirectToHTTPS(parsed)
                } else {
                    respond(with: .unknown(host: parsed.host), to: parsed)
                }
            } else {
                respond(with: .unknown(host: parsed.host), to: parsed)
            }
        }
    }

    private func connectUpstream(parsed: ParsedHTTPRequestHead, rule: GatewayRule, target: HTTPGateway.Target?) {
        matchedRule = rule
        guard rule.isEnabled, let target else {
            respond(with: .paused(host: parsed.host), to: parsed)
            return
        }

        if options.corsOverrideEnabled, parsed.method.uppercased() == "OPTIONS" {
            respondToCORSPreflight()
            return
        }

        let targetHost: String
        let targetPort: UInt16
        switch target {
        case let .address(host, port):
            (targetHost, targetPort) = (host, port)
        case let .notRunning(label):
            respond(with: .waiting(host: parsed.host, target: label), to: parsed)
            return
        case let .ambiguous(ports):
            respond(with: .choosePort(host: parsed.host, ports: ports), to: parsed)
            return
        }
        guard let port = NWEndpoint.Port(rawValue: targetPort) else {
            reject(status: 502, message: "Invalid target port")
            return
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.connectionTimeout = Self.connectionTimeoutSeconds
        let connection = NWConnection(
            host: NWEndpoint.Host(targetHost),
            port: port,
            using: NWParameters(tls: nil, tcp: tcpOptions)
        )
        upstream = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .ready:
                self.isUpstreamConnected = true
                let request = parsed.isProtocolUpgrade
                    ? self.requestData
                    : HTTPMessageParser.replacingConnectionWithClose(in: self.requestData)
                connection.send(content: request, completion: .contentProcessed { error in
                    if let error {
                        self.finish(error: error.localizedDescription)
                        return
                    }
                    self.relayClientToUpstream()
                    self.relayUpstreamToClient()
                })
            case let .failed(error) where self.isUpstreamConnected:
                // The response may already be under way, so nothing can be added to it.
                self.finish(error: error.localizedDescription)
            case .waiting where !self.isUpstreamConnected, .failed:
                // A refused connection is reported as `.waiting`, and Network.framework
                // would keep it there while the browser spins.
                connection.stateUpdateHandler = nil
                connection.cancel()
                self.respond(
                    with: .waiting(host: parsed.host, target: "\(targetHost):\(targetPort)"),
                    to: parsed
                )
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func relayClientToUpstream() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1_024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.uploadedBytes += Int64(data.count)
                self.appendCaptured(data, to: &self.requestData)
                self.upstream?.send(content: data, completion: .contentProcessed { sendError in
                    if let sendError {
                        self.finish(error: sendError.localizedDescription)
                    } else if !isComplete {
                        self.relayClientToUpstream()
                    }
                })
            } else if !isComplete, error == nil {
                self.relayClientToUpstream()
            }
            if let error {
                self.finish(error: error.localizedDescription)
            }
        }
    }

    private func relayUpstreamToClient() {
        upstream?.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1_024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                self.finish(error: error.localizedDescription)
                return
            }

            let outgoing = self.prepareResponseData(data ?? Data(), isComplete: isComplete)
            guard !outgoing.isEmpty else {
                if isComplete {
                    self.finish(error: nil)
                } else {
                    self.relayUpstreamToClient()
                }
                return
            }

            self.downloadedBytes += Int64(outgoing.count)
            self.appendCaptured(outgoing, to: &self.responseData)
            self.client.send(content: outgoing, completion: .contentProcessed { sendError in
                if let sendError {
                    self.finish(error: sendError.localizedDescription)
                } else if isComplete {
                    self.finish(error: nil)
                } else {
                    self.relayUpstreamToClient()
                }
            })
        }
    }

    private func prepareResponseData(_ data: Data, isComplete: Bool) -> Data {
        guard options.corsOverrideEnabled, !didForwardResponseHead else { return data }
        responseHeadBuffer.append(data)

        if let separatorRange = responseHeadBuffer.range(of: Self.headSeparator) {
            didForwardResponseHead = true
            let rawHead = responseHeadBuffer[..<separatorRange.lowerBound]
            let body = responseHeadBuffer[separatorRange.upperBound...]
            guard let head = String(data: rawHead, encoding: .isoLatin1) else {
                defer { responseHeadBuffer.removeAll(keepingCapacity: false) }
                return responseHeadBuffer
            }

            var lines = head.components(separatedBy: "\r\n")
            lines.removeAll { line in
                let name = line.split(separator: ":", maxSplits: 1).first?.lowercased() ?? ""
                return name == "access-control-allow-origin"
                    || name == "access-control-allow-headers"
                    || name == "access-control-allow-methods"
                    || name == "access-control-allow-credentials"
            }
            lines.append("Access-Control-Allow-Origin: *")
            lines.append("Access-Control-Allow-Headers: *")
            lines.append("Access-Control-Allow-Methods: GET, POST, PUT, PATCH, DELETE, OPTIONS")

            var rewritten = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
            rewritten.append(body)
            responseHeadBuffer.removeAll(keepingCapacity: false)
            return rewritten
        }

        if responseHeadBuffer.count >= Self.maximumHeadBytes || isComplete {
            didForwardResponseHead = true
            let buffered = responseHeadBuffer
            responseHeadBuffer.removeAll(keepingCapacity: false)
            return buffered
        }
        return Data()
    }

    private func reject(status: Int, message: String) {
        let body = "OVO Gateway\n\(message)\n"
        let response = "HTTP/1.1 \(status) Error\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        sendFinalResponse(Data(response.utf8), error: message)
    }

    private func respond(with page: GatewayStatusPage, to request: ParsedHTTPRequestHead) {
        sendFinalResponse(page.response(to: request), error: page.title)
    }

    private func redirectToHTTPS(_ request: ParsedHTTPRequestHead) {
        let path = request.path.hasPrefix("/") ? request.path : "/"
        let response = "HTTP/1.1 307 Temporary Redirect\r\nLocation: https://\(request.host)\(path)\r\nContent-Length: 0\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        sendFinalResponse(Data(response.utf8), error: nil)
    }

    private func sendFinalResponse(_ data: Data, error: String?) {
        responseData = data
        downloadedBytes = Int64(data.count)
        client.send(content: data, completion: .contentProcessed { [weak self] _ in
            self?.finish(error: error)
        })
    }

    private func respondToCORSPreflight() {
        let response = """
        HTTP/1.1 204 No Content\r
        Access-Control-Allow-Origin: *\r
        Access-Control-Allow-Headers: *\r
        Access-Control-Allow-Methods: GET, POST, PUT, PATCH, DELETE, OPTIONS\r
        Content-Length: 0\r
        Connection: close\r
        \r

        """
        let data = Data(response.utf8)
        responseData = data
        downloadedBytes = Int64(data.count)
        client.send(content: data, completion: .contentProcessed { [weak self] error in
            self?.finish(error: error?.localizedDescription)
        })
    }

    private func appendCaptured(_ data: Data, to buffer: inout Data) {
        let maximum = options.maximumCapturedBodyBytes + Self.maximumHeadBytes
        let remaining = max(0, maximum - buffer.count)
        if remaining > 0 {
            buffer.append(data.prefix(remaining))
        }
    }

    private func finish(error: String?) {
        let shouldFinish = lock.withLock {
            guard !didFinish else { return false }
            didFinish = true
            return true
        }
        guard shouldFinish else { return }

        client.cancel()
        upstream?.cancel()
        let record = makeRecord(error: error)
        Task { await recordSink(record) }
        completionSink()
    }

    private func makeRecord(error: String?) -> TrafficRecord {
        let parsed = parsedRequest
        let rule = matchedRule
        let requestHeadBytes = parsed?.headByteCount ?? 0
        let requestBodyData = requestData.dropFirst(min(requestHeadBytes, requestData.count))
        let response = try? HTTPMessageParser.response(from: responseData)
        let responseHeadBytes = response?.headByteCount ?? 0
        let responseBodyData = responseData.dropFirst(min(responseHeadBytes, responseData.count))

        let requestSnapshot = HTTPRequestSnapshot(
            method: parsed?.method ?? "UNKNOWN",
            path: parsed?.path ?? "/",
            version: parsed?.version ?? "HTTP/1.1",
            headers: parsed?.headers ?? [],
            queryItems: parsed?.queryItems ?? [],
            body: MessageBody(
                text: String(data: requestBodyData, encoding: .utf8) ?? "",
                mimeType: parsed?.headers.first(where: { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame })?.value,
                capturedByteCount: Int64(requestBodyData.count),
                totalByteCount: max(0, uploadedBytes - Int64(requestHeadBytes)),
                isTruncated: uploadedBytes - Int64(requestHeadBytes) > Int64(requestBodyData.count)
            ),
            rawHead: HTTPMessageParser.rawHead(from: requestData, byteCount: requestHeadBytes)
        )

        let responseSnapshot = response.map {
            HTTPResponseSnapshot(
                statusCode: $0.statusCode,
                reasonPhrase: $0.reasonPhrase,
                version: $0.version,
                headers: $0.headers,
                body: MessageBody(
                    text: String(data: responseBodyData, encoding: .utf8) ?? "",
                    mimeType: $0.headers.first(where: { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame })?.value,
                    capturedByteCount: Int64(responseBodyData.count),
                    totalByteCount: max(0, downloadedBytes - Int64(responseHeadBytes)),
                    isTruncated: downloadedBytes - Int64(responseHeadBytes) > Int64(responseBodyData.count)
                ),
                rawHead: HTTPMessageParser.rawHead(from: responseData, byteCount: responseHeadBytes)
            )
        }

        return TrafficRecord(
            sequence: sequence,
            startedAt: startedAt,
            scheme: scheme,
            host: parsed?.host ?? "未知域名",
            targetHost: rule?.targetHost ?? "",
            targetPort: rule?.targetPort ?? 0,
            request: requestSnapshot,
            response: responseSnapshot,
            durationMilliseconds: max(0, Int(Date().timeIntervalSince(startedAt) * 1_000)),
            uploadedByteCount: uploadedBytes,
            downloadedByteCount: downloadedBytes,
            matchedRuleID: rule?.id,
            state: error == nil ? .complete : .failed,
            errorDescription: error
        )
    }
}

private extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

private final class MultiListenerStartGate: @unchecked Sendable {
    private let expectedReadyCount: Int
    private let lock = NSLock()
    private var readyCount = 0
    private var isResolved = false

    init(expectedReadyCount: Int) {
        self.expectedReadyCount = expectedReadyCount
    }

    func markReady() -> Bool {
        lock.withLock {
            guard !isResolved else { return false }
            readyCount += 1
            return readyCount == expectedReadyCount
        }
    }

    @discardableResult
    func resume(
        _ continuation: CheckedContinuation<Void, Error>,
        result: Result<Void, Error>
    ) -> Bool {
        let shouldResume = lock.withLock {
            guard !isResolved else { return false }
            isResolved = true
            return true
        }
        if shouldResume { continuation.resume(with: result) }
        return shouldResume
    }
}
