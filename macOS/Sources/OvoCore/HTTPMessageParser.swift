import Foundation

public enum HTTPMessageParserError: Error, Equatable, Sendable {
    case incompleteHead
    case invalidStartLine
    case missingHost
}

public struct ParsedHTTPRequestHead: Equatable, Sendable {
    public var method: String
    public var path: String
    public var version: String
    public var headers: [HTTPHeaderField]
    public var host: String
    public var queryItems: [QueryItem]
    public var headByteCount: Int

    public var isProtocolUpgrade: Bool {
        let hasUpgradeHeader = headers.contains { header in
            header.name.caseInsensitiveCompare("Upgrade") == .orderedSame
                && !header.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let connectionRequestsUpgrade = headers
            .filter { $0.name.caseInsensitiveCompare("Connection") == .orderedSame }
            .flatMap { $0.value.split(separator: ",") }
            .contains { token in
                token.trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare("upgrade") == .orderedSame
            }
        return hasUpgradeHeader && connectionRequestsUpgrade
    }
}

public struct ParsedHTTPResponseHead: Equatable, Sendable {
    public var version: String
    public var statusCode: Int
    public var reasonPhrase: String
    public var headers: [HTTPHeaderField]
    public var headByteCount: Int
}

public enum HTTPMessageParser {
    private static let separator = Data("\r\n\r\n".utf8)
    private static let sensitiveHeaders: Set<String> = [
        "authorization",
        "cookie",
        "proxy-authorization",
        "set-cookie",
    ]

    public static func request(from data: Data) throws -> ParsedHTTPRequestHead {
        guard let separatorRange = data.range(of: separator) else {
            throw HTTPMessageParserError.incompleteHead
        }
        let headData = data[..<separatorRange.lowerBound]
        guard let head = String(data: headData, encoding: .isoLatin1) else {
            throw HTTPMessageParserError.invalidStartLine
        }

        var lines = head.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { throw HTTPMessageParserError.invalidStartLine }
        let start = lines.removeFirst().split(separator: " ", maxSplits: 2).map(String.init)
        guard start.count == 3 else { throw HTTPMessageParserError.invalidStartLine }

        let headers = parseHeaders(lines)
        guard let hostValue = headers.first(where: { $0.name.caseInsensitiveCompare("Host") == .orderedSame })?.value else {
            throw HTTPMessageParserError.missingHost
        }

        let host = normalizedHost(hostValue)
        let path = start[1]
        let queryItems = URLComponents(string: path)?.queryItems?.map {
            QueryItem(name: $0.name, value: $0.value ?? "")
        } ?? []

        return ParsedHTTPRequestHead(
            method: start[0],
            path: path,
            version: start[2],
            headers: headers,
            host: host,
            queryItems: queryItems,
            headByteCount: separatorRange.upperBound
        )
    }

    public static func response(from data: Data) throws -> ParsedHTTPResponseHead {
        guard let separatorRange = data.range(of: separator) else {
            throw HTTPMessageParserError.incompleteHead
        }
        let headData = data[..<separatorRange.lowerBound]
        guard let head = String(data: headData, encoding: .isoLatin1) else {
            throw HTTPMessageParserError.invalidStartLine
        }

        var lines = head.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { throw HTTPMessageParserError.invalidStartLine }
        let start = lines.removeFirst().split(separator: " ", maxSplits: 2).map(String.init)
        guard start.count >= 2, let statusCode = Int(start[1]) else {
            throw HTTPMessageParserError.invalidStartLine
        }

        return ParsedHTTPResponseHead(
            version: start[0],
            statusCode: statusCode,
            reasonPhrase: start.count == 3 ? start[2] : "",
            headers: parseHeaders(lines),
            headByteCount: separatorRange.upperBound
        )
    }

    public static func replacingConnectionWithClose(in data: Data) -> Data {
        guard let separatorRange = data.range(of: separator),
              let head = String(data: data[..<separatorRange.lowerBound], encoding: .isoLatin1)
        else {
            return data
        }

        var lines = head.components(separatedBy: "\r\n")
        lines.removeAll { line in
            line.lowercased().hasPrefix("connection:")
                || line.lowercased().hasPrefix("proxy-connection:")
        }
        lines.append("Connection: close")

        var rewritten = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        rewritten.append(data[separatorRange.upperBound...])
        return rewritten
    }

    public static func rawHead(from data: Data, byteCount: Int) -> String {
        String(data: data.prefix(byteCount), encoding: .isoLatin1) ?? ""
    }

    private static func parseHeaders(_ lines: [String]) -> [HTTPHeaderField] {
        lines.compactMap { line in
            guard let delimiter = line.firstIndex(of: ":") else { return nil }
            let name = String(line[..<delimiter]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: delimiter)...]).trimmingCharacters(in: .whitespaces)
            return HTTPHeaderField(
                name: name,
                value: value,
                isSensitive: sensitiveHeaders.contains(name.lowercased())
            )
        }
    }

    private static func normalizedHost(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") {
            return trimmed.split(separator: "]", maxSplits: 1).first
                .map { String($0.dropFirst()) } ?? trimmed
        }
        return GatewayRule.normalized(trimmed.split(separator: ":", maxSplits: 1).first.map(String.init) ?? trimmed)
    }
}
