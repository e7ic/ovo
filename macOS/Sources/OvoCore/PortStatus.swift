import Darwin
import Foundation

public enum PortStatus {
    /// Whether something accepts connections on a loopback port. Sends no data.
    public static func isListening(host: String, port: UInt16) -> Bool {
        let hosts = host == "localhost" ? ["127.0.0.1", "::1"] : [host]
        return hosts.contains { connects(to: $0, port: port) }
    }

    private static func connects(to host: String, port: UInt16) -> Bool {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &list) == 0, let address = list else { return false }
        defer { freeaddrinfo(address) }
        let descriptor = socket(address.pointee.ai_family, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { return false }
        if connect(descriptor, address.pointee.ai_addr, address.pointee.ai_addrlen) == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var event = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
        guard poll(&event, 1, 300) == 1 else { return false }
        var failure: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        return getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &failure, &length) == 0 && failure == 0
    }

    public struct Owner: Equatable, Sendable {
        public let port: UInt16
        public let processName: String?

        public init(port: UInt16, processName: String?) {
            self.port = port
            self.processName = processName
        }
    }

    /// Who occupies 80 or 443 when OVO's entry cannot start. These ports usually
    /// belong to root, whose sockets only `netstat` reports to a normal user.
    public static func entryOwner() -> Owner? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        process.arguments = ["-anv", "-p", "tcp"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        for port in [UInt16(443), 80] {
            let names = listeners(port: port, netstat: text).map { listener in
                let name = ServiceScanner.processName(listener.pid)
                return name.isEmpty ? listener.name ?? "" : name
            }
            // Another program can listen on other addresses next to OVO's entry.
            if names.contains(where: { $0 == "OvoPortService" || $0.hasPrefix("dev.ovo") }) { continue }
            if let name = names.first { return Owner(port: port, processName: name.isEmpty ? nil : name) }
        }
        return nil
    }

    /// The columns after the state differ between macOS versions, so the header says
    /// where the process is. It is a number, or `name:number` on newer systems.
    static func listeners(port: UInt16, netstat: String) -> [(pid: pid_t, name: String?)] {
        var offset: Int?
        var found: [(pid: pid_t, name: String?)] = []
        for line in netstat.split(separator: "\n") {
            let columns = line.split(whereSeparator: \.isWhitespace).map(String.init)
            if let state = columns.firstIndex(of: "(state)"),
               let process = columns.firstIndex(where: { $0 == "pid" || $0.hasSuffix(":pid") })
            {
                offset = process - state
                continue
            }
            guard let offset, columns.count > 5, columns[0].hasPrefix("tcp"),
                  columns[3].hasSuffix(".\(port)"),
                  let state = columns.firstIndex(of: "LISTEN"), state + offset < columns.count
            else { continue }
            if let pid = pid_t(columns[state + offset]) {
                found.append((pid, nil))
                continue
            }
            // A process name can contain spaces.
            var words: [String] = []
            for column in columns[(state + offset)...] {
                let parts = column.split(separator: ":", omittingEmptySubsequences: false)
                if parts.count > 1, let last = parts.last, let pid = pid_t(last) {
                    words.append(parts.dropLast().joined(separator: ":"))
                    found.append((pid, words.joined(separator: " ")))
                    break
                }
                words.append(column)
            }
        }
        return found
    }
}
