import Darwin
import Foundation

/// A development service that is listening on this Mac right now.
public struct DiscoveredService: Equatable, Hashable, Identifiable, Sendable {
    public let processName: String
    /// Nil when the project cannot be known, as with ports published by Docker.
    public let projectPath: String?
    public let host: String
    public let port: UInt16

    public init(processName: String, projectPath: String?, host: String = "127.0.0.1", port: UInt16) {
        self.processName = processName
        self.projectPath = projectPath
        self.host = host
        self.port = port
    }

    public var id: String { "\(projectPath ?? "docker"):\(port)" }
    /// Ignoring applies to a whole project, whatever port it uses next time.
    public var ignoreKey: String { projectPath ?? id }
}

/// Decides which listening processes are development services.
public enum ServiceFilter {
    private static let runtimes: Set<String> = [
        "node", "bun", "deno", "ruby", "php", "java", "dotnet", "beam.smp", "hugo", "workerd", "esbuild",
    ]
    private static let containerHosts = ["com.docker", "OrbStack Helper"]
    /// OVO itself, debuggers, hot-reload side channels and common databases.
    private static let otherPorts: Set<UInt16> = [
        80, 443, 9_080, 9_443, 9_229, 9_230, 24_678,
        1_433, 2_181, 2_375, 2_376, 3_306, 5_432, 5_672, 6_379, 9_042, 9_092, 9_200, 9_300, 11_211, 27_017,
    ]
    private static let systemRoots = ["/Applications", "/Library", "/System", "/bin", "/opt", "/private/var", "/sbin", "/usr"]

    public static func isServicePort(_ port: UInt16) -> Bool {
        // Tools pick ephemeral ports for private channels, not for people.
        port > 0 && port < 49_152 && !otherPorts.contains(port)
    }

    public static func isContainerHost(processName: String) -> Bool {
        containerHosts.contains { processName.hasPrefix($0) }
    }

    public static func isDevelopmentProcess(name: String, executablePath: String, projectPath: String) -> Bool {
        let executable = URL(fileURLWithPath: executablePath).lastPathComponent
        return [name.lowercased(), executable.lowercased()].contains { runtimes.contains($0) || $0.hasPrefix("python") }
            // `./server`, `target/debug/app` and `go run` have arbitrary names.
            || executablePath.hasPrefix(projectPath + "/")
            || executablePath.contains("/go-build")
    }

    public static func isProjectDirectory(_ path: String, home: String) -> Bool {
        guard path.hasPrefix("/"), path != "/", path != home, path != "/Users" else { return false }
        if systemRoots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return false }
        let components = path.split(separator: "/")
        if components.contains("node_modules") { return false }
        guard path.hasPrefix(home + "/") else { return true }
        let inside = path.dropFirst(home.count + 1).split(separator: "/")
        return inside.first != "Library" && !inside.contains { $0.hasPrefix(".") }
    }
}

/// Reads the current user's own processes. It opens no project files, reads no
/// command lines and sends nothing to the services it finds.
public enum ServiceScanner {
    // Values from <sys/proc_info.h>.
    private static let socketDescriptor: UInt32 = 2
    private static let tcpSocket: Int32 = 2
    private static let listening: Int32 = 1
    private static let usesIPv4: UInt8 = 1

    public static func scan() -> [DiscoveredService] {
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        var found: [String: DiscoveredService] = [:]
        for pid in processIdentifiers() where pid != getpid() {
            let name = processName(pid)
            let project: String?
            if ServiceFilter.isContainerHost(processName: name) {
                project = nil
            } else {
                guard let directory = workingDirectory(pid),
                      ServiceFilter.isProjectDirectory(directory, home: home),
                      ServiceFilter.isDevelopmentProcess(name: name, executablePath: executablePath(pid), projectPath: directory)
                else { continue }
                project = directory
            }
            for endpoint in listeningEndpoints(pid) where ServiceFilter.isServicePort(endpoint.port) {
                let service = DiscoveredService(processName: name, projectPath: project, host: endpoint.host, port: endpoint.port)
                // Workers share one socket. Prefer the IPv4 address when both exist.
                if found[service.id] == nil || service.host == "127.0.0.1" { found[service.id] = service }
            }
        }
        return found.values.sorted {
            ($0.projectPath ?? "~", $0.port) < ($1.projectPath ?? "~", $1.port)
        }
    }

    public static func processName(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else {
            return URL(fileURLWithPath: executablePath(pid)).lastPathComponent
        }
        return text(buffer)
    }

    private static func executablePath(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? text(buffer) : ""
    }

    private static func text(_ buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func processIdentifiers() -> [pid_t] {
        let stride = MemoryLayout<pid_t>.stride
        let needed = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
        guard needed > 0 else { return [] }
        // Room for processes that start between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(needed) / stride + 64)
        let written = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * stride))
        return pids.prefix(max(0, Int(written)) / stride).filter { $0 > 0 }
    }

    private static func workingDirectory(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    private static func listeningEndpoints(_ pid: pid_t) -> [(host: String, port: UInt16)] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let written = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        return descriptors.prefix(max(0, Int(written)) / stride).compactMap { descriptor in
            guard descriptor.proc_fdtype == socketDescriptor else { return nil }
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == tcpSocket
            else { return nil }
            let tcp = info.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == listening else { return nil }
            let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))
            if tcp.tcpsi_ini.insi_vflag & usesIPv4 != 0 {
                let address = UInt32(bigEndian: tcp.tcpsi_ini.insi_laddr.ina_46.i46a_addr4.s_addr)
                // Listening on everything or on 127.x reaches us; a LAN address does not.
                return address == 0 || address >> 24 == 127 ? ("127.0.0.1", port) : nil
            }
            let address = withUnsafeBytes(of: tcp.tcpsi_ini.insi_laddr.ina_6) { Array($0) }
            let isLocal = address.dropLast().allSatisfy { $0 == 0 } && (address.last ?? 2) <= 1
            return isLocal ? ("::1", port) : nil
        }
    }
}

/// Shares one recent scan between the gateway and the menu.
public actor ServiceDirectory {
    private let scan: @Sendable () -> [DiscoveredService]
    private var latest: (services: [DiscoveredService], at: Date)?

    public init(scan: @escaping @Sendable () -> [DiscoveredService] = ServiceScanner.scan) {
        self.scan = scan
    }

    public func services(maximumAge: TimeInterval) -> [DiscoveredService] {
        if let latest, Date().timeIntervalSince(latest.at) < maximumAge { return latest.services }
        let services = scan()
        latest = (services, Date())
        return services
    }

    /// Where the gateway should connect for a site right now.
    public func gatewayTarget(for rule: GatewayRule, rules: [GatewayRule]) -> HTTPGateway.Target {
        guard let project = rule.projectPath else {
            return .address(host: rule.targetHost, port: rule.targetPort)
        }
        var target = ServiceMatcher.target(for: rule, services: services(maximumAge: 1), rules: rules)
        if target == .notRunning {
            // It may have started just after the last scan.
            target = ServiceMatcher.target(for: rule, services: services(maximumAge: 0.2), rules: rules)
        }
        switch target {
        case let .running(host, port): return .address(host: host, port: port)
        case .notRunning: return .notRunning(label: "项目 \(URL(fileURLWithPath: project).lastPathComponent)")
        case let .ambiguous(ports): return .ambiguous(ports: ports)
        }
    }
}

public enum ServiceTarget: Equatable, Sendable {
    case running(host: String, port: UInt16)
    case notRunning
    /// Several new ports belong to the project, so the user has to pick one.
    case ambiguous(ports: [UInt16])
}

public enum ServiceMatcher {
    /// Finds where a site that follows a project should connect. A port that now
    /// belongs to another project is never used, even if it was right before.
    public static func target(
        for rule: GatewayRule,
        services: [DiscoveredService],
        rules: [GatewayRule]
    ) -> ServiceTarget {
        guard let project = rule.projectPath else {
            return .running(host: rule.targetHost, port: rule.targetPort)
        }
        let candidates = services.filter { $0.projectPath == project }
        if let same = candidates.first(where: { $0.port == rule.targetPort }) {
            return .running(host: same.host, port: same.port)
        }
        let otherSites = rules.filter { $0.id != rule.id && $0.projectPath == project }.map(\.targetPort)
        let known = Set(rule.siblingPorts).union(otherSites)
        let new = candidates.filter { !known.contains($0.port) }
        if new.count == 1 { return .running(host: new[0].host, port: new[0].port) }
        // Only the project's other services are left, for example its API.
        return new.isEmpty ? .notRunning : .ambiguous(ports: new.map(\.port).sorted())
    }

    /// Ports of the site's project that no other site uses, for the user to pick from.
    public static func candidatePorts(
        for rule: GatewayRule, services: [DiscoveredService], rules: [GatewayRule]
    ) -> [UInt16] {
        guard let project = rule.projectPath else { return [] }
        let otherSites = Set(rules.filter { $0.id != rule.id && $0.projectPath == project }.map(\.targetPort))
        return Set(services.filter { $0.projectPath == project }.map(\.port)).subtracting(otherSites).sorted()
    }

    /// Ports the same project used next to the site's own port. Remembering them
    /// keeps a stopped front end from being replaced by the API beside it.
    public static func siblingPorts(
        of rule: GatewayRule, connectedTo port: UInt16, services: [DiscoveredService]
    ) -> [UInt16] {
        let current = services.filter { $0.projectPath == rule.projectPath }.map(\.port)
        return Set(rule.siblingPorts).union(current).subtracting([port]).sorted()
    }

    /// Services that no site uses yet.
    public static func unclaimed(
        services: [DiscoveredService], rules: [GatewayRule], ignored: Set<String>
    ) -> [DiscoveredService] {
        services.filter { service in
            guard !ignored.contains(service.ignoreKey) else { return false }
            return !rules.contains { rule in
                guard rule.projectPath != nil else { return rule.targetPort == service.port }
                guard rule.projectPath == service.projectPath else { return false }
                switch target(for: rule, services: services, rules: rules) {
                case let .running(_, port): return port == service.port
                case let .ambiguous(ports): return ports.contains(service.port)
                case .notRunning: return false
                }
            }
        }
    }
}

public struct SiteSuggestion: Equatable, Sendable {
    public let name: String
    public let domain: String
    public let iconName: String

    private static let genericNames: Set<String> = [
        "api", "app", "apps", "backend", "client", "docs", "frontend", "server", "src", "web", "website", "www",
    ]

    /// Folders that only collect projects say nothing about the one inside.
    private static let collections: Set<String> = [
        "code", "coding", "desktop", "dev", "developer", "development", "documents", "downloads", "git", "github",
        "programming", "projects", "repo", "repos", "repositories", "sites", "source", "src", "work", "workspace", "workspaces",
    ]

    public init(projectPath: String, port: UInt16, existingDomains: Set<String>) {
        let components = projectPath.split(separator: "/").map(String.init)
        var name = components.last ?? "dev"
        // `shop/web` says more than `web`, and `shop/api` does not collide with it.
        if Self.genericNames.contains(name.lowercased()), components.count > 3,
           !Self.collections.contains(components[components.count - 2].lowercased())
        {
            name = "\(components[components.count - 2])-\(name)"
        }
        name = String(name.prefix(60))
        self.name = name

        let slug = name.lowercased()
            .components(separatedBy: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").inverted)
            .filter { !$0.isEmpty }.joined(separator: "-")
        // Cutting a long name can leave a hyphen at the end, which no domain may have.
        let base = slug.isEmpty
            ? "dev-\(port)" : String(slug.prefix(50)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        var domain = "\(base).test"
        var suffix = 2
        while existingDomains.contains(domain) {
            domain = "\(base)-\(suffix).test"
            suffix += 1
        }
        self.domain = domain

        let words = Set(slug.split(separator: "-").map(String.init))
        iconName = !words.isDisjoint(with: ["api", "backend", "server"]) ? "api"
            : !words.isDisjoint(with: ["docs", "doc", "blog"]) ? "docs" : "globe"
    }
}
