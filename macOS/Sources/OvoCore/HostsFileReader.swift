import Foundation

public enum HostsFileReader {
    public static func read(url: URL = URL(fileURLWithPath: "/etc/hosts")) throws -> [HostsEntry] {
        try parse(String(contentsOf: url, encoding: .utf8))
    }

    public static func parse(_ content: String) -> [HostsEntry] {
        var entries: [HostsEntry] = []
        var insideManagedBlock = false

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line == "# OVO BEGIN" {
                insideManagedBlock = true
                continue
            }
            if line == "# OVO END" {
                insideManagedBlock = false
                continue
            }
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }

            let uncommented = line.split(separator: "#", maxSplits: 1).first.map(String.init) ?? ""
            let parts = uncommented.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count >= 2 else { continue }

            entries.append(
                HostsEntry(
                    address: parts[0],
                    hostnames: Array(parts.dropFirst()),
                    isManagedByOvo: insideManagedBlock
                )
            )
        }

        return entries
    }

    public static func managedBlock(for rules: [GatewayRule], testDomainsCovered: Bool = false) -> String {
        let domains = Set(rules.filter { $0.needsHostsRecord(testDomainsCovered: testDomainsCovered) }.map(\.domain)).sorted()
        guard !domains.isEmpty else { return "" }

        let lines = domains.map { "127.0.0.1 \($0)" }.joined(separator: "\n")
        return "# OVO BEGIN\n\(lines)\n# OVO END"
    }

    public static func replacingManagedBlock(
        in content: String,
        rules: [GatewayRule],
        testDomainsCovered: Bool = false
    ) -> String {
        var output: [String] = []
        var insideManagedBlock = false

        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "# OVO BEGIN" {
                insideManagedBlock = true
                continue
            }
            if trimmed == "# OVO END" {
                insideManagedBlock = false
                continue
            }
            if !insideManagedBlock {
                output.append(line)
            }
        }

        while output.last?.isEmpty == true {
            output.removeLast()
        }
        let block = managedBlock(for: rules, testDomainsCovered: testDomainsCovered)
        if !block.isEmpty {
            if !output.isEmpty { output.append("") }
            output.append(block)
        }
        return output.joined(separator: "\n") + "\n"
    }
}
