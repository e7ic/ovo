import Darwin
import Foundation

/// The one-time system setting that sends every `.test` name to this Mac.
public enum TestDomainSetup {
    public static let port: UInt16 = 9_453
    public static let resolverPath = "/etc/resolver/test"
    public static let marker = "# Managed by OVO"
    /// Raise together with `OVO_SERVICE_VERSION` in the LaunchDaemon property list
    /// when an installed port service must be replaced. Version 2 added DNS.
    public static let serviceVersion = 2
    public static let serviceVersionKey = "OVO_SERVICE_VERSION"

    public static var resolverContents: String {
        "\(marker)\nnameserver 127.0.0.1\nport \(port)\n"
    }

    public enum State: Equatable, Sendable {
        case missing
        case installed
        /// Written by OVO, but with different values than this version needs.
        case outdated
        /// Another tool owns `.test`. OVO leaves it alone and uses Hosts records.
        case ownedByAnotherTool
    }

    public static func state(path: String = resolverPath) -> State {
        guard let data = FileManager.default.contents(atPath: path) else {
            return FileManager.default.fileExists(atPath: path) ? .ownedByAnotherTool : .missing
        }
        let contents = String(decoding: data, as: UTF8.self)
        if contents == resolverContents { return .installed }
        return contents.hasPrefix(marker) ? .outdated : .ownedByAnotherTool
    }

    /// The version in an installed LaunchDaemon property list. Version 1 had none.
    public static func serviceVersion(inPropertyListAt path: String) -> Int? {
        guard let data = FileManager.default.contents(atPath: path),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        let environment = list["EnvironmentVariables"] as? [String: String]
        return environment?[serviceVersionKey].flatMap(Int.init) ?? 1
    }

    public static func covers(_ domain: String) -> Bool {
        domain.lowercased().hasSuffix(".test")
    }

    /// Asks macOS for a name nobody has configured, the way other apps resolve it.
    /// A VPN or DNS tool can bypass the resolver file, so its presence is no proof.
    public static func isWorking(attempts: Int = 1) async -> Bool {
        for attempt in 0..<max(1, attempts) {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 500_000_000) }
            if await resolvesToLoopback("ovo-\(UUID().uuidString.prefix(8).lowercased()).test") { return true }
        }
        return false
    }

    private static func resolvesToLoopback(_ name: String) async -> Bool {
        await withCheckedContinuation { continuation in
            let answer = SingleAnswer(continuation)
            // getaddrinfo cannot be cancelled and may wait on a remote DNS server.
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { answer.resolve(false) }
            DispatchQueue.global().async {
                var hints = addrinfo()
                hints.ai_family = AF_INET
                hints.ai_socktype = SOCK_STREAM
                var list: UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(name, nil, &hints, &list) == 0, let first = list else {
                    answer.resolve(false)
                    return
                }
                defer { freeaddrinfo(first) }
                let address = first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    $0.pointee.sin_addr.s_addr
                }
                answer.resolve(address == inet_addr("127.0.0.1"))
            }
        }
    }
}

private final class SingleAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

    func resolve(_ value: Bool) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
