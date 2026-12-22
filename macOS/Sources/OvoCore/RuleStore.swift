import Foundation

public actor RuleStore {
    private let fileURL: URL
    private var rules: [GatewayRule] = []

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
    }

    public func load() throws -> [GatewayRule] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            rules = []
            return rules
        }

        let data = try Data(contentsOf: fileURL)
        rules = try JSONDecoder().decode([GatewayRule].self, from: data)
        return rules
    }

    public func all() -> [GatewayRule] {
        rules
    }

    public func replace(with newRules: [GatewayRule]) throws {
        try persist(newRules)
        rules = newRules
    }

    public func upsert(_ rule: GatewayRule) throws {
        var updated = rules
        if let index = updated.firstIndex(where: { $0.id == rule.id }) {
            updated[index] = rule
        } else {
            updated.append(rule)
        }
        try replace(with: updated)
    }

    public func remove(id: UUID) throws {
        try replace(with: rules.filter { $0.id != id })
    }

    public func setEnabled(_ enabled: Bool, id: UUID) throws {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        var updated = rules
        updated[index].isEnabled = enabled
        try replace(with: updated)
    }

    public func matching(host: String, scheme: GatewayScheme) -> GatewayRule? {
        rules.first { $0.matches(host: host, scheme: scheme) }
    }

    /// The site for an address, including a paused one so the gateway can explain it.
    public func route(host: String, scheme: GatewayScheme) -> GatewayRule? {
        let domain = GatewayRule.normalized(host)
        let candidates = rules.filter { $0.domain == domain && $0.scheme == scheme }
        return candidates.first(where: \.isEnabled) ?? candidates.first
    }

    private func persist(_ snapshot: [GatewayRule]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
    }

    private static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        return base
            .appendingPathComponent("com.ovo.app", isDirectory: true)
            .appendingPathComponent("rules.json", isDirectory: false)
    }
}
