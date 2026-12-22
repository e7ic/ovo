import Combine
import Foundation
import OvoCore

enum MenuSelection: Hashable {
    case site(UUID)
    case newSite
    case gateway
    case https
    case access
    case hosts
    case settings

    var title: String {
        switch self {
        case .site: "站点详情"
        case .newSite: "添加站点"
        case .gateway: "本地网关"
        case .https: "HTTPS"
        case .access: "本机接入"
        case .hosts: "Hosts 记录"
        case .settings: "设置"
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

    init() {}

    init(rule: GatewayRule) {
        name = rule.displayName
        domain = rule.domain
        upstream = rule.upstreamURL?.absoluteString ?? "http://\(rule.targetHost):\(rule.targetPort)"
        https = rule.scheme == .https
        iconName = rule.iconName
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
    @Published var notice: String?
    @Published var editorError: String?
    @Published var searchFocusRequest = 0

    var hasDetail: Bool { selection != nil }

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
