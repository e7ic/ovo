import AppKit
import Foundation
import OvoCore
import OvoLocalDNS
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
    @Published private(set) var siteDiagnostics: [UUID: SiteDiagnostic] = [:]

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
    private static let testDomainsVerifiedKey = "testDomainsVerified"
    private var diagnosticTasks: [UUID: Task<SiteDiagnostic, Never>] = [:]
    private var diagnosticTracker = SiteDiagnosticRequestTracker()

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let defaults = UserDefaults.standard
        isPreviewMode = environment["OVO_PREVIEW"] == "1" || CommandLine.arguments.contains("--preview")
        ruleStore = RuleStore()
        sessionStore = SessionStore()
        certificateManager = LocalCertificateManager()
        systemSetupManager = SystemSetupManager()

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
        }

        gateway = HTTPGateway(
            ruleLookup: { [ruleStore] host, scheme in
                await ruleStore.route(host: host, scheme: scheme)
            },
            recordSink: { _ in },
            stateSink: { [weak self] state in
                await self?.setGatewayState(state)
            }
        )
        updateGatewayOptions()

        Task { await bootstrap() }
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
        guard !isPreviewMode else {
            gatewayState = isGatewayRunning ? .stopped : .running(port: 80)
            return
        }
        if isGatewayRunning {
            gateway.stop()
            gatewayState = .stopped
            return
        }
        Task { await startGateway(performSystemSetup: false) }
    }

    func completeSystemSetup() {
        guard !isLoadingSites, !isSavingSite, !ruleLoadFailed else { return }
        guard !isPreviewMode else { return }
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
        iconName: String = "globe"
    ) async -> Bool {
        do {
            let value = try SiteConfigurationValidator.validate(
                name: displayName, domain: domain, upstreamURL: upstreamURL,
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
                managesHosts: existing?.managesHosts ?? true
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

    @discardableResult
    func toggleFavorite(id: UUID) async -> Bool {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return false }
        var updated = rules
        updated[index].isFavorite.toggle()
        return await persistSiteChanges(updated)
    }

    func diagnostic(for id: UUID) -> SiteDiagnostic {
        guard let rule = rules.first(where: { $0.id == id }) else { return .unchecked }
        return rule.isEnabled ? siteDiagnostics[id] ?? .unchecked : .paused
    }

    func diagnoseSite(id: UUID) async {
        guard !isPreviewMode, let rule = rules.first(where: { $0.id == id }) else { return }
        diagnosticTasks[id]?.cancel()
        guard rule.isEnabled else {
            siteDiagnostics[id] = .paused
            return
        }
        let ticket = diagnosticTracker.begin(rule: rule)
        siteDiagnostics[id] = .checking
        let task = Task { await SiteHealthProbe.check(rule: rule) }
        diagnosticTasks[id] = task
        let result = await task.value
        guard diagnosticTracker.accept(ticket, currentRule: rules.first(where: { $0.id == id })) else { return }
        siteDiagnostics[id] = result
        diagnosticTasks[id] = nil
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
        do {
            if !isPreviewMode { try await ruleStore.replace(with: updated) }
            let previous = rules
            rules = updated
            for oldRule in previous {
                let current = updated.first { $0.id == oldRule.id }
                if current.map(SiteProbeRevision.init) != SiteProbeRevision(rule: oldRule) {
                    diagnosticTasks[oldRule.id]?.cancel()
                    diagnosticTasks[oldRule.id] = nil
                    diagnosticTracker.invalidate(id: oldRule.id)
                    siteDiagnostics[oldRule.id] = nil
                }
            }
            errorMessage = nil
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

    private func bootstrap() async {
        defer { isLoadingSites = false }
        if isPreviewMode {
            rules = [
                GatewayRule(domain: "studio.test", targetPort: 5173, scheme: .https,
                            displayName: "Studio", isFavorite: true, iconName: "studio"),
                GatewayRule(domain: "api.test", targetPort: 3001, scheme: .https,
                            displayName: "API", iconName: "api"),
                GatewayRule(domain: "docs.test", targetPort: 4321, scheme: .https,
                            displayName: "文档", iconName: "docs"),
            ]
            let previewTime = Date()
            hosts = HostsFileReader.parse(
                HostsFileReader.managedBlock(for: rules, testDomainsCovered: testDomainsCovered)
            )
            for rule in rules {
                siteDiagnostics[rule.id] = rule.iconName == "api"
                    ? .unreachable(message: "本地服务尚未启动，请启动开发服务后重试。", checkedAt: previewTime)
                    : .responding(statusCode: 200, latencyMilliseconds: rule.iconName == "studio" ? 12 : 6,
                                  checkedAt: previewTime)
            }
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
        portServiceStatus = isPreviewMode ? .enabled : systemSetupManager.portServiceStatus()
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
