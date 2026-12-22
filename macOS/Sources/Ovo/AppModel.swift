import AppKit
import Foundation
import OvoCore
import OvoLocalDNS
import ServiceManagement
import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case overview = "总览"
    case rules = "规则"
    case certificates = "证书"
    case hosts = "Hosts"

    var id: String { rawValue }
}

enum MethodFilter: String, CaseIterable, Identifiable {
    case all = "全部方法"
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
    case options = "OPTIONS"
    case connect = "CONNECT"

    var id: String { rawValue }
}

enum StatusFilter: String, CaseIterable, Identifiable {
    case all = "全部状态"
    case success = "2xx"
    case redirect = "3xx"
    case clientError = "4xx"
    case serverError = "5xx"

    var id: String { rawValue }
}

@MainActor
final class AppModel: ObservableObject {
    static let internalHTTPPort: UInt16 = 9_080
    static let internalHTTPSPort: UInt16 = 9_443

    @Published var selectedSection: AppSection = .overview
    @Published var gatewayState: GatewayRuntimeState
    @Published var isCapturePaused = false
    @Published var searchText = ""
    @Published var methodFilter: MethodFilter = .all
    @Published var statusFilter: StatusFilter = .all
    @Published var records: [TrafficRecord]
    @Published var selectedRecordID: UUID?
    @Published var rules: [GatewayRule] = []
    @Published var hosts: [HostsEntry] = []
    @Published var session: CaptureSessionManifest
    @Published var savedSessions: [CaptureSessionManifest] = []
    @Published var errorMessage: String?
    @Published var certificateStatus = "未生成"
    @Published var isCertificateTrusted = false
    @Published var portServiceStatus: PortServiceStatus = .notInstalled
    @Published var hostsNeedSync = false
    /// `.test` names reach this Mac without a Hosts record for each site.
    @Published private(set) var testDomainsCovered = false
    @Published private(set) var testDomainState: TestDomainSetup.State = .missing
    @Published private(set) var isPortServiceCurrent = false
    @Published private(set) var hostsReadFailed = false
    @Published var isSystemSetupWorking = false
    @Published var captureBodyLimitSelection: Int
    @Published var corsOverrideEnabled: Bool
    @Published var showSensitiveValues: Bool
    @Published var startGatewayAtLaunch: Bool
    @Published private(set) var isSavingSite = false
    @Published private(set) var isLoadingSites = true
    @Published private(set) var lastSavedSiteID: UUID?
    /// Running development services that no site uses yet.
    @Published private(set) var discoveredServices: [DiscoveredService] = []
    @Published private(set) var siteConnections: [UUID: SiteConnection] = [:]
    @Published private(set) var ignoredProjects: Set<String> = []
    /// Another program that keeps OVO's entry from starting.
    @Published private(set) var entryConflict: PortStatus.Owner?
    @Published private(set) var opensAtLogin = false
    /// Tells the user that a site moved to another port by itself.
    @Published var followMessage: String?

    let isPreviewMode: Bool
    private let ruleStore: RuleStore
    private let sessionStore: SessionStore
    private let certificateManager: LocalCertificateManager
    private let systemSetupManager: SystemSetupManager
    private var gateway: HTTPGateway!
    private var hostsSynchronizationTask: Task<Void, Never>?
    private var ruleLoadFailed = false
    private var activeHTTPSDomains: Set<String> = []
    private var testDomainCheck: Task<Void, Never>?
    private let serviceDirectory: ServiceDirectory
    private var latestServices: [DiscoveredService] = []
    private var checkedRules: Set<GatewayRule> = []
    private var reachableRules: Set<GatewayRule> = []
    private var isRefreshingServices = false
    private var portWrite: Task<Void, Never>?
    private var monitor: Task<Void, Never>?
    private var isPanelVisible = false
    private static let ignoredProjectsKey = "ignoredProjects"
    private static let testDomainsVerifiedKey = "testDomainsVerified"

    init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        scan: (@Sendable () -> [DiscoveredService])? = nil
    ) {
        let defaults = UserDefaults.standard
        isPreviewMode = environment["OVO_PREVIEW"] == "1" || CommandLine.arguments.contains("--preview")
        ruleStore = RuleStore()
        sessionStore = SessionStore()
        certificateManager = LocalCertificateManager()
        systemSetupManager = SystemSetupManager()
        let sampleScan: @Sendable () -> [DiscoveredService] = { PreviewProjects.services }
        serviceDirectory = ServiceDirectory(scan: scan ?? (isPreviewMode ? sampleScan : ServiceScanner.scan))

        captureBodyLimitSelection = defaults.object(forKey: "captureBodyLimit") as? Int ?? 1
        corsOverrideEnabled = defaults.bool(forKey: "corsOverrideEnabled")
        showSensitiveValues = defaults.bool(forKey: "showSensitiveValues")
        startGatewayAtLaunch = defaults.bool(forKey: "startGatewayAtLaunch")

        let initialRecords = isPreviewMode ? SampleData.records : []
        records = initialRecords
        selectedRecordID = initialRecords.first?.id
        session = CaptureSessionManifest(records: initialRecords)
        gatewayState = isPreviewMode ? .running(port: 80) : .stopped
        if isPreviewMode {
            portServiceStatus = .enabled
            certificateStatus = "已生成并受信任"
            isCertificateTrusted = true
            isPortServiceCurrent = true
            // Lets tests exercise a Mac where every site needs a Hosts record.
            testDomainsCovered = environment["OVO_PREVIEW_HOSTS_ONLY"] != "1"
            testDomainState = testDomainsCovered ? .installed : .ownedByAnotherTool
            startGatewayAtLaunch = true
            opensAtLogin = true
            if environment["OVO_PREVIEW_CONFLICT"] == "1" {
                portServiceStatus = .unavailable
                entryConflict = PortStatus.Owner(port: 443, processName: "nginx")
            }
            if environment["OVO_PREVIEW_FIRST_RUN"] == "1" {
                gatewayState = .stopped
                portServiceStatus = .notInstalled
                certificateStatus = "未生成"
                isCertificateTrusted = false
                isPortServiceCurrent = false
                testDomainsCovered = false
                testDomainState = .missing
            }
        } else {
            ignoredProjects = Set(defaults.stringArray(forKey: Self.ignoredProjectsKey) ?? [])
        }
        let isFirstRunPreview = isPreviewMode && environment["OVO_PREVIEW_FIRST_RUN"] == "1"

        gateway = HTTPGateway(
            ruleLookup: { [ruleStore] host, scheme in
                await ruleStore.route(host: host, scheme: scheme)
            },
            targetLookup: { [weak self, ruleStore, serviceDirectory] rule in
                guard rule.projectPath != nil else {
                    return .address(host: rule.targetHost, port: rule.targetPort)
                }
                let target = await serviceDirectory.gatewayTarget(for: rule, rules: await ruleStore.all())
                if case let .address(_, port) = target, port != rule.targetPort {
                    // Remember the new port even while the panel is closed.
                    Task { await self?.refreshServices() }
                }
                return target
            },
            recordSink: { _ in },
            stateSink: { [weak self] state in
                await self?.setGatewayState(state)
            }
        )
        updateGatewayOptions()

        Task { await bootstrap(isFirstRunPreview: isFirstRunPreview) }
    }

    var isGatewayRunning: Bool {
        if case .running = gatewayState { return true }
        return false
    }

    var managedHostsRecords: [ManagedHostsRecord] {
        ManagedHostsRecord.records(rules: rules, entries: hosts, testDomainsCovered: testDomainsCovered)
    }

    /// Whether saving a site under this name works without administrator approval.
    func isCoveredTestDomain(_ domain: String) -> Bool {
        testDomainsCovered && TestDomainSetup.covers(GatewayRule.normalized(domain))
    }

    /// The setup step that ends password prompts for `.test` sites is still open.
    var canEnableTestDomains: Bool {
        !testDomainsCovered && (testDomainState == .missing || testDomainState == .outdated
            || (testDomainState == .installed && !isPortServiceCurrent))
    }

    var isGatewayBusy: Bool {
        gatewayState == .starting || isSystemSetupWorking
    }

    var isPortServiceEnabled: Bool {
        portServiceStatus == .enabled
    }

    var requiresHTTPSCertificate: Bool {
        rules.contains { $0.isEnabled && $0.scheme == .https }
    }

    /// Everything the running gateway itself needs. Hosts records belong to single
    /// sites, so a pending one must not keep the other sites from starting.
    private var canStartGateway: Bool {
        isPortServiceEnabled && (!requiresHTTPSCertificate || isCertificateTrusted)
    }

    private var hostsBlockAccess: Bool {
        hostsReadFailed || managedHostsRecords.contains { $0.status.blocksAccess }
    }

    var isSystemReady: Bool {
        canStartGateway && !hostsBlockAccess
    }

    func isSiteReady(_ rule: GatewayRule) -> Bool {
        rule.isEnabled && isSiteAccessReady(rule)
            && (rule.scheme != .https || isCertificateTrusted)
    }

    func isSiteAccessReady(_ rule: GatewayRule) -> Bool {
        guard isPortServiceEnabled else { return false }
        let mappings = hosts.filter { entry in
            entry.hostnames.contains { GatewayRule.normalized($0) == rule.domain }
        }
        // A different site's pending mapping must not disable an already working site.
        // Conflicting unmanaged entries remain visible and cannot be silently rewritten.
        return (isCoveredTestDomain(rule.domain) || !mappings.isEmpty)
            && mappings.allSatisfy { $0.address == "127.0.0.1" }
    }

    var gatewayStatusText: String {
        switch gatewayState {
        case .stopped: "已停止"
        case .starting: "启动中"
        case .running: "运行中"
        case .failed: "需要处理"
        }
    }

    var gatewayAddressText: String {
        if isPreviewMode { return "标准入口 80 · 443" }
        if isGatewayRunning, isPortServiceEnabled {
            return isCertificateTrusted ? "标准入口 80 · 443" : "标准入口 80 · HTTPS 待启用"
        }
        return isPortServiceEnabled ? "标准入口 80 · 443" : "端口服务未安装"
    }

    var averageLatency: Int {
        let values = records.filter { $0.durationMilliseconds > 0 }.map(\.durationMilliseconds)
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / values.count
    }

    var currentLatency: Int {
        selectedRecord?.durationMilliseconds ?? records.first?.durationMilliseconds ?? 0
    }

    var filteredRecords: [TrafficRecord] {
        records.filter { record in
            let matchesSearch: Bool
            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                matchesSearch = true
            } else {
                let needle = searchText.lowercased()
                matchesSearch = record.host.lowercased().contains(needle)
                    || record.request.path.lowercased().contains(needle)
            }

            let matchesMethod = methodFilter == .all
                || record.request.method.uppercased() == methodFilter.rawValue
            let status = record.statusCode ?? 0
            let matchesStatus: Bool
            switch statusFilter {
            case .all: matchesStatus = true
            case .success: matchesStatus = (200..<300).contains(status)
            case .redirect: matchesStatus = (300..<400).contains(status)
            case .clientError: matchesStatus = (400..<500).contains(status)
            case .serverError: matchesStatus = status >= 500
            }
            return matchesSearch && matchesMethod && matchesStatus
        }
    }

    var selectedRecord: TrafficRecord? {
        guard let selectedRecordID else { return nil }
        return records.first { $0.id == selectedRecordID }
    }

    func toggleGateway() {
        guard !isLoadingSites, !isSavingSite, !ruleLoadFailed else { return }
        updateStartAtLaunch(!isGatewayRunning)
        guard !isPreviewMode else {
            gatewayState = isGatewayRunning ? .stopped : .running(port: 80)
            return
        }
        if isGatewayRunning {
            stopGateway()
            return
        }
        Task { await startGateway(performSystemSetup: false) }
    }

    /// Quitting stops forwarding without forgetting that the user wants it on.
    func stopGateway() {
        guard !isPreviewMode, isGatewayRunning else { return }
        gateway.stop()
        gatewayState = .stopped
    }

    func completeSystemSetup() {
        guard !isLoadingSites, !isSavingSite, !ruleLoadFailed else { return }
        guard !isPreviewMode else {
            portServiceStatus = .enabled
            isPortServiceCurrent = true
            testDomainState = .installed
            testDomainsCovered = true
            certificateStatus = "已生成并受信任"
            isCertificateTrusted = true
            gatewayState = .running(port: 80)
            synchronizeHosts()
            return
        }
        // Running sites stay available while macOS asks for authorization.
        Task { await startGateway(performSystemSetup: true) }
    }

    func installPortService() {
        guard !isPreviewMode else { return }
        Task {
            isSystemSetupWorking = true
            defer { isSystemSetupWorking = false }
            do {
                try await Task.detached { [systemSetupManager] in
                    try systemSetupManager.installPortService()
                }.value
                refreshSystemStatus()
            } catch {
                errorMessage = "安装端口服务失败：\(error.localizedDescription)"
            }
        }
    }

    func uninstallPortService() {
        guard !isPreviewMode else { return }
        gateway.stop()
        gatewayState = .stopped
        Task {
            isSystemSetupWorking = true
            defer { isSystemSetupWorking = false }
            do {
                try await Task.detached { [systemSetupManager] in
                    try systemSetupManager.uninstallPortService()
                }.value
                refreshSystemStatus()
            } catch {
                errorMessage = "移除端口服务失败：\(error.localizedDescription)"
            }
        }
    }

    func installAndTrustCertificate() {
        guard !isPreviewMode else { return }
        Task {
            isSystemSetupWorking = true
            let wasRunning = isGatewayRunning
            var operationError: String?
            if wasRunning {
                gateway.stop()
                gatewayState = .stopped
            }
            do {
                let certificateURL = try await Task.detached { [certificateManager] in
                    try certificateManager.createRootIfNeeded()
                    return certificateManager.rootCertificateURL
                }.value
                try await systemSetupManager.trustRootCertificate(at: certificateURL)
                refreshCertificateStatus()
                guard isCertificateTrusted else {
                    throw SystemSetupError.commandFailed("根证书尚未获得 HTTPS 信任，请完成系统授权后重试。")
                }
            } catch {
                refreshCertificateStatus()
                operationError = "安装证书失败：\(error.localizedDescription)"
            }
            isSystemSetupWorking = false
            if wasRunning {
                await startGateway(performSystemSetup: false)
            }
            if let operationError {
                errorMessage = operationError
            }
        }
    }

    func removeCertificate() {
        guard !isPreviewMode else { return }
        Task {
            isSystemSetupWorking = true
            let wasRunning = isGatewayRunning
            var operationError: String?
            if wasRunning {
                gateway.stop()
                gatewayState = .stopped
            }
            do {
                try await Task.detached { [systemSetupManager, certificateManager] in
                    try systemSetupManager.removeRootCertificate()
                    try certificateManager.deleteLocalMaterial()
                }.value
                refreshCertificateStatus()
            } catch {
                operationError = "移除证书失败：\(error.localizedDescription)"
            }
            isSystemSetupWorking = false
            if wasRunning {
                await startGateway(performSystemSetup: false)
            }
            if let operationError {
                errorMessage = operationError
            }
        }
    }

    func exportCertificate() {
        guard !isPreviewMode else { return }
        guard certificateManager.currentState().isGenerated else { return }
        do {
            try systemSetupManager.exportRootCertificate(from: certificateManager.rootCertificateURL)
        } catch {
            errorMessage = "导出证书失败：\(error.localizedDescription)"
        }
    }

    func synchronizeHosts() {
        guard !ruleLoadFailed else {
            errorMessage = "站点配置无法读取。为保留已有映射，请修复配置后再应用 Hosts。"
            return
        }
        guard !isSavingSite, !isLoadingSites, !isSystemSetupWorking else { return }
        if isPreviewMode {
            hosts = HostsFileReader.parse(
                HostsFileReader.managedBlock(for: rules, testDomainsCovered: testDomainsCovered)
            )
            refreshHosts()
            return
        }
        scheduleHostsSynchronization()
    }

    func toggleCapturePause() {
        isCapturePaused.toggle()
    }

    func clearTraffic() {
        records.removeAll()
        selectedRecordID = nil
        session = CaptureSessionManifest()
        if !isPreviewMode { Task { try? await sessionStore.discardUnsavedSessions() } }
    }

    func saveSession() {
        guard !isPreviewMode else { return }
        session.records = records
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let name = "OVO 会话 \(formatter.string(from: Date()))"

        Task {
            do {
                session = try await sessionStore.save(session, named: name)
                savedSessions = try await sessionStore.savedSessions()
            } catch {
                errorMessage = "保存会话失败：\(error.localizedDescription)"
            }
        }
    }

    func loadSession(_ savedSession: CaptureSessionManifest) {
        session = savedSession
        records = savedSession.records
        selectedRecordID = records.first?.id
    }

    func deleteSavedSession(_ savedSession: CaptureSessionManifest) {
        guard !isPreviewMode else { return }
        Task {
            do {
                try await sessionStore.deleteSavedSession(id: savedSession.id)
                savedSessions = try await sessionStore.savedSessions()
                if session.id == savedSession.id {
                    clearTraffic()
                }
            } catch {
                errorMessage = "删除会话失败：\(error.localizedDescription)"
            }
        }
    }

    @discardableResult
    func saveSite(
        existingID: UUID? = nil,
        displayName: String,
        domain: String,
        upstreamURL: String,
        scheme: GatewayScheme = .https,
        iconName: String = "globe",
        projectPath: String? = nil
    ) async -> Bool {
        do {
            let isExistingProject = projectPath != nil && existingID != nil
            // A following site finds its own port, starting from the one it has.
            var upstream = isExistingProject
                ? rules.first { $0.id == existingID }?.upstreamURL?.absoluteString ?? upstreamURL : upstreamURL
            let digits = upstream.trimmingCharacters(in: .whitespacesAndNewlines)
            // Many development servers listen on ::1 only. The name reaches both addresses.
            if UInt16(digits) != nil { upstream = "localhost:\(digits)" }
            let value = try SiteConfigurationValidator.validate(
                name: displayName, domain: domain, upstreamURL: upstream,
                existingRules: rules, excludingID: existingID
            )
            let existing = rules.first { $0.id == existingID }
            if existingID != nil, existing == nil {
                errorMessage = "这个站点已被删除，请重新打开编辑器。"
                return false
            }
            let rule = GatewayRule(
                id: existing?.id ?? UUID(), domain: value.domain,
                targetHost: value.targetHost, targetPort: value.targetPort,
                scheme: scheme, isEnabled: existing?.isEnabled ?? true,
                displayName: value.displayName, isFavorite: existing?.isFavorite ?? false,
                iconName: ["studio", "api", "docs", "globe"].contains(iconName) ? iconName : "globe",
                managesHosts: existing?.managesHosts ?? true,
                projectPath: projectPath,
                siblingPorts: projectPath != nil && projectPath == existing?.projectPath
                    ? existing?.siblingPorts ?? []
                    : latestServices.filter { projectPath != nil && $0.projectPath == projectPath }
                        .map(\.port).filter { $0 != value.targetPort }
            )
            var updated = rules
            if let index = updated.firstIndex(where: { $0.id == rule.id }) {
                updated[index] = rule
            } else {
                updated.append(rule)
            }
            guard await persistSiteChanges(updated) else { return false }
            lastSavedSiteID = rule.id
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func setSiteEnabled(_ enabled: Bool, id: UUID) async -> Bool {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return false }
        var updated = rules
        updated[index].isEnabled = enabled
        return await persistSiteChanges(updated)
    }

    @discardableResult
    func setHostsManaged(_ enabled: Bool, id: UUID) async -> Bool {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return false }
        var updated = rules
        updated[index].managesHosts = enabled
        return await persistSiteChanges(updated)
    }

    @discardableResult
    func deleteSite(id: UUID) async -> Bool {
        guard rules.contains(where: { $0.id == id }) else { return false }
        return await persistSiteChanges(rules.filter { $0.id != id })
    }

    /// Puts a deleted site back where it was.
    @discardableResult
    func restoreSite(_ rule: GatewayRule, at index: Int) async -> Bool {
        guard !rules.contains(where: { $0.id == rule.id || $0.domain == rule.domain }) else {
            errorMessage = "\(rule.domain) 已被另一个地址使用，没有恢复。"
            return false
        }
        var updated = rules
        updated.insert(rule, at: min(index, updated.count))
        return await persistSiteChanges(updated)
    }

    @discardableResult
    func toggleFavorite(id: UUID) async -> Bool {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return false }
        var updated = rules
        updated[index].isFavorite.toggle()
        return await persistSiteChanges(updated)
    }

    // MARK: - Running projects

    func setPanelVisible(_ visible: Bool) {
        guard isPanelVisible != visible else { return }
        isPanelVisible = visible
        guard !isPreviewMode, !isLoadingSites else { return }
        if visible, !isSystemReady { refreshSystemStatus() }
        startMonitoring()
    }

    /// Looks often only while someone is looking. With the panel closed, the gateway
    /// finds a moved port itself when a request arrives.
    private func startMonitoring() {
        monitor?.cancel()
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if isPanelVisible { await refreshServices() }
                if portServiceStatus == .unavailable { await recheckEntry() }
                let interval: UInt64 = isPanelVisible ? 2 : 15
                try? await Task.sleep(nanoseconds: interval * 1_000_000_000)
            }
        }
    }

    func refreshServices(maximumAge: TimeInterval = 1) async {
        guard !isLoadingSites, !isRefreshingServices else { return }
        isRefreshingServices = true
        defer { isRefreshingServices = false }
        let services = await serviceDirectory.services(maximumAge: maximumAge)
        let unseen = rules.filter { $0.isEnabled && $0.projectPath == nil && !Self.serves(services, $0) }
        let reachable = isPreviewMode ? [] : await Task.detached {
            unseen.filter { PortStatus.isListening(host: $0.targetHost, port: $0.targetPort) }
        }.value
        latestServices = services
        checkedRules = Set(unseen)
        reachableRules = Set(reachable)
        // A save in progress applies these itself. Writing ports now could undo it on disk.
        guard !isSavingSite else { return }
        applyServices()
    }

    private static func serves(_ services: [DiscoveredService], _ rule: GatewayRule) -> Bool {
        services.contains {
            $0.port == rule.targetPort && ($0.host == rule.targetHost || rule.targetHost == "localhost")
        }
    }

    private func applyServices() {
        followProjectPorts()
        var connections: [UUID: SiteConnection] = [:]
        for rule in rules {
            if rule.projectPath != nil {
                switch ServiceMatcher.target(for: rule, services: latestServices, rules: rules) {
                case let .running(_, port): connections[rule.id] = .running(port: port)
                case .notRunning: connections[rule.id] = .waiting
                case let .ambiguous(ports): connections[rule.id] = .choosePort(ports)
                }
            } else if Self.serves(latestServices, rule) || reachableRules.contains(rule) {
                connections[rule.id] = .running(port: rule.targetPort)
            } else if checkedRules.contains(rule) || isPreviewMode {
                connections[rule.id] = .waiting
            }
        }
        if siteConnections != connections { siteConnections = connections }
        let unclaimed = ServiceMatcher.unclaimed(services: latestServices, rules: rules, ignored: ignoredProjects)
        if discoveredServices != unclaimed { discoveredServices = unclaimed }
    }

    /// Records where following sites are now. The gateway already uses the new port.
    private func followProjectPorts() {
        guard !ruleLoadFailed else { return }
        var updated = rules
        for index in updated.indices where updated[index].projectPath != nil {
            guard case let .running(host, port) = ServiceMatcher.target(
                for: updated[index], services: latestServices, rules: updated
            ) else { continue }
            updated[index].siblingPorts = ServiceMatcher.siblingPorts(
                of: updated[index], connectedTo: port, services: latestServices
            )
            updated[index].targetHost = host
            updated[index].targetPort = port
        }
        guard updated != rules else { return }
        for (old, new) in zip(rules, updated) where old.targetPort != new.targetPort {
            followMessage = "\(new.displayName) 换到了 :\(new.targetPort)，地址不变。"
        }
        rules = updated
        guard !isPreviewMode else { return }
        let previousWrite = portWrite
        portWrite = Task { [ruleStore] in
            await previousWrite?.value
            try? await ruleStore.replace(with: updated)
        }
    }

    func suggestion(for service: DiscoveredService) -> SiteSuggestion? {
        service.projectPath.map {
            SiteSuggestion(projectPath: $0, port: service.port, existingDomains: Set(rules.map(\.domain)))
        }
    }

    @discardableResult
    func addSite(for service: DiscoveredService) async -> Bool {
        guard let suggestion = suggestion(for: service) else { return false }
        let host = service.host.contains(":") ? "[\(service.host)]" : service.host
        return await saveSite(
            displayName: suggestion.name, domain: suggestion.domain,
            upstreamURL: "\(host):\(service.port)", iconName: suggestion.iconName,
            projectPath: service.projectPath
        )
    }

    /// Settles which of a project's ports a site uses, and remembers the others.
    @discardableResult
    func choosePort(_ port: UInt16, id: UUID) async -> Bool {
        guard let index = rules.firstIndex(where: { $0.id == id }),
              let service = latestServices.first(where: {
                  $0.port == port && $0.projectPath == rules[index].projectPath
              })
        else { return false }
        var updated = rules
        updated[index].siblingPorts = ServiceMatcher.siblingPorts(
            of: updated[index], connectedTo: port, services: latestServices
        )
        updated[index].targetHost = service.host
        updated[index].targetPort = port
        return await persistSiteChanges(updated)
    }

    func candidatePorts(for rule: GatewayRule) -> [UInt16] {
        ServiceMatcher.candidatePorts(for: rule, services: latestServices, rules: rules)
    }

    /// The project a site follows, or could follow because it runs on the site's port.
    func project(for rule: GatewayRule) -> String? {
        rule.projectPath ?? latestServices.first { $0.port == rule.targetPort && $0.projectPath != nil }?.projectPath
    }

    func setIgnored(_ ignored: Bool, project: String) {
        if ignored { ignoredProjects.insert(project) } else { ignoredProjects.remove(project) }
        saveIgnoredProjects()
    }

    func showIgnoredProjects() {
        ignoredProjects = []
        saveIgnoredProjects()
    }

    private func saveIgnoredProjects() {
        if !isPreviewMode {
            UserDefaults.standard.set(ignoredProjects.sorted(), forKey: Self.ignoredProjectsKey)
        }
        applyServices()
    }

    /// One answer to "does this address work", whatever part of the chain it is about.
    func status(of rule: GatewayRule) -> SiteStatus {
        guard rule.isEnabled else { return .paused }
        guard portServiceStatus != .unavailable, entryConflict == nil else { return .unavailable }
        guard isSiteReady(rule) else { return .needsSetup }
        switch gatewayState {
        case .starting: return .checking
        case .stopped: return .paused
        case .failed: return .unavailable
        case .running: break
        }
        switch siteConnections[rule.id] {
        case let .running(port): return .running(port: port)
        case .waiting: return .waiting
        case let .choosePort(ports): return .choosePort(ports)
        case nil: return .checking
        }
    }

    /// The entry service keeps retrying on its own. OVO finds out who is in the way,
    /// and resumes forwarding once the port is free.
    func recheckEntry() async {
        guard !isPreviewMode else {
            entryConflict = nil
            portServiceStatus = .enabled
            return
        }
        guard !isSystemSetupWorking else { return }
        let (status, owner) = await Task.detached { [systemSetupManager] in
            let status = systemSetupManager.portServiceStatus()
            return (status, status == .notInstalled ? nil : PortStatus.entryOwner())
        }.value
        if entryConflict != owner { entryConflict = owner }
        // A service that restarts every few seconds looks like it runs for a moment.
        let actual = owner == nil ? status : .unavailable
        if portServiceStatus != actual { portServiceStatus = actual }
        if startGatewayAtLaunch, !isGatewayRunning, canStartGateway, !rules.isEmpty {
            await startGateway(performSystemSetup: false)
        }
    }

    func setOpensAtLogin(_ enabled: Bool) {
        guard !isPreviewMode else {
            opensAtLogin = enabled
            return
        }
        do {
            try LoginItem.setEnabled(enabled)
        } catch {
            errorMessage = "没能更改登录时启动：\(error.localizedDescription)"
        }
        opensAtLogin = LoginItem.isEnabled
        if enabled, LoginItem.needsApproval {
            errorMessage = "macOS 还没有允许 OVO 在登录时启动。请在“系统设置 › 通用 › 登录项”里打开 OVO。"
        }
    }

    // Legacy workspace entry points share the validated, durable menu model.
    func addRule(domain: String, targetHost: String, targetPort: UInt16, scheme: GatewayScheme) {
        let rule = GatewayRule(domain: domain, targetHost: targetHost, targetPort: targetPort, scheme: scheme)
        Task {
            await saveSite(displayName: rule.displayName, domain: domain,
                           upstreamURL: rule.upstreamURL?.absoluteString ?? "", scheme: scheme)
        }
    }

    func updateRule(_ rule: GatewayRule) {
        Task {
            await saveSite(existingID: rule.id, displayName: rule.displayName, domain: rule.domain,
                           upstreamURL: rule.upstreamURL?.absoluteString ?? "", scheme: rule.scheme,
                           iconName: rule.iconName)
        }
    }

    func removeRule(_ rule: GatewayRule) {
        Task { await deleteSite(id: rule.id) }
    }

    func setRuleEnabled(_ enabled: Bool, rule: GatewayRule) {
        Task { await setSiteEnabled(enabled, id: rule.id) }
    }

    private func persistSiteChanges(_ updated: [GatewayRule]) async -> Bool {
        guard !ruleLoadFailed else {
            errorMessage = "原站点文件无法读取。为保留现有配置，修复文件后再保存站点。"
            return false
        }
        guard !isSavingSite, !isLoadingSites, !isSystemSetupWorking else {
            errorMessage = "正在处理上一项操作，请稍后再试。"
            return false
        }
        isSavingSite = true
        defer { isSavingSite = false }
        await portWrite?.value
        do {
            if !isPreviewMode { try await ruleStore.replace(with: updated) }
            rules = updated
            errorMessage = nil
            applyServices()
            refreshHosts()
            await renewCertificateIfNeeded()
            return true
        } catch {
            errorMessage = "保存站点失败：\(error.localizedDescription)"
            return false
        }
    }

    func refreshHosts() {
        do {
            if !isPreviewMode { hosts = try HostsFileReader.read() }
            hostsReadFailed = false
            hostsNeedSync = managedHostsRecords.contains { $0.status.needsSync }
        } catch {
            hostsReadFailed = true
            hostsNeedSync = true
            errorMessage = "读取 /etc/hosts 失败：\(error.localizedDescription)"
        }
    }

    func updateCaptureBodyLimit(_ selection: Int) {
        captureBodyLimitSelection = selection
        if !isPreviewMode { UserDefaults.standard.set(selection, forKey: "captureBodyLimit") }
        updateGatewayOptions()
    }

    func updateCORSOverride(_ enabled: Bool) {
        corsOverrideEnabled = enabled
        if !isPreviewMode { UserDefaults.standard.set(enabled, forKey: "corsOverrideEnabled") }
        updateGatewayOptions()
    }

    func updateSensitiveValues(_ enabled: Bool) {
        showSensitiveValues = enabled
        if !isPreviewMode { UserDefaults.standard.set(enabled, forKey: "showSensitiveValues") }
    }

    func updateStartAtLaunch(_ enabled: Bool) {
        startGatewayAtLaunch = enabled
        if !isPreviewMode { UserDefaults.standard.set(enabled, forKey: "startGatewayAtLaunch") }
    }

    func refreshSystemStatus() {
        refreshPortServiceStatus()
        refreshTestDomainStatus()
        refreshHosts()
        refreshCertificateStatus()
        scheduleTestDomainCheck()
    }

    private func refreshTestDomainStatus() {
        guard !isPreviewMode else { return }
        testDomainState = TestDomainSetup.state()
        isPortServiceCurrent = systemSetupManager.isPortServiceCurrent()
        testDomainsCovered = canAnswerTestDomains && UserDefaults.standard.bool(forKey: Self.testDomainsVerifiedKey)
    }

    private var canAnswerTestDomains: Bool {
        testDomainState == .installed && isPortServiceEnabled && isPortServiceCurrent
    }

    /// The files can be in place while a VPN answers `.test` instead. Sites then
    /// need their own Hosts records, so the result of a real lookup decides.
    private func verifyTestDomains(attempts: Int) async {
        guard !isPreviewMode, canAnswerTestDomains else { return }
        let isWorking = await TestDomainSetup.isWorking(attempts: attempts)
        guard canAnswerTestDomains else { return }
        UserDefaults.standard.set(isWorking, forKey: Self.testDomainsVerifiedKey)
        guard testDomainsCovered != isWorking else { return }
        testDomainsCovered = isWorking
        refreshHosts()
    }

    private func scheduleTestDomainCheck() {
        guard !isPreviewMode, canAnswerTestDomains, testDomainCheck == nil else { return }
        testDomainCheck = Task { [weak self] in
            await self?.verifyTestDomains(attempts: 3)
            self?.testDomainCheck = nil
        }
    }

    func copySelectedURL() {
        guard let record = selectedRecord else { return }
        let scheme = record.scheme == .https ? "https" : "http"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(scheme)://\(record.host)\(record.request.path)", forType: .string)
    }

    private func bootstrap(isFirstRunPreview: Bool) async {
        await loadSites(isFirstRunPreview: isFirstRunPreview)
        isLoadingSites = false
        // Previews and tests refresh explicitly, so their state never changes on its own.
        if isPreviewMode { await refreshServices() } else { startMonitoring() }
    }

    private func loadSites(isFirstRunPreview: Bool) async {
        if isPreviewMode {
            rules = isFirstRunPreview ? [] : [
                GatewayRule(domain: "studio.test", targetPort: 5173, scheme: .https,
                            displayName: "Studio", isFavorite: true, iconName: "studio",
                            projectPath: PreviewProjects.folder("studio")),
                GatewayRule(domain: "api.test", targetPort: 3001, scheme: .https,
                            displayName: "API", iconName: "api",
                            projectPath: PreviewProjects.folder("shop-api")),
                GatewayRule(domain: "docs.test", targetPort: 4321, scheme: .https,
                            displayName: "文档", iconName: "docs",
                            projectPath: PreviewProjects.folder("docs")),
            ]
            hosts = HostsFileReader.parse(
                HostsFileReader.managedBlock(for: rules, testDomainsCovered: testDomainsCovered)
            )
            refreshHosts()
            return
        }
        do {
            rules = try await ruleStore.load()
        } catch {
            ruleLoadFailed = true
            errorMessage = "加载站点失败：\(error.localizedDescription)"
        }
        refreshSystemStatus()
        opensAtLogin = LoginItem.isEnabled
        savedSessions = (try? await sessionStore.savedSessions()) ?? []
        // A previously opted-in launch can start configured listeners. Installation,
        // certificate trust and Hosts writes still require the explicit setup action.
        if startGatewayAtLaunch, canStartGateway, !ruleLoadFailed {
            await startGateway(performSystemSetup: false)
        }
    }

    private func startGateway(performSystemSetup: Bool) async {
        guard performSystemSetup || !isGatewayRunning, !isSystemSetupWorking else { return }
        isSystemSetupWorking = true
        defer { isSystemSetupWorking = false }

        do {
            refreshSystemStatus()
            if performSystemSetup {
                let shouldInstallTestResolver = testDomainState == .missing || testDomainState == .outdated
                let shouldInstallPortService = !isPortServiceEnabled
                    || (!isPortServiceCurrent && testDomainState != .ownedByAnotherTool)
                // Until the `.test` setting has proved itself, this also writes the
                // current sites to Hosts. They work even if a VPN overrides DNS,
                // and the user is not asked a second time.
                let shouldSynchronizeHosts = hostsNeedSync
                let shouldTrustCertificate = requiresHTTPSCertificate && !isCertificateTrusted
                var certificateURL: URL?
                if shouldTrustCertificate {
                    // The root may be a new one, so the running certificate is not reusable.
                    activeHTTPSDomains = []
                    certificateURL = try await Task.detached { [certificateManager] in
                        try certificateManager.createRootIfNeeded()
                        return certificateManager.rootCertificateURL
                    }.value
                }
                if shouldInstallPortService || shouldSynchronizeHosts || shouldTrustCertificate
                    || shouldInstallTestResolver
                {
                    let snapshot = rules
                    try await systemSetupManager.applyConfiguration(
                        rules: snapshot,
                        certificateURL: certificateURL,
                        installPortService: shouldInstallPortService,
                        synchronizeHosts: shouldSynchronizeHosts,
                        installTestResolver: shouldInstallTestResolver,
                        testDomainsCovered: testDomainsCovered
                    )
                }
                refreshPortServiceStatus()
                refreshTestDomainStatus()
                await verifyTestDomains(attempts: 6)
                refreshHosts()
                refreshCertificateStatus()
                guard !hostsBlockAccess else {
                    throw SystemSetupError.commandFailed("Hosts 映射尚未同步")
                }
            }

            guard isPortServiceEnabled else {
                throw SystemSetupError.commandFailed("端口服务未运行，80 或 443 可能已被占用")
            }
            guard !requiresHTTPSCertificate || isCertificateTrusted else {
                throw SystemSetupError.commandFailed("HTTPS 根证书尚未受信任")
            }

            try await launchGateway()
            if performSystemSetup { updateStartAtLaunch(true) }
        } catch {
            // Setup can partially succeed. Retain completed work and show the real
            // remaining steps instead of repeating installation on the next attempt.
            refreshSystemStatus()
            if case SystemSetupError.authorizationCancelled = error {
                errorMessage = "已取消本机配置，站点和草稿已保留。"
            } else {
                errorMessage = "启动失败：\(error.localizedDescription)"
            }
        }
    }

    /// Starts the gateway, or gives the running one a certificate that covers every
    /// site. Open connections stay open during that change.
    private func launchGateway() async throws {
        let domains = GatewayPlan.certificateDomains(rules: rules, isCertificateTrusted: isCertificateTrusted)
        if isGatewayRunning, !GatewayPlan.needsNewCertificate(active: activeHTTPSDomains, required: domains) {
            return
        }
        var identity: GatewayTLSIdentity?
        if !domains.isEmpty {
            identity = try await Task.detached { [certificateManager] in
                try certificateManager.makeServerIdentity(domains: domains.sorted())
            }.value
        }
        if isGatewayRunning, let identity {
            try await gateway.updateHTTPS(port: Self.internalHTTPSPort, tlsIdentity: identity)
            activeHTTPSDomains = domains
            return
        }
        updateGatewayOptions()
        do {
            try await gateway.start(
                httpPort: Self.internalHTTPPort,
                httpsPort: identity == nil ? nil : Self.internalHTTPSPort,
                tlsIdentity: identity
            )
            activeHTTPSDomains = domains
            gatewayState = .running(port: Self.internalHTTPPort)
        } catch {
            gateway.stop()
            gatewayState = .stopped
            throw error
        }
    }

    /// Adding or renaming an HTTPS site needs a certificate that includes it.
    /// Signing uses the root that is already trusted, so macOS asks for nothing.
    private func renewCertificateIfNeeded() async {
        guard !isPreviewMode, isGatewayRunning, isCertificateTrusted, !isSystemSetupWorking else { return }
        isSystemSetupWorking = true
        defer { isSystemSetupWorking = false }
        do {
            try await launchGateway()
        } catch {
            errorMessage = "站点已保存，但证书没有更新：\(error.localizedDescription)"
        }
    }

    private func scheduleHostsSynchronization() {
        guard !isPreviewMode, hostsSynchronizationTask == nil, !isSavingSite, !isSystemSetupWorking else { return }
        hostsSynchronizationTask = Task { [weak self] in
            await self?.synchronizePendingHostsChanges()
        }
    }

    private func synchronizePendingHostsChanges() async {
        isSystemSetupWorking = true
        defer {
            isSystemSetupWorking = false
            hostsSynchronizationTask = nil
        }
        do {
            let snapshot = rules
            let covered = testDomainsCovered
            try await Task.detached { [systemSetupManager] in
                try systemSetupManager.synchronizeHosts(rules: snapshot, testDomainsCovered: covered)
            }.value
            refreshHosts()
        } catch {
            refreshHosts()
            errorMessage = "同步 Hosts 失败：\(error.localizedDescription)。待应用的更改已保留，可重试。"
        }
    }

    private func updateGatewayOptions() {
        let maximumBytes: Int
        switch captureBodyLimitSelection {
        case 0: maximumBytes = 256 * 1_024
        case 10: maximumBytes = 10 * 1_024 * 1_024
        default: maximumBytes = 1 * 1_024 * 1_024
        }
        gateway?.updateOptions(
            GatewayOptions(
                maximumCapturedBodyBytes: maximumBytes,
                corsOverrideEnabled: corsOverrideEnabled
            )
        )
    }

    private func refreshPortServiceStatus() {
        guard !isPreviewMode else { return }
        let status = systemSetupManager.portServiceStatus()
        // Only a recheck can tell that a known conflict is over.
        portServiceStatus = entryConflict != nil && status == .enabled ? .unavailable : status
    }

    private func refreshCertificateStatus() {
        guard !isPreviewMode else { return }
        let state = certificateManager.currentState()
        isCertificateTrusted = state.isTrusted
        if state.isTrusted {
            certificateStatus = "已生成并受信任"
        } else if state.isGenerated {
            certificateStatus = "已生成，尚未信任"
        } else {
            certificateStatus = "未生成"
        }
    }

    private func ingest(_ record: TrafficRecord) {
        guard !isCapturePaused else { return }
        records.insert(record, at: 0)
        selectedRecordID = selectedRecordID ?? record.id
        session.records = records
        session.isSaved = false
        session.updatedAt = Date()
        if !isPreviewMode { Task { try? await sessionStore.writeTemporary(session) } }
    }

    private func setGatewayState(_ state: GatewayRuntimeState) {
        gatewayState = state
        if case let .failed(message) = state {
            errorMessage = message
        }
    }
}
