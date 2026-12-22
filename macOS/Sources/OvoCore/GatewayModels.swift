import Foundation
import OvoLocalDNS

public enum GatewayScheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case http = "HTTP"
    case https = "HTTPS"

    public var id: String { rawValue }

    public var defaultPort: UInt16 {
        switch self {
        case .http: 80
        case .https: 443
        }
    }
}

public struct GatewayRule: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var domain: String
    public var targetHost: String
    public var targetPort: UInt16
    public var scheme: GatewayScheme
    public var isEnabled: Bool
    public var managesHosts: Bool
    public var displayName: String
    public var isFavorite: Bool
    public var iconName: String
    /// The folder this site follows. `targetPort` is then the port it used last.
    /// Nil means the site always connects to `targetPort`.
    public var projectPath: String?
    /// Ports of the same project that are known to be different services.
    public var siblingPorts: [UInt16]

    public init(
        id: UUID = UUID(),
        domain: String,
        targetHost: String = "127.0.0.1",
        targetPort: UInt16,
        scheme: GatewayScheme,
        isEnabled: Bool = true,
        displayName: String? = nil,
        isFavorite: Bool = false,
        iconName: String = "globe",
        managesHosts: Bool = true,
        projectPath: String? = nil,
        siblingPorts: [UInt16] = []
    ) {
        self.projectPath = projectPath
        self.siblingPorts = siblingPorts
        self.id = id
        self.domain = Self.normalized(domain)
        self.targetHost = targetHost
        self.targetPort = targetPort
        self.scheme = scheme
        self.isEnabled = isEnabled
        self.managesHosts = managesHosts
        self.displayName = displayName ?? Self.defaultDisplayName(for: domain)
        self.isFavorite = isFavorite
        self.iconName = iconName
    }

    private enum CodingKeys: String, CodingKey {
        case id, domain, targetHost, targetPort, scheme, isEnabled
        case displayName, isFavorite, iconName, managesHosts
        case projectPath, siblingPorts
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        domain = Self.normalized(try values.decode(String.self, forKey: .domain))
        targetHost = try values.decode(String.self, forKey: .targetHost)
        targetPort = try values.decode(UInt16.self, forKey: .targetPort)
        scheme = try values.decode(GatewayScheme.self, forKey: .scheme)
        isEnabled = try values.decode(Bool.self, forKey: .isEnabled)
        managesHosts = try values.decodeIfPresent(Bool.self, forKey: .managesHosts) ?? true
        displayName = try values.decodeIfPresent(String.self, forKey: .displayName)
            ?? Self.defaultDisplayName(for: domain)
        isFavorite = try values.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        iconName = try values.decodeIfPresent(String.self, forKey: .iconName) ?? "globe"
        projectPath = try values.decodeIfPresent(String.self, forKey: .projectPath)
        siblingPorts = try values.decodeIfPresent([UInt16].self, forKey: .siblingPorts) ?? []
    }

    public var accessURL: URL? {
        URL(string: "\(scheme.rawValue.lowercased())://\(domain)")
    }

    public var upstreamURL: URL? {
        let host = targetHost.contains(":") && !targetHost.hasPrefix("[")
            ? "[\(targetHost)]" : targetHost
        return URL(string: "http://\(host):\(targetPort)")
    }

    private static func defaultDisplayName(for domain: String) -> String {
        Self.normalized(domain).split(separator: ".").first.map(String.init) ?? domain
    }

    public func matches(host: String, scheme: GatewayScheme) -> Bool {
        isEnabled && self.scheme == scheme && domain == Self.normalized(host)
    }

    /// Whether this site needs its own Hosts record. The one-time `.test` setting
    /// makes the record unnecessary for `.test` names.
    public func needsHostsRecord(testDomainsCovered: Bool) -> Bool {
        managesHosts && !(testDomainsCovered && TestDomainSetup.covers(domain))
    }

    public static func normalized(_ domain: String) -> String {
        domain
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
}

public struct HTTPHeaderField: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var value: String
    public var isSensitive: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        value: String,
        isSensitive: Bool = false
    ) {
        self.id = id
        self.name = name
        self.value = value
        self.isSensitive = isSensitive
    }
}

public struct QueryItem: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var value: String

    public init(id: UUID = UUID(), name: String, value: String) {
        self.id = id
        self.name = name
        self.value = value
    }
}

public struct MessageBody: Codable, Hashable, Sendable {
    public var text: String
    public var mimeType: String?
    public var capturedByteCount: Int64
    public var totalByteCount: Int64
    public var isTruncated: Bool

    public init(
        text: String = "",
        mimeType: String? = nil,
        capturedByteCount: Int64 = 0,
        totalByteCount: Int64 = 0,
        isTruncated: Bool = false
    ) {
        self.text = text
        self.mimeType = mimeType
        self.capturedByteCount = capturedByteCount
        self.totalByteCount = totalByteCount
        self.isTruncated = isTruncated
    }
}

public struct HTTPRequestSnapshot: Codable, Hashable, Sendable {
    public var method: String
    public var path: String
    public var version: String
    public var headers: [HTTPHeaderField]
    public var queryItems: [QueryItem]
    public var body: MessageBody
    public var rawHead: String

    public init(
        method: String,
        path: String,
        version: String = "HTTP/1.1",
        headers: [HTTPHeaderField] = [],
        queryItems: [QueryItem] = [],
        body: MessageBody = MessageBody(),
        rawHead: String = ""
    ) {
        self.method = method
        self.path = path
        self.version = version
        self.headers = headers
        self.queryItems = queryItems
        self.body = body
        self.rawHead = rawHead
    }
}

public struct HTTPResponseSnapshot: Codable, Hashable, Sendable {
    public var statusCode: Int
    public var reasonPhrase: String
    public var version: String
    public var headers: [HTTPHeaderField]
    public var body: MessageBody
    public var rawHead: String

    public init(
        statusCode: Int,
        reasonPhrase: String,
        version: String = "HTTP/1.1",
        headers: [HTTPHeaderField] = [],
        body: MessageBody = MessageBody(),
        rawHead: String = ""
    ) {
        self.statusCode = statusCode
        self.reasonPhrase = reasonPhrase
        self.version = version
        self.headers = headers
        self.body = body
        self.rawHead = rawHead
    }
}

public enum TrafficState: String, Codable, Sendable {
    case pending
    case complete
    case failed
}

public struct TrafficRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var sequence: Int64
    public var startedAt: Date
    public var scheme: GatewayScheme
    public var host: String
    public var targetHost: String
    public var targetPort: UInt16
    public var request: HTTPRequestSnapshot
    public var response: HTTPResponseSnapshot?
    public var durationMilliseconds: Int
    public var uploadedByteCount: Int64
    public var downloadedByteCount: Int64
    public var matchedRuleID: UUID?
    public var state: TrafficState
    public var errorDescription: String?

    public init(
        id: UUID = UUID(),
        sequence: Int64,
        startedAt: Date = Date(),
        scheme: GatewayScheme,
        host: String,
        targetHost: String,
        targetPort: UInt16,
        request: HTTPRequestSnapshot,
        response: HTTPResponseSnapshot? = nil,
        durationMilliseconds: Int = 0,
        uploadedByteCount: Int64 = 0,
        downloadedByteCount: Int64 = 0,
        matchedRuleID: UUID? = nil,
        state: TrafficState = .pending,
        errorDescription: String? = nil
    ) {
        self.id = id
        self.sequence = sequence
        self.startedAt = startedAt
        self.scheme = scheme
        self.host = host
        self.targetHost = targetHost
        self.targetPort = targetPort
        self.request = request
        self.response = response
        self.durationMilliseconds = durationMilliseconds
        self.uploadedByteCount = uploadedByteCount
        self.downloadedByteCount = downloadedByteCount
        self.matchedRuleID = matchedRuleID
        self.state = state
        self.errorDescription = errorDescription
    }

    public var statusCode: Int? { response?.statusCode }
}

public struct HostsEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var address: String
    public var hostnames: [String]
    public var isManagedByOvo: Bool

    public init(
        id: UUID = UUID(),
        address: String,
        hostnames: [String],
        isManagedByOvo: Bool = false
    ) {
        self.id = id
        self.address = address
        self.hostnames = hostnames
        self.isManagedByOvo = isManagedByOvo
    }
}
