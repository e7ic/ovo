import Foundation

public enum SiteDiagnostic: Equatable, Sendable {
    case unchecked
    case checking
    case responding(statusCode: Int, latencyMilliseconds: Int, checkedAt: Date)
    case unreachable(message: String, checkedAt: Date)
    case paused
}

/// A diagnostic belongs to a routing configuration, not to its editable label.
public struct SiteProbeRevision: Equatable, Sendable {
    public let ruleID: UUID
    public let domain: String
    public let targetHost: String
    public let targetPort: UInt16
    public let scheme: GatewayScheme
    public let isEnabled: Bool

    public init(rule: GatewayRule) {
        ruleID = rule.id
        domain = rule.domain
        targetHost = rule.targetHost
        targetPort = rule.targetPort
        scheme = rule.scheme
        isEnabled = rule.isEnabled
    }
}

public struct SiteDiagnosticTicket: Sendable {
    fileprivate let token: UUID
    fileprivate let revision: SiteProbeRevision
}

/// Correlates completion with both the latest request and the current route.
public struct SiteDiagnosticRequestTracker: Sendable {
    private var tokens: [UUID: UUID] = [:]

    public init() {}

    public mutating func begin(rule: GatewayRule) -> SiteDiagnosticTicket {
        let token = UUID()
        tokens[rule.id] = token
        return SiteDiagnosticTicket(token: token, revision: SiteProbeRevision(rule: rule))
    }

    public mutating func accept(_ ticket: SiteDiagnosticTicket, currentRule: GatewayRule?) -> Bool {
        let id = ticket.revision.ruleID
        guard tokens[id] == ticket.token else { return false }
        tokens[id] = nil
        guard let currentRule else { return false }
        return SiteProbeRevision(rule: currentRule) == ticket.revision
    }

    public mutating func invalidate(id: UUID) {
        tokens[id] = nil
    }
}

public enum SiteHealthProbe {
    public static func check(rule: GatewayRule, timeout: TimeInterval = 4) async -> SiteDiagnostic {
        guard rule.isEnabled else { return .paused }
        do {
            guard let url = rule.upstreamURL else { throw SiteConfigurationError.invalidUpstream }
            _ = try SiteConfigurationValidator.validateUpstream(url.absoluteString)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = timeout
            configuration.timeoutIntervalForResource = timeout
            configuration.connectionProxyDictionary = [:]
            let session = URLSession(configuration: configuration, delegate: NoRedirectDelegate(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }

            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
            request.httpMethod = "HEAD"
            request.setValue(rule.domain, forHTTPHeaderField: "Host")
            let startedAt = Date()
            let (_, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else {
                return .unreachable(message: "服务没有返回 HTTP 响应。", checkedAt: Date())
            }
            return .responding(
                statusCode: response.statusCode,
                latencyMilliseconds: max(1, Int(Date().timeIntervalSince(startedAt) * 1_000)),
                checkedAt: Date()
            )
        } catch {
            return .unreachable(message: error.localizedDescription, checkedAt: Date())
        }
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Preserve the application's 3xx status and never follow a redirect off this Mac.
        completionHandler(nil)
    }
}
