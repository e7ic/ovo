import Foundation
import Testing
@testable import OvoCore

@Suite
struct ManagedHostsTests {
    @Test
    func removedMappingStaysRemovedAfterReloadWithoutDeletingRoute() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ovo-hosts-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let rule = GatewayRule(domain: "local.zjzw.cn", targetPort: 1889, scheme: .http, managesHosts: false)
        let store = RuleStore(fileURL: file)
        try await store.replace(with: [rule])
        let reloadedStore = RuleStore(fileURL: file)
        let reloaded = try await reloadedStore.load()
        #expect(reloaded == [rule])
        #expect(HostsFileReader.managedBlock(for: reloaded).isEmpty)
        #expect(await reloadedStore.matching(host: rule.domain, scheme: .http) == rule)
        #expect(ManagedHostsRecord.records(rules: reloaded, entries: []).first?.status == .removed)
    }

    @Test
    func renameShowsOldAndNewMappingUntilApplied() throws {
        let original = GatewayRule(domain: "local.zjzw.cn", targetPort: 1889, scheme: .https)
        let manual = "127.0.0.1 localhost\n192.168.1.3 manual.test # keep\n"
        let before = HostsFileReader.replacingManagedBlock(in: manual, rules: [original])
        var renamed = original
        renamed.domain = "new.zjzw.cn"
        let pending = ManagedHostsRecord.records(rules: [renamed], entries: HostsFileReader.parse(before))
        #expect(pending.first { $0.domain == original.domain }?.status == .pendingRemoval)
        #expect(pending.first { $0.domain == original.domain }?.ruleID == nil)
        #expect(pending.first { $0.domain == renamed.domain }?.status == .pendingAdd)
        let after = HostsFileReader.replacingManagedBlock(in: before, rules: [renamed])
        #expect(after.hasPrefix(manual))
        #expect(!after.contains(original.domain))
        let records = ManagedHostsRecord.records(rules: [renamed], entries: HostsFileReader.parse(after))
        #expect(records.count == 1)
        #expect(records.first?.status == .synced)
    }

    @Test
    func deletionPreservesManualSameNameAndOtherSites() {
        let original = GatewayRule(domain: "local.zjzw.cn", targetPort: 1889, scheme: .http)
        let other = GatewayRule(domain: "docs.test", targetPort: 4321, scheme: .http)
        let manual = "10.0.0.8 local.zjzw.cn # manual\n"
        let before = HostsFileReader.replacingManagedBlock(in: manual, rules: [original, other])
        var removed = original
        removed.managesHosts = false
        let pending = ManagedHostsRecord.records(rules: [removed, other], entries: HostsFileReader.parse(before))
        let record = pending.first { $0.domain == removed.domain }
        #expect(record?.status == .pendingRemoval)
        #expect(record?.unmanagedAddresses == ["10.0.0.8"])
        let after = HostsFileReader.replacingManagedBlock(in: before, rules: [removed, other])
        #expect(after.hasPrefix(manual))
        #expect(!after.contains("127.0.0.1 local.zjzw.cn"))
        #expect(after.contains("127.0.0.1 docs.test"))
        #expect(ManagedHostsRecord.records(rules: [removed, other], entries: HostsFileReader.parse(after))
            .first { $0.domain == removed.domain }?.status == .removed)
    }

    @Test
    func deletedLastSiteStillHasAnOwnedRecordToCleanUp() {
        let contents = "127.0.0.1 localhost\n\n# OVO BEGIN\n127.0.0.1 old.test\n# OVO END\n"
        let records = ManagedHostsRecord.records(rules: [], entries: HostsFileReader.parse(contents))
        #expect(records.count == 1)
        #expect(records.first?.status == .pendingRemoval)
        #expect(HostsFileReader.replacingManagedBlock(in: contents, rules: []) == "127.0.0.1 localhost\n")
    }

    @Test
    func incorrectManagedIPNeedsRepairAndManualEntriesAreNotOwned() {
        let rule = GatewayRule(domain: "local.zjzw.cn", targetPort: 1889, scheme: .http)
        let entries = HostsFileReader.parse("""
        10.0.0.2 manual.test
        # OVO BEGIN
        10.0.0.3 local.zjzw.cn
        # OVO END
        """)
        let records = ManagedHostsRecord.records(rules: [rule], entries: entries)
        #expect(records.count == 1)
        #expect(records.first?.status == .pendingUpdate)
        var paused = rule
        paused.isEnabled = false
        #expect(ManagedHostsRecord.records(rules: [paused], entries: []).first?.status == .paused)
    }
}
