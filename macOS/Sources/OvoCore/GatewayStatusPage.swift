import Foundation

/// The answers OVO gives when a request cannot reach a development service.
/// Browser navigations get a readable page that recovers by itself; everything
/// else gets a short plain-text response. Pages never contain control actions,
/// so another website cannot use them to operate OVO.
public enum GatewayStatusPage: Equatable, Sendable {
    case waiting(host: String, target: String)
    case paused(host: String)
    case unknown(host: String)
    case choosePort(host: String, ports: [UInt16])

    public static let headerName = "X-OVO-Status"

    public var identifier: String {
        switch self {
        case .waiting: "waiting"
        case .paused: "paused"
        case .unknown: "unknown"
        case .choosePort: "choose-port"
        }
    }

    public var statusCode: Int {
        switch self {
        case .waiting, .paused, .choosePort: 503
        case .unknown: 404
        }
    }

    public var title: String {
        switch self {
        case let .waiting(host, _): "\(host) 在等你的服务"
        case let .paused(host): "\(host) 已暂停"
        case let .unknown(host): "\(host) 还没有设置"
        case let .choosePort(host, _): "\(host) 需要选一个端口"
        }
    }

    public var detail: String {
        switch self {
        case let .waiting(_, target): "\(target) 没有在运行。像平常一样启动它，这个页面会自动打开。"
        case .paused: "在菜单栏的 OVO 里恢复它，这个页面会自动打开。"
        case .unknown: "在菜单栏的 OVO 里添加这个地址，这个页面会自动打开。"
        case let .choosePort(_, ports):
            "这个项目同时开着 \(ports.map(String.init).joined(separator: "、")) 端口。在菜单栏的 OVO 里选择一个，这个页面会自动打开。"
        }
    }

    public func response(to request: ParsedHTTPRequestHead) -> Data {
        let isPage = Self.isNavigation(request)
        let body = isPage ? html : "OVO: \(title)\n\(detail)\n"
        var head = [
            "HTTP/1.1 \(statusCode) \(statusCode == 404 ? "Not Found" : "Service Unavailable")",
            "Content-Type: \(isPage ? "text/html" : "text/plain"); charset=utf-8",
            "Content-Length: \(body.utf8.count)",
            "Cache-Control: no-store",
            "\(Self.headerName): \(identifier)",
            "Connection: close",
        ]
        if isPage {
            head.append("Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'")
        }
        let headData = Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        return request.method.uppercased() == "HEAD" ? headData : headData + Data(body.utf8)
    }

    private static func isNavigation(_ request: ParsedHTTPRequestHead) -> Bool {
        ["GET", "HEAD"].contains(request.method.uppercased()) && request.headers.contains {
            $0.name.caseInsensitiveCompare("Accept") == .orderedSame
                && $0.value.lowercased().contains("text/html")
        }
    }

    private static func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    // The script reloads once the answer no longer comes from this same page.
    // `redirect: manual` also recognizes services that answer with a redirect.
    private var html: String {
        """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(Self.escaped(title))</title>
        <noscript><meta http-equiv="refresh" content="2"></noscript>
        <style>
        body{margin:0;min-height:100vh;display:grid;place-items:center;background:#211046;color:#f9f7ff;font:16px/1.6 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif}
        main{max-width:32em;padding:32px;text-align:center}
        h1{margin:0 0 12px;font-size:26px;line-height:1.3;overflow-wrap:anywhere}
        p{margin:0;color:#cbbde4;overflow-wrap:anywhere}
        </style>
        </head>
        <body>
        <main><h1>\(Self.escaped(title))</h1><p>\(Self.escaped(detail))</p></main>
        <script>
        const check = async () => {
          try {
            const answer = await fetch(location.href, { method: "HEAD", cache: "no-store", redirect: "manual" });
            if (answer.headers.get("\(Self.headerName)") !== "\(identifier)") return location.reload();
          } catch {}
          setTimeout(check, 1000);
        };
        setTimeout(check, 1000);
        </script>
        </body>
        </html>
        """
    }
}
