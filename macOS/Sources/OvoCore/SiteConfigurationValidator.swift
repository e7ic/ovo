import Foundation

public struct ValidatedSiteConfiguration: Equatable, Sendable {
    public let displayName: String
    public let domain: String
    public let targetHost: String
    public let targetPort: UInt16
}

public enum SiteConfigurationError: LocalizedError, Equatable, Sendable {
    case invalidName
    case invalidDomain
    case duplicateDomain
    case invalidUpstream
    case reservedPort

    public var errorDescription: String? {
        switch self {
        case .invalidName: "请输入 1–60 个字符的站点名称。"
        case .invalidDomain: "请输入有效域名，例如 studio.test 或 local.zjzw.cn；各级域名只支持英文字母、数字和连字符，以点分隔。"
        case .duplicateDomain: "这个域名已被其他站点使用，请换一个域名。"
        case .invalidUpstream: "目标必须是本机 HTTP 地址并指定端口，例如 http://localhost:3000，不包含路径、账号或参数。"
        case .reservedPort: "这个端口用于 OVO 入口，请为开发服务使用其他端口，例如 3000 或 5173。"
        }
    }
}

public enum SiteConfigurationValidator {
    public static func validate(
        name: String,
        domain: String,
        upstreamURL: String,
        existingRules: [GatewayRule],
        excludingID: UUID? = nil
    ) throws -> ValidatedSiteConfiguration {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60,
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw SiteConfigurationError.invalidName }

        var domain = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if domain.hasSuffix(".") { domain.removeLast() }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        guard domain.utf8.count <= 253, labels.count >= 2,
              labels.allSatisfy({ label in
                  !label.isEmpty && label.count <= 63
                      && label.first != "-" && label.last != "-"
                      && label.allSatisfy(allowed.contains)
              })
        else { throw SiteConfigurationError.invalidDomain }
        guard !existingRules.contains(where: {
            $0.id != excludingID && GatewayRule.normalized($0.domain) == domain
        }) else { throw SiteConfigurationError.duplicateDomain }

        let target = try validateUpstream(upstreamURL)
        return ValidatedSiteConfiguration(
            displayName: name, domain: domain,
            targetHost: target.host, targetPort: target.port
        )
    }

    public static func validateUpstream(_ input: String) throws -> (host: String, port: UInt16) {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty, value.allSatisfy({ $0.isASCII && $0.isNumber }) {
            value = "http://127.0.0.1:\(value)"
        } else if !value.contains("://") {
            value = "http://\(value)"
        }
        guard let components = URLComponents(string: value),
              components.scheme?.lowercased() == "http",
              let rawHost = components.host,
              let port = components.port, (1...65_535).contains(port),
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/"
        else { throw SiteConfigurationError.invalidUpstream }

        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard isLoopbackHost(host) else { throw SiteConfigurationError.invalidUpstream }
        guard ![80, 443, 9_080, 9_443].contains(port) else { throw SiteConfigurationError.reservedPort }
        return (host, UInt16(port))
    }

    private static func isLoopbackHost(_ host: String) -> Bool {
        if host == "localhost" || host == "::1" || host == "0:0:0:0:0:0:0:1" { return true }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        return octets.count == 4 && octets.first == "127" && octets.allSatisfy { octet in
            !octet.isEmpty && octet.allSatisfy(\.isNumber)
                && (octet == "0" || !octet.hasPrefix("0"))
                && UInt8(octet) != nil
        }
    }
}
