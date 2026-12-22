import Darwin
import Foundation
import Network
import OvoLocalDNS

private final class PortBridgeService: @unchecked Sendable {
    private struct Mapping {
        let external: UInt16
        let internalPort: UInt16
    }

    private let queue = DispatchQueue(label: "dev.ovo.port-service", qos: .userInitiated)
    private var listeners: [NWListener] = []
    private var dnsServer: LocalDNSServer?

    func start() throws {
        let mappings = [
            Mapping(external: 80, internalPort: 9_080),
            Mapping(external: 443, internalPort: 9_443),
        ]

        listeners = try mappings.map { mapping in
            guard let externalPort = NWEndpoint.Port(rawValue: mapping.external) else {
                throw PortServiceError.invalidPort(mapping.external)
            }
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(
                host: .ipv4(.loopback),
                port: externalPort
            )
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { state in
                switch state {
                case let .failed(error):
                    fputs("OVO port service failed on \(mapping.external): \(error)\n", stderr)
                    exit(EXIT_FAILURE)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { connection in
                RawTCPBridge(
                    client: connection,
                    targetPort: mapping.internalPort,
                    queue: self.queue
                ).start()
            }
            listener.start(queue: queue)
            return listener
        }
        queue.async { self.startDNS() }
    }

    /// A busy DNS port must not take the working 80/443 entry down with it.
    private func startDNS() {
        do {
            dnsServer = try LocalDNSServer(queue: queue)
        } catch {
            fputs("OVO DNS is waiting for port \(TestDomainSetup.port): \(error)\n", stderr)
            queue.asyncAfter(deadline: .now() + 5) { self.startDNS() }
        }
    }
}

private enum PortServiceError: LocalizedError {
    case invalidPort(UInt16)

    var errorDescription: String? {
        switch self {
        case let .invalidPort(port): "Invalid port: \(port)"
        }
    }
}

private final class RawTCPBridge: @unchecked Sendable {
    private let client: NWConnection
    private let upstream: NWConnection
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var isFinished = false
    private var remainingRetries = 10

    init(client: NWConnection, targetPort: UInt16, queue: DispatchQueue) {
        self.client = client
        self.queue = queue
        self.upstream = NWConnection(
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(rawValue: targetPort)!,
            using: .tcp
        )
    }

    func start() {
        client.stateUpdateHandler = { [self] state in
            if case .failed = state { finish() }
        }
        upstream.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                relay(from: client, to: upstream)
                relay(from: upstream, to: client)
            case .waiting where remainingRetries > 0:
                // A refused connection appears as `.waiting`. OVO closes its HTTPS
                // listener for a moment while it changes certificates.
                remainingRetries -= 1
                queue.asyncAfter(deadline: .now() + 0.1) { [self] in
                    if !lock.withLock({ isFinished }), case .waiting = upstream.state { upstream.restart() }
                }
            case .waiting, .failed:
                finish()
            default:
                break
            }
        }
        client.start(queue: queue)
        upstream.start(queue: queue)
    }

    private func relay(from source: NWConnection, to destination: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1_024) { [self] data, _, isComplete, error in
            if let error {
                _ = error
                finish()
                return
            }
            if let data, !data.isEmpty {
                destination.send(content: data, isComplete: isComplete, completion: .contentProcessed { [self] sendError in
                    if sendError != nil || isComplete {
                        finish()
                    } else {
                        relay(from: source, to: destination)
                    }
                })
            } else if isComplete {
                destination.send(content: nil, isComplete: true, completion: .contentProcessed { [self] _ in
                    finish()
                })
            } else {
                relay(from: source, to: destination)
            }
        }
    }

    private func finish() {
        let shouldFinish = lock.withLock {
            guard !isFinished else { return false }
            isFinished = true
            return true
        }
        guard shouldFinish else { return }
        client.stateUpdateHandler = nil
        upstream.stateUpdateHandler = nil
        client.cancel()
        upstream.cancel()
    }
}

private extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

do {
    let service = PortBridgeService()
    try service.start()
    dispatchMain()
} catch {
    fputs("OVO port service failed: \(error.localizedDescription)\n", stderr)
    exit(EXIT_FAILURE)
}
