import Foundation
import OvoLocalDNS

/// Combines persisted site intent with records actually present in OVO's Hosts block.
/// The block survives site removal and app restarts, so stale mappings remain visible.
public struct ManagedHostsRecord: Identifiable, Equatable, Sendable {
    public enum Status: String, Sendable {
        case synced = "已写入"
        case pendingAdd = "待写入"
        case pendingUpdate = "待修正"
        case pendingRemoval = "待删除"
        case removed = "已移除"
        case paused = "站点已暂停"
        case covered = "不需要记录"
        case leftover = "可清理"

        public var needsSync: Bool {
            self == .pendingAdd || self == .pendingUpdate || self == .pendingRemoval
        }

        /// A leftover record only needs cleanup; it never keeps a site from working.
        public var blocksAccess: Bool {
            self == .pendingAdd || self == .pendingUpdate
        }
    }

    public var id: String { domain }
    public let domain: String
    public let ruleID: UUID?
    public let addresses: [String]
    public let unmanagedAddresses: [String]
    public let status: Status

    public static func records(
        rules: [GatewayRule],
        entries: [HostsEntry],
        testDomainsCovered: Bool = false
    ) -> [Self] {
        var managed: [String: Set<String>] = [:]
        var unmanaged: [String: Set<String>] = [:]
        for entry in entries {
            for hostname in entry.hostnames {
                let domain = GatewayRule.normalized(hostname)
                if entry.isManagedByOvo { managed[domain, default: []].insert(entry.address) }
                else { unmanaged[domain, default: []].insert(entry.address) }
            }
        }
        return Set(rules.map(\.domain)).union(managed.keys).sorted().map { domain in
            let rule = rules.first { $0.domain == domain }
            let addresses = (managed[domain] ?? []).sorted()
            // Pausing keeps an existing mapping, so it never needs authorization.
            // A paused site that has no mapping gets one when it is resumed.
            let isPausedWithoutMapping = rule?.isEnabled == false && addresses.isEmpty
            let status: Status
            if testDomainsCovered, TestDomainSetup.covers(domain) {
                // An old record points at the same address as the `.test` setting. A
                // wrong address would win over it, so that still has to be corrected.
                status = addresses.contains { $0 != "127.0.0.1" } ? .pendingUpdate
                    : addresses.isEmpty ? .covered : .leftover
            } else if rule?.managesHosts == true, !isPausedWithoutMapping {
                status = addresses.isEmpty ? .pendingAdd : addresses == ["127.0.0.1"] ? .synced : .pendingUpdate
            } else if !addresses.isEmpty {
                status = .pendingRemoval
            } else {
                status = rule?.managesHosts == false ? .removed : .paused
            }
            return Self(domain: domain, ruleID: rule?.id, addresses: addresses,
                        unmanagedAddresses: (unmanaged[domain] ?? []).sorted(), status: status)
        }
    }
}
