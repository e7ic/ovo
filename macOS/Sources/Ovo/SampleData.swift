import Foundation
import OvoCore

enum SampleData {
    static let rules: [GatewayRule] = [
        GatewayRule(domain: "api.dev.test", targetPort: 3000, scheme: .http),
        GatewayRule(domain: "local.example.com", targetPort: 5173, scheme: .http),
        GatewayRule(domain: "assets.dev.test", targetPort: 4173, scheme: .http),
    ]

    static let records: [TrafficRecord] = {
        let rows: [(String, String, String, Int, Int, Int64)] = [
            ("GET", "api.dev.test", "/v1/users", 200, 9, 3_284),
            ("CONNECT", "github.com", ":443", 200, 32, 1_044),
            ("POST", "local.example.com", "/api/login", 204, 15, 1_516),
            ("GET", "assets.dev.test", "/app.js", 200, 8, 12_749),
            ("GET", "api.dev.test", "/v1/profile", 200, 10, 2_222),
            ("GET", "cdn.dev.test", "/static/logo.png", 200, 7, 8_878),
            ("POST", "api.dev.test", "/v1/track", 201, 18, 1_976),
            ("GET", "fonts.googleapis.com", "/css2?family=Inter", 200, 12, 23_665),
            ("CONNECT", "www.google.com", ":443", 200, 28, 1_147),
            ("GET", "api.dev.test", "/v1/notifications", 500, 142, 512),
            ("GET", "static.dev.test", "/favicon.ico", 404, 6, 412),
            ("POST", "api.dev.test", "/v1/logout", 204, 9, 0),
        ]

        let baseDate = Date(timeIntervalSince1970: 1_785_420_728)
        return rows.enumerated().map { index, row in
            let (method, host, path, status, duration, bytes) = row
            let requestHeaders = [
                HTTPHeaderField(name: "Host", value: host),
                HTTPHeaderField(name: "Accept", value: "application/json, text/plain, */*"),
                HTTPHeaderField(name: "Accept-Language", value: "zh-CN,zh;q=0.9,en;q=0.8"),
                HTTPHeaderField(name: "User-Agent", value: "OVO/1.0 (macOS 14.5)"),
                HTTPHeaderField(name: "Authorization", value: "Bearer •••••••••••••••••", isSensitive: true),
                HTTPHeaderField(name: "Connection", value: "keep-alive"),
                HTTPHeaderField(name: "Accept-Encoding", value: "gzip, deflate, br"),
            ]
            let responseHeaders = [
                HTTPHeaderField(name: "Content-Type", value: "application/json; charset=utf-8"),
                HTTPHeaderField(name: "Content-Length", value: "1896"),
                HTTPHeaderField(name: "Cache-Control", value: "no-cache, no-store, must-revalidate"),
                HTTPHeaderField(name: "Date", value: "2026-07-31 14:32:08 GMT"),
                HTTPHeaderField(name: "Server", value: "nginx/1.25.4"),
                HTTPHeaderField(name: "X-Request-ID", value: "d2f8b9a1-6c7e-4b1f-9d3a-5a8c2e7f1b90"),
            ]
            let body = """
            {
              "data": [
                {
                  "id": "1c9f3d9a-2b7e-4d11-a3b3-8e7f0a2c1d33",
                  "username": "alice",
                  "email": "alice@example.com",
                  "role": "admin",
                  "created_at": "2026-07-31T14:32:00Z"
                }
              ]
            }
            """
            let request = HTTPRequestSnapshot(
                method: method,
                path: path,
                headers: requestHeaders,
                queryItems: index == 0
                    ? [QueryItem(name: "page", value: "1"), QueryItem(name: "limit", value: "20")]
                    : [],
                rawHead: "\(method) \(path) HTTP/1.1\r\nHost: \(host)\r\nAccept: application/json\r\n"
            )
            let response = HTTPResponseSnapshot(
                statusCode: status,
                reasonPhrase: status < 400 ? "OK" : "Error",
                headers: responseHeaders,
                body: MessageBody(
                    text: index == 0 ? body : "",
                    mimeType: "application/json",
                    capturedByteCount: bytes,
                    totalByteCount: bytes
                ),
                rawHead: "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(bytes)\r\n"
            )
            return TrafficRecord(
                sequence: Int64(rows.count - index),
                startedAt: baseDate.addingTimeInterval(TimeInterval(-index)),
                scheme: method == "CONNECT" ? .https : .http,
                host: host,
                targetHost: "127.0.0.1",
                targetPort: index == 0 ? 3000 : 8080,
                request: request,
                response: response,
                durationMilliseconds: duration,
                uploadedByteCount: 512,
                downloadedByteCount: bytes,
                matchedRuleID: rules.first(where: { $0.domain == host })?.id,
                state: .complete
            )
        }
    }()
}
