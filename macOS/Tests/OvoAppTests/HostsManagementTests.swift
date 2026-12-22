import Foundation
import OvoCore
import Testing
@testable import Ovo

@Suite @MainActor
struct HostsManagementTests {
    private func previewModel(hostsOnly: Bool = true) async throws -> AppModel {
        let model = AppModel(environment: ["OVO_PREVIEW": "1", "OVO_PREVIEW_HOSTS_ONLY": hostsOnly ? "1" : "0"])
        for _ in 0..<1000 {
            if !model.isLoadingSites { break }
            await Task.yield()
        }
        try #require(!model.isLoadingSites)
        return model
    }

    @Test
    func removeEditAndRestoreKeepActualStateUntilExplicitApply() async throws {
        let model = try await previewModel()
        let rule = try #require(model.rules.first)
        #expect(await model.setHostsManaged(false, id: rule.id))
        #expect(model.managedHostsRecords.first { $0.ruleID == rule.id }?.status == .pendingRemoval)
        #expect(model.hosts.contains { $0.hostnames.contains(rule.domain) })
        #expect(await model.saveSite(existingID: rule.id, displayName: "Renamed", domain: "local.zjzw.cn",
                                    upstreamURL: "localhost:1889", scheme: .http))
        #expect(model.rules.first { $0.id == rule.id }?.managesHosts == false)
        #expect(model.managedHostsRecords.first { $0.domain == rule.domain }?.status == .pendingRemoval)
        model.synchronizeHosts()
        #expect(!model.hostsNeedSync)
        #expect(model.managedHostsRecords.first { $0.ruleID == rule.id }?.status == .removed)
        #expect(await model.setHostsManaged(true, id: rule.id))
        #expect(model.managedHostsRecords.first { $0.ruleID == rule.id }?.status == .pendingAdd)
        model.synchronizeHosts()
        #expect(model.managedHostsRecords.first { $0.ruleID == rule.id }?.status == .synced)
    }

    @Test
    func deleteSiteLeavesMappingVisibleUntilCleanup() async throws {
        let model = try await previewModel()
        let rule = try #require(model.rules.first)
        #expect(await model.deleteSite(id: rule.id))
        let orphan = model.managedHostsRecords.first { $0.domain == rule.domain }
        #expect(orphan?.ruleID == nil)
        #expect(orphan?.status == .pendingRemoval)
        model.synchronizeHosts()
        #expect(!model.managedHostsRecords.contains { $0.domain == rule.domain })
    }

    @Test
    func pausingResumingOrDeletingOneSiteLeavesTheRestReady() async throws {
        let model = try await previewModel()
        let rule = try #require(model.rules.first)
        let others = model.rules.dropFirst()
        #expect(model.isSystemReady)

        #expect(await model.setSiteEnabled(false, id: rule.id))
        #expect(!model.hostsNeedSync)
        #expect(model.isSystemReady && model.isGatewayRunning)
        #expect(await model.setSiteEnabled(true, id: rule.id))
        #expect(!model.hostsNeedSync)
        #expect(model.rules.first { $0.id == rule.id }.map(model.isSiteReady) == true)

        #expect(await model.deleteSite(id: rule.id))
        #expect(model.hostsNeedSync)
        #expect(model.isSystemReady && model.isGatewayRunning)
        #expect(others.allSatisfy(model.isSiteReady))
    }

    @Test
    func coveredTestSitesNeverNeedAuthorizationButCustomDomainsDo() async throws {
        let model = try await previewModel(hostsOnly: false)
        #expect(model.hosts.isEmpty && !model.hostsNeedSync)
        #expect(model.rules.allSatisfy(model.isSiteReady))
        for index in 1...5 {
            #expect(await model.saveSite(displayName: "Site \(index)", domain: "site-\(index).test", upstreamURL: "\(4_000 + index)"))
        }
        let first = try #require(model.rules.first)
        #expect(await model.saveSite(existingID: first.id, displayName: "Renamed", domain: "renamed.test", upstreamURL: "5173"))
        #expect(await model.deleteSite(id: try #require(model.rules.last).id))
        #expect(!model.hostsNeedSync && model.isSystemReady)
        #expect(model.rules.count == 7 && model.rules.allSatisfy(model.isSiteReady))

        #expect(await model.saveSite(displayName: "Custom", domain: "local.zjzw.cn", upstreamURL: "1889"))
        #expect(model.hostsNeedSync && !model.isSystemReady)
        #expect(model.rules.filter { $0.domain.hasSuffix(".test") }.allSatisfy(model.isSiteReady))
        model.synchronizeHosts()
        #expect(model.isSystemReady)
        #expect(model.hosts.flatMap(\.hostnames) == ["local.zjzw.cn"])
    }
}
