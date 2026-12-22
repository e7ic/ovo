import Combine
import Foundation
import OvoCore

enum MenuSelection: Hashable {
    case site(UUID)
    case newSite
    case mac
    case hosts

    var title: String {
        switch self {
        case .site: "地址详情"
        case .newSite: "手动添加"
        case .mac: "这台 Mac"
        case .hosts: "Hosts 记录"
        }
    }

    var draftKey: String? {
        switch self {
        case let .site(id): id.uuidString
        case .newSite: "new"
        default: nil
        }
    }
}

struct SiteDraft: Equatable {
    var name = ""
    var domain = ""
    var upstream = ""
    var https = true
    var iconName = "globe"
    /// The followed folder, or nil for the port in `upstream`.
    var projectPath: String?

    init() {}

    init(rule: GatewayRule) {
        name = rule.displayName
        domain = rule.domain
        https = rule.scheme == .https
        iconName = rule.iconName
        projectPath = rule.projectPath
        // A followed port changes by itself and must not turn into an unsaved edit.
        if rule.projectPath == nil {
            upstream = rule.targetHost == "localhost"
                ? String(rule.targetPort)
                : rule.upstreamURL.map { String($0.absoluteString.dropFirst("http://".count)) } ?? ""
        }
    }
}

/// Lives with the app, not a hosting view. Closing the panel never applies or loses a draft.
@MainActor
final class MenuSession: ObservableObject {
    @Published var selection: MenuSelection?
    @Published var compactLayout = false
    @Published var panelHeight: CGFloat = 698
    @Published var panelWidth: CGFloat = 430
    @Published var query = ""
    @Published var drafts: [String: SiteDraft] = [:]
    @Published var setupSiteID: UUID?
    @Published var hostsEditingSiteID: UUID?
    @Published var notice: String? { didSet { undo = nil } }
    private(set) var undo: (@MainActor () -> Void)?
    @Published var editorError: String?
    @Published var isSearching = false

    var hasDetail: Bool { selection != nil }

    func say(_ message: String, undo: (@MainActor () -> Void)? = nil) {
        notice = message
        self.undo = undo
    }

    @discardableResult
    func dismissDetail() -> Bool {
        guard hasDetail else { return false }
        selection = nil
        editorError = nil
        hostsEditingSiteID = nil
        return true
    }

    func select(_ item: MenuSelection) {
        selection = selection == item ? nil : item
        editorError = nil
    }

    func draft(for rule: GatewayRule?) -> SiteDraft {
        let key = rule?.id.uuidString ?? "new"
        return drafts[key] ?? rule.map(SiteDraft.init) ?? SiteDraft()
    }

    func updateDraft(_ draft: SiteDraft, for rule: GatewayRule?) {
        drafts[rule?.id.uuidString ?? "new"] = draft
        editorError = nil
    }

    func clearDraft(for ruleID: UUID?) {
        drafts.removeValue(forKey: ruleID?.uuidString ?? "new")
        editorError = nil
    }
}
