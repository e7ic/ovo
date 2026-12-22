import AppKit
import OvoCore
import SwiftUI

private enum MenuColors {
    static let text = Color(red: 0.98, green: 0.97, blue: 1)
    static let muted = Color(red: 0.77, green: 0.71, blue: 0.86)
    static let cyan = Color(red: 0.62, green: 0.85, blue: 1)
    static let green = Color(red: 0.56, green: 0.91, blue: 0.71)
    static let amber = Color(red: 1, green: 0.83, blue: 0.60)
    static let surface = Color.white.opacity(0.075)
    static let line = Color.white.opacity(0.13)
}

struct MenuBarStatusIcon: View {
    @ObservedObject var model: AppModel
    var body: some View {
        GeneratedIcon(.ovo, size: 18)
            .accessibilityLabel("OVO · \(model.gatewayStatusText)")
    }
}

struct MenuPanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: MenuSession
    var onExpansionChange: (Bool) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool
    @AccessibilityFocusState private var detailHeadingFocused: Bool
    @State private var deleteCandidate: GatewayRule?
    @State private var displayedSelection: MenuSelection?
    @State private var detailVisible = false
    @State private var transitionRevision = 0

    private var selectedRule: GatewayRule? {
        guard case let .site(id) = displayedSelection else { return nil }
        return model.rules.first { $0.id == id }
    }

    private var visibleRules: [GatewayRule] {
        let query = session.query.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.rules.filter { rule in
            query.isEmpty || [rule.displayName, rule.domain, rule.targetHost, String(rule.targetPort)]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }.sorted {
            if $0.isFavorite != $1.isFavorite { return $0.isFavorite }
            return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    private var editingDraft: SiteDraft { session.draft(for: selectedRule) }
    private var isDirty: Bool {
        guard let rule = selectedRule else { return false }
        return editingDraft != SiteDraft(rule: rule)
    }

    var body: some View {
        let revision = transitionRevision
        // Both columns stay at fixed screen coordinates. Only their opacity changes;
        // the window grows immediately and shrinks after the detail finishes fading.
        GeometryReader { geometry in
            ZStack(alignment: .topTrailing) {
                mainPanel
                    .opacity(session.compactLayout && detailVisible ? 0 : 1)
                    .allowsHitTesting(!session.compactLayout || !detailVisible)
                    .accessibilityHidden(session.compactLayout && detailVisible)
                ZStack {
                    if displayedSelection != nil {
                        detailPanel
                            .id(displayedSelection)
                            .transition(.opacity)
                    }
                }
                .modifier(MenuDetailFade(
                    opacity: detailVisible ? 1 : 0,
                    revision: revision,
                    completion: { completeDetailTransition(revision: revision) }
                ))
                .frame(width: session.panelWidth, height: session.panelHeight)
                .padding(.trailing, session.compactLayout ? 0 : session.panelWidth + 12)
                .allowsHitTesting(detailVisible && displayedSelection == session.selection)
                .accessibilityHidden(!detailVisible || displayedSelection != session.selection)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topTrailing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .foregroundStyle(MenuColors.text)
        .font(.system(size: 13))
        .preferredColorScheme(.dark)
        .onAppear {
            model.refreshSystemStatus()
            displayedSelection = session.selection
            detailVisible = session.hasDetail
            onExpansionChange(session.hasDetail)
        }
        .onChange(of: session.selection) { _ in
            session.editorError = nil
            transitionDetail()
        }
        .onChange(of: session.searchFocusRequest) { _ in searchFocused = true }
        .background(shortcuts)
        .alert("OVO", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .confirmationDialog("删除这个站点？", isPresented: Binding(
            get: { deleteCandidate != nil },
            set: { if !$0 { deleteCandidate = nil } }
        ), titleVisibility: .visible) {
            if let rule = deleteCandidate {
                Button("删除 \(rule.displayName)", role: .destructive) {
                    Task {
                        if await model.deleteSite(id: rule.id) {
                            session.clearDraft(for: rule.id)
                            session.selection = model.hostsNeedSync ? .hosts : nil
                            session.notice = model.hostsNeedSync ? "站点已删除，其他站点不受影响。它的域名记录可以稍后清理。" : "站点已删除。"
                        }
                        deleteCandidate = nil
                    }
                }
            }
            Button("保留站点", role: .cancel) { deleteCandidate = nil }
        } message: {
            Text("只移除这个站点，其他站点不受影响。本机的域名记录可以稍后在 Hosts 记录中清理。")
        }
    }

    private func transitionDetail() {
        let revision = transitionRevision + 1
        let selection = session.selection
        if selection != nil { onExpansionChange(true) }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            transitionRevision = revision
            // Retain the departing content until its fade completes, including drafts.
            if let selection { displayedSelection = selection }
            detailVisible = selection != nil
        }
        if reduceMotion { completeDetailTransition(revision: revision) }
    }

    private func completeDetailTransition(revision: Int) {
        guard transitionRevision == revision else { return }
        if session.selection == nil {
            displayedSelection = nil
            onExpansionChange(false)
        }
        detailHeadingFocused = session.hasDetail
    }

    private var shortcuts: some View {
        Group {
            Button("添加站点") { session.selection = .newSite }
                .keyboardShortcut("n", modifiers: .command)
            Button("搜索站点") {
                if session.compactLayout { session.selection = nil }
                searchFocused = true
            }.keyboardShortcut("f", modifiers: .command)
            Button("保存更改") { saveDraft() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(session.selection?.draftKey == nil || model.isSavingSite || model.isGatewayBusy || model.isLoadingSites)
        }
        .hidden()
        .accessibilityHidden(true)
    }

    private var mainPanel: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    (Text("OVO ").fontWeight(.bold) + Text("本地开发").fontWeight(.semibold))
                        .font(.system(size: 20))
                    Text("让每一个开发地址，都好用。")
                        .font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                }
                Spacer()
                GeneratedIcon(.ovo, size: 49)
            }
            .padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 16)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    gatewayCard
                    HStack {
                        Text("我的站点").font(.system(size: 14, weight: .semibold))
                        Text("\(model.rules.count)").foregroundStyle(MenuColors.muted)
                        Spacer()
                        Text("仅本机").font(.system(size: 10)).foregroundStyle(MenuColors.muted)
                    }.padding(.horizontal, 4)
                    if !model.rules.isEmpty {
                        HStack(spacing: 8) {
                            GeneratedIcon(.search, size: 16)
                            TextField("搜索站点或地址", text: $session.query)
                                .textFieldStyle(.plain).focused($searchFocused)
                                .accessibilityLabel("搜索站点")
                            Text("⌘ F").font(.system(size: 10)).foregroundStyle(MenuColors.muted)
                        }
                        .padding(10).background(Color.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if model.isLoadingSites {
                        HStack(spacing: 10) { ProgressView().controlSize(.small); Text("正在读取站点…").foregroundStyle(MenuColors.muted) }
                            .frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else if model.rules.isEmpty {
                        emptyState
                    } else if visibleRules.isEmpty {
                        VStack(spacing: 10) {
                            GeneratedIcon(.search, size: 30)
                            Text("没有找到站点").fontWeight(.medium)
                            Button("清除搜索") { session.query = "" }.buttonStyle(.plain).foregroundStyle(MenuColors.cyan)
                        }.frame(maxWidth: .infinity).padding(.vertical, 28)
                    } else {
                        VStack(spacing: 7) {
                            ForEach(visibleRules) { siteRow($0) }
                        }
                    }
                    HStack(spacing: 8) {
                        capability(.https, icon: .lock, title: "HTTPS", subtitle: model.isCertificateTrusted ? "本机证书受信任" : "尚未配置")
                        capability(.access, icon: .link, title: "本机接入", subtitle: model.hostsNeedSync ? "域名记录待同步" : model.testDomainsCovered ? ".test 免密码可用" : model.isPortServiceEnabled ? "本机入口已启用" : "等待配置")
                    }
                    if !model.isSystemReady, !model.rules.isEmpty {
                        Button { session.selection = .gateway } label: {
                            HStack(alignment: .top, spacing: 10) {
                                GeneratedIcon(.warning, size: 23)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("完成本机配置，让地址可用").font(.system(size: 12, weight: .semibold))
                                    Text("查看所需的域名、入口和证书配置。")
                                        .font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                                }
                                Spacer(minLength: 0)
                                GeneratedIcon(.arrowRight, size: 16)
                            }.padding(13).background(MenuColors.surface, in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain)
                    }
                    if let notice = session.notice {
                        HStack(alignment: .top, spacing: 7) {
                            GeneratedIcon(.info, size: 16)
                            Text(notice).font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                            Spacer(minLength: 0)
                            iconButton(.close, "关闭提示", size: 12) { session.notice = nil }
                        }.padding(.horizontal, 3)
                    }
                }.padding(.horizontal, 12).padding(.bottom, 16)
            }
            footer {
                Button { session.selection = .newSite } label: {
                    HStack(spacing: 8) {
                        GeneratedIcon(.add, size: 19)
                        Text("添加站点").fontWeight(.semibold)
                        Spacer()
                        Text("⌘ N").font(.system(size: 10)).foregroundStyle(MenuColors.muted)
                    }
                }.buttonStyle(.plain)
                iconButton(.settings, "OVO 设置", size: 22) { session.select(.settings) }
            }
        }
        .overlay(alignment: .top) {
            if model.isPreviewMode {
                Text("交互预览 · 示例数据")
                    .font(.system(size: 9)).foregroundStyle(MenuColors.amber)
                    .padding(.top, 5).accessibilityLabel("预览模式，使用示例数据，不修改系统设置")
            }
        }
        .modifier(MenuPanelSurface(width: session.panelWidth, height: session.panelHeight))
        .accessibilityElement(children: .contain).accessibilityLabel("OVO 主面板")
    }

    private var gatewayCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { session.select(.gateway) } label: {
                    HStack(spacing: 8) {
                        GeneratedIcon(.gateway, size: 25)
                        Text(model.rules.isEmpty ? "准备好你的第一个地址" : model.isGatewayRunning ? "本地网关已开启" : "本地网关\(model.gatewayStatusText)")
                            .font(.system(size: 13, weight: .semibold))
                    }
                }.buttonStyle(.plain)
                Spacer(minLength: 2)
                if model.isGatewayBusy {
                    ProgressView().controlSize(.small).tint(MenuColors.cyan)
                } else {
                    iconButton(model.isGatewayRunning ? .pause : .play, model.isGatewayRunning ? "暂停全部转发" : "开启本地网关", size: 18) {
                        if model.isGatewayRunning || model.isSystemReady { model.toggleGateway() }
                        else { session.selection = .gateway }
                    }.disabled(model.rules.isEmpty || model.isLoadingSites)
                }
            }
            Text(gatewaySummary).font(.system(size: 11)).foregroundStyle(MenuColors.muted)
        }
        .padding(14)
        .background(Color.white.opacity(0.105), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MenuColors.line, lineWidth: 0.5))
    }

    private var gatewaySummary: String {
        if model.rules.isEmpty { return "添加站点后，OVO 会引导你完成配置。" }
        if model.isGatewayBusy { return "正在应用你确认的本机配置…" }
        if !model.isGatewayRunning { return "地址与配置已保留，开启后继续使用。" }
        let enabled = model.rules.filter(\.isEnabled)
        let checked = enabled.filter { if case .responding = model.diagnostic(for: $0.id) { return true }; return false }.count
        return "\(enabled.count) 个站点已启用 · \(checked) 个目标已响应"
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            GeneratedIcon(.globe, size: 52)
            Text("第一个站点，从这里开始").font(.system(size: 16, weight: .semibold))
            Text("把 localhost:5173\n变成你熟悉的开发地址。")
                .font(.system(size: 12)).foregroundStyle(MenuColors.muted).multilineTextAlignment(.center)
            Button("添加第一个站点") { session.selection = .newSite }
                .buttonStyle(MenuActionStyle(primary: false))
        }.frame(maxWidth: .infinity).padding(.vertical, 30)
    }

    private func siteRow(_ rule: GatewayRule) -> some View {
        HStack(spacing: 3) {
            Button { session.select(.site(rule.id)) } label: {
                HStack(spacing: 12) {
                    GeneratedIcon(siteIcon(rule), size: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(rule.displayName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            if rule.isFavorite { GeneratedIcon(.favorite, size: 12) }
                        }
                        Text(rule.domain).font(.system(size: 11)).foregroundStyle(MenuColors.muted).lineLimit(1)
                        HStack(spacing: 8) {
                            statusLabel(rule)
                            Text(":\(String(rule.targetPort))").foregroundStyle(MenuColors.muted)
                        }.font(.system(size: 10))
                    }
                    Spacer(minLength: 0)
                }.padding(.leading, 12).padding(.vertical, 12).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看 \(rule.displayName) 站点")
            .accessibilityValue(session.selection == .site(rule.id) ? "已展开" : "已收起")
            iconButton(.open, "打开 \(rule.displayName)", size: 19) { openSite(rule) }
                .padding(.trailing, 10)
        }
        .background(MenuColors.surface, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(session.selection == .site(rule.id) ? MenuColors.cyan : MenuColors.line, lineWidth: session.selection == .site(rule.id) ? 1.3 : 0.5))
        .contextMenu {
            Button("复制访问地址") { copyAddress(rule) }
            Button(rule.isFavorite ? "取消收藏" : "收藏站点") { Task { _ = await model.toggleFavorite(id: rule.id) } }
            Button(rule.isEnabled ? "暂停站点" : "恢复站点") { Task { _ = await model.setSiteEnabled(!rule.isEnabled, id: rule.id) } }
            Divider()
            Button("删除站点…", role: .destructive) { deleteCandidate = rule }
        }
    }

    private func capability(_ selection: MenuSelection, icon: OvoIcon, title: String, subtitle: String) -> some View {
        Button { session.select(selection) } label: {
            HStack(spacing: 9) {
                GeneratedIcon(icon, size: 24)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 12, weight: .semibold))
                    Text(subtitle).font(.system(size: 10)).foregroundStyle(MenuColors.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(MenuColors.surface, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
    }

    private var detailPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                if session.compactLayout {
                    Button { session.dismissDetail() } label: {
                        GeneratedIcon(.arrowRight, size: 18).rotationEffect(.degrees(180))
                    }.buttonStyle(.plain).accessibilityLabel("返回主面板")
                }
                Text(displayedSelection?.title ?? "站点详情").font(.system(size: 18, weight: .semibold))
                    .accessibilityAddTraits(.isHeader).accessibilityFocused($detailHeadingFocused)
                if isDirty { Text("未保存").font(.system(size: 10)).foregroundStyle(MenuColors.amber) }
                Spacer()
                iconButton(.close, "收起详情", size: 18) { session.dismissDetail() }
            }.padding(22)
            if displayedSelection == .newSite {
                editorPanel(rule: nil)
            } else if let rule = selectedRule {
                editorPanel(rule: rule)
            } else if displayedSelection == .settings {
                settingsPanel
            } else if displayedSelection == .hosts {
                hostsPanel
            } else {
                systemPanel
            }
        }
        .modifier(MenuPanelSurface(width: session.panelWidth, height: session.panelHeight, detail: true))
        .accessibilityElement(children: .contain).accessibilityLabel("详情面板")
    }

    private func editorPanel(rule: GatewayRule?) -> some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 17) {
                    if let rule {
                        HStack(spacing: 10) {
                            GeneratedIcon(siteIcon(rule), size: 40)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(rule.displayName).font(.system(size: 18, weight: .semibold))
                                statusLabel(rule).font(.system(size: 11))
                            }
                            Spacer()
                            iconButton(.favorite, rule.isFavorite ? "取消收藏" : "收藏站点", size: 23) {
                                Task { _ = await model.toggleFavorite(id: rule.id) }
                            }.opacity(rule.isFavorite ? 1 : 0.45).disabled(model.isSavingSite)
                        }
                        HStack {
                            VStack(alignment: .leading, spacing: 7) {
                                Text("访问地址").font(.system(size: 10)).foregroundStyle(MenuColors.muted)
                                Text(rule.accessURL?.absoluteString ?? rule.domain).font(.system(size: 14, weight: .semibold)).textSelection(.enabled)
                            }
                            Spacer(minLength: 4)
                            iconButton(.copy, "复制访问地址", size: 19) { copyAddress(rule) }
                        }.padding(14).menuCard()
                        if rule.isEnabled && (session.setupSiteID == rule.id || !model.isSiteReady(rule)) {
                            infoNote("站点已保存。完成本机接入后，即可通过开发域名访问。", icon: .info)
                            Button("查看并完成本机配置") { session.setupSiteID = rule.id; session.selection = .gateway }
                                .buttonStyle(MenuActionStyle(primary: false))
                        }
                        if !rule.isEnabled {
                            infoNote("站点已暂停，浏览器会显示暂停说明。恢复后立即可用，不需要授权。", icon: .pause)
                        }
                    } else {
                        Text("给正在运行的本地服务，一个好记的地址。")
                            .font(.system(size: 12)).foregroundStyle(MenuColors.muted)
                    }
                    formField("本地服务地址", placeholder: "localhost:5173", text: draftBinding(\.upstream, rule: rule))
                    Text("HTTP 本机服务，OVO 负责对外提供 HTTPS。")
                        .font(.system(size: 10)).foregroundStyle(MenuColors.muted).padding(.top, -10)
                    formField("站点名称", placeholder: "例如 Studio", text: draftBinding(\.name, rule: rule))
                    formField("开发域名", placeholder: "studio.test", text: draftBinding(\.domain, rule: rule))
                    if let hint = domainHint(rule: rule) {
                        Text(hint).font(.system(size: 10)).foregroundStyle(MenuColors.muted).padding(.top, -10)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle(isOn: Binding(
                        get: { session.draft(for: rule).https },
                        set: { var draft = session.draft(for: rule); draft.https = $0; session.updateDraft(draft, for: rule) }
                    )) {
                        HStack(spacing: 8) {
                            GeneratedIcon(.lock, size: 20)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("使用 HTTPS").font(.system(size: 12, weight: .medium))
                                Text("推荐 · 首次使用需信任本机证书").font(.system(size: 10)).foregroundStyle(MenuColors.muted)
                            }
                        }
                    }.toggleStyle(.switch).controlSize(.small).tint(Color(red: 0.65, green: 0.54, blue: 0.97))
                    if rule == nil {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("地址预览").font(.system(size: 10)).foregroundStyle(MenuColors.muted)
                            Text("\(editingDraft.https ? "https" : "http")://\(editingDraft.domain.isEmpty ? "your-site.test" : editingDraft.domain)")
                                .font(.system(size: 14, weight: .semibold)).foregroundStyle(MenuColors.cyan)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).menuCard()
                    }
                    if let error = session.editorError {
                        infoNote(error, icon: .warning)
                    }
                    if let rule {
                        if !rule.managesHosts, !model.isCoveredTestDomain(rule.domain) {
                            infoNote("此站点的 Hosts 映射已移除。可在 Hosts 记录中恢复，OVO 不会自动写回。", icon: .info)
                            Button("管理 Hosts 记录") { session.selection = .hosts }
                                .buttonStyle(.plain).foregroundStyle(MenuColors.cyan)
                        }
                        HStack {
                            Text("连接检查").font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Button {
                                Task { await model.diagnoseSite(id: rule.id) }
                            } label: {
                                HStack(spacing: 5) { GeneratedIcon(.refresh, size: 15); Text("检查目标") }
                            }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(MenuColors.cyan)
                            .disabled(isDirty || isChecking(rule) || !rule.isEnabled)
                        }
                        VStack(spacing: 13) {
                            checkRow(.link, "域名与本机入口", model.isSiteAccessReady(rule) ? "已配置" : "待配置", ready: model.isSiteAccessReady(rule))
                            checkRow(.lock, rule.scheme == .https ? "HTTPS 本机信任" : "HTTP 入口", rule.scheme == .http ? "无需证书" : model.isCertificateTrusted ? "已信任" : "待配置", ready: rule.scheme == .http || model.isCertificateTrusted)
                            checkRow(.terminal, "目标服务", diagnosticText(rule), ready: isResponding(rule))
                        }.padding(14).menuCard()
                        Text("检查只请求目标服务，HTTP 状态不代表整个应用健康。")
                            .font(.system(size: 10)).foregroundStyle(MenuColors.muted)
                        HStack {
                            if isDirty {
                                Button("放弃更改") { session.clearDraft(for: rule.id) }
                                    .buttonStyle(.plain).foregroundStyle(MenuColors.muted)
                            }
                            Spacer()
                            Button("删除站点…") { deleteCandidate = rule }
                                .buttonStyle(.plain).foregroundStyle(MenuColors.amber)
                        }.font(.system(size: 11))
                    } else {
                        infoNote("仅在本机使用。提交前不会修改系统设置；收起面板会保留草稿。", icon: .info)
                    }
                }.padding(.horizontal, 22).padding(.bottom, 20)
            }
            footer {
                if let rule {
                    Button {
                        Task { _ = await model.setSiteEnabled(!rule.isEnabled, id: rule.id) }
                    } label: {
                        HStack(spacing: 6) {
                            GeneratedIcon(rule.isEnabled ? .pause : .play, size: 16)
                            Text(rule.isEnabled ? "暂停站点" : "恢复站点")
                        }
                    }.buttonStyle(MenuActionStyle(primary: false)).disabled(model.isSavingSite || model.isGatewayBusy || model.isLoadingSites)
                    Spacer(minLength: 4)
                    if isDirty {
                        Button("保存更改") { saveDraft() }
                            .buttonStyle(MenuActionStyle(primary: true)).disabled(model.isSavingSite || model.isGatewayBusy || model.isLoadingSites)
                    } else {
                        Button { openSite(rule) } label: {
                            HStack(spacing: 6) { Text("打开站点"); GeneratedIcon(.open, size: 17) }
                        }.buttonStyle(MenuActionStyle(primary: true)).disabled(!rule.isEnabled)
                    }
                } else {
                    Button { saveDraft() } label: {
                        HStack { Spacer(); Text(model.isSavingSite ? "正在保存…" : "创建并打开"); GeneratedIcon(.arrowRight, size: 18); Spacer() }
                    }.buttonStyle(MenuActionStyle(primary: true)).disabled(model.isSavingSite || model.isGatewayBusy || model.isLoadingSites)
                }
            }
        }
    }

    private var systemPanel: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    GeneratedIcon(displayedSelection == .https ? .lock : displayedSelection == .access ? .link : .gateway, size: 52)
                    Text(systemTitle).font(.system(size: 20, weight: .semibold))
                    Text(systemDescription).font(.system(size: 12)).foregroundStyle(MenuColors.muted).fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 16) {
                        checkRow(.globe, ".test 域名", testDomainText, ready: model.testDomainsCovered)
                        checkRow(.docs, "Hosts 记录", model.hostsNeedSync ? "待同步" : "已同步", ready: !model.hostsNeedSync)
                        checkRow(.link, "本机入口 · 80 / 443", model.portServiceStatus.rawValue, ready: model.isPortServiceEnabled)
                        checkRow(.lock, "OVO 本机根证书", model.certificateStatus, ready: model.isCertificateTrusted)
                        checkRow(.gateway, "网关进程", model.gatewayStatusText, ready: model.isGatewayRunning)
                    }.padding(16).menuCard()
                    Button("管理 Hosts 记录") {
                        model.refreshHosts()
                        session.selection = .hosts
                    }.buttonStyle(.plain).foregroundStyle(MenuColors.cyan)
                    if !model.isSystemReady {
                        Text("这次需要完成").font(.system(size: 12, weight: .semibold))
                        if !model.isPortServiceEnabled { setupStep(.link, "启用本机入口", "安装 OVO 端口服务，只监听 127.0.0.1。") }
                        if model.canEnableTestDomains { setupStep(.globe, "让 .test 域名指向本机", "只需这一次。以后新增、改名或删除 .test 站点都不再需要密码。") }
                        if model.hostsNeedSync { setupStep(.docs, "同步开发域名", "更新 /etc/hosts 中 OVO 管理的域名记录。") }
                        if model.requiresHTTPSCertificate && !model.isCertificateTrusted { setupStep(.lock, "信任本机根证书", "按 macOS 提示导入并信任 OVO 根证书，这两步可能分别请求授权。") }
                        infoNote("应用这些配置时，macOS 会请求管理员授权。取消后，站点与草稿会保留。", icon: .info)
                    } else {
                        if model.canEnableTestDomains {
                            infoNote("再授权一次，以后新增、改名或删除 .test 站点都不需要密码。更新本机入口时，已打开的页面会重连一次。", icon: .globe)
                            Button("启用 .test 免密码") { model.completeSystemSetup() }
                                .buttonStyle(MenuActionStyle(primary: false))
                        } else if model.testDomainState == .ownedByAnotherTool {
                            infoNote("这台 Mac 的 .test 域名已由其他工具管理（/etc/resolver/test）。OVO 没有改动它，会继续使用 Hosts 记录。", icon: .info)
                        } else if !model.testDomainsCovered {
                            infoNote(".test 设置已写入，但没有生效，可能被 VPN 或其他 DNS 工具接管。OVO 会继续使用 Hosts 记录。", icon: .warning)
                        }
                        infoNote("OVO 不修改系统代理或 VPN 设置。部分浏览器和开发运行时有独立的证书信任配置。", icon: .info)
                    }
                    if model.isSystemSetupWorking {
                        HStack(spacing: 9) { ProgressView().controlSize(.small); Text("正在应用配置，请完成 macOS 授权…").font(.system(size: 11)) }
                    }
                    if displayedSelection == .https, model.isCertificateTrusted {
                        Button("导出根证书公钥…") { model.exportCertificate() }.buttonStyle(.plain).foregroundStyle(MenuColors.cyan)
                    }
                }.padding(.horizontal, 22).padding(.bottom, 22)
            }
            footer {
                Button("刷新状态") { model.refreshSystemStatus() }.buttonStyle(MenuActionStyle(primary: false))
                Spacer(minLength: 4)
                if model.rules.isEmpty {
                    Button("添加站点") { session.selection = .newSite }.buttonStyle(MenuActionStyle(primary: true))
                } else if model.isSystemReady, model.isGatewayRunning, let id = session.setupSiteID, let rule = model.rules.first(where: { $0.id == id }) {
                    Button("打开站点") { session.setupSiteID = nil; session.selection = .site(id); openSite(rule) }.buttonStyle(MenuActionStyle(primary: true))
                } else {
                    Button(model.isGatewayRunning && model.isSystemReady ? "暂停转发" : model.isSystemReady ? "启动网关" : "配置并启动") {
                        if model.isSystemReady { model.toggleGateway() } else { model.completeSystemSetup() }
                    }.buttonStyle(MenuActionStyle(primary: true))
                }
            }.disabled(model.isGatewayBusy || model.isSavingSite)
        }
    }

    private var hostsPanel: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("管理 OVO 的本地域名映射")
                        .font(.system(size: 18, weight: .semibold))
                    Text("记录与站点一起保存。修改域名会更新站点；删除映射会保留站点，直到你主动恢复才会再次写入。")
                        .font(.system(size: 12)).foregroundStyle(MenuColors.muted)
                    if model.hostsReadFailed {
                        infoNote("无法读取系统 Hosts，以下为上次读取的记录。请刷新成功后再应用。", icon: .warning)
                    }
                    if model.managedHostsRecords.isEmpty {
                        infoNote("还没有 OVO 的 Hosts 记录。添加站点后，这里会列出待写入的域名。", icon: .globe)
                    }
                    ForEach(model.managedHostsRecords) { record in
                        hostsRecordCard(record)
                    }
                    infoNote("更改将在点击“应用到 Hosts”并完成 macOS 授权后生效。只更新 OVO 管理区块，其他记录保留。", icon: .info)
                }.padding(.horizontal, 22).padding(.bottom, 22)
            }
            footer {
                Button("刷新记录") { model.refreshHosts() }.buttonStyle(MenuActionStyle(primary: false))
                Spacer(minLength: 4)
                Button(model.isSystemSetupWorking ? "正在应用…" : "应用到 Hosts") { model.synchronizeHosts() }
                    .buttonStyle(MenuActionStyle(primary: true))
                    .disabled(!(model.hostsNeedSync || model.managedHostsRecords.contains { $0.status == .leftover })
                        || model.hostsReadFailed)
            }.disabled(model.isGatewayBusy || model.isSavingSite || model.isLoadingSites)
        }
    }

    private func hostsRecordCard(_ record: ManagedHostsRecord) -> some View {
        let rule = model.rules.first { $0.id == record.ruleID }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                GeneratedIcon(.globe, size: 22)
                Text(record.domain).font(.system(size: 13, weight: .semibold)).textSelection(.enabled)
                Spacer(minLength: 0)
                Text(record.status.rawValue).font(.system(size: 10))
                    .foregroundStyle(record.status.needsSync ? MenuColors.amber : MenuColors.green)
            }
            Text("当前记录：\(record.status == .covered ? "由 .test 设置覆盖" : record.addresses.isEmpty ? "尚未写入" : record.addresses.joined(separator: "、"))")
                .font(.system(size: 11)).foregroundStyle(MenuColors.muted)
            if let rule {
                Text("关联站点：\(rule.displayName)").font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                if record.status == .pendingAdd || record.status == .pendingUpdate {
                    Text("将映射到 127.0.0.1").font(.system(size: 11)).foregroundStyle(MenuColors.cyan)
                }
                HStack {
                    Button("修改域名…") {
                        session.hostsEditingSiteID = rule.id
                        session.selection = .site(rule.id)
                    }
                        .foregroundStyle(MenuColors.cyan)
                    Spacer()
                    if !model.isCoveredTestDomain(record.domain) {
                        Button(rule.managesHosts ? "删除映射" : "恢复映射") {
                            Task { _ = await model.setHostsManaged(!rule.managesHosts, id: rule.id) }
                        }.foregroundStyle(rule.managesHosts ? MenuColors.amber : MenuColors.cyan)
                    }
                }.buttonStyle(.plain).font(.system(size: 12))
                    .disabled(model.isGatewayBusy || model.isSavingSite || model.isLoadingSites)
            } else {
                Text("原站点已删除或改名。点击“应用到 Hosts”清理这条旧记录。")
                    .font(.system(size: 11)).foregroundStyle(MenuColors.amber)
            }
            if !record.unmanagedAddresses.isEmpty {
                Text("管理区块外也有此域名：\(record.unmanagedAddresses.joined(separator: "、"))。这些手动记录会保留；删除 OVO 映射后仍可能生效。")
                    .font(.system(size: 11)).foregroundStyle(MenuColors.amber)
            }
        }.padding(14).menuCard()
    }

    private var systemTitle: String {
        if displayedSelection == .https { return model.isCertificateTrusted ? "本机证书已受信任" : "让开发地址使用 HTTPS" }
        if displayedSelection == .access { return model.isSystemReady ? "本机接入已配置" : "准备这台 Mac 的接入" }
        return model.isSystemReady ? "本地网关\(model.gatewayStatusText)" : "完成这台 Mac 的配置"
    }

    private var testDomainText: String {
        if model.testDomainsCovered { return "免密码可用" }
        switch model.testDomainState {
        case .ownedByAnotherTool: return "由其他工具管理"
        case .installed where model.isPortServiceCurrent: return "未生效"
        default: return "待启用"
        }
    }

    private func domainHint(rule: GatewayRule?) -> String? {
        let domain = GatewayRule.normalized(editingDraft.domain)
        guard !domain.isEmpty, domain != rule?.domain else { return nil }
        if model.isCoveredTestDomain(domain) { return "保存后立即可用，不需要密码。" }
        if domain.hasSuffix(".test") { return "保存后需要授权一次本机配置。" }
        return model.testDomainsCovered
            ? "自定义域名要写入 Hosts，需要授权一次。使用 .test 域名则不需要。"
            : "自定义域名要写入 Hosts，需要授权一次。"
    }

    private var systemDescription: String {
        if displayedSelection == .https { return "开发证书在本机生成，根证书私钥保存在钥匙串中。HTTPS 信任仅在你确认后安装。" }
        return "让开发域名直达你的本地服务，无需在地址后追加端口。这里展示实际配置状态。"
    }

    private var settingsPanel: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 12) { GeneratedIcon(.ovo, size: 46); VStack(alignment: .leading, spacing: 5) { Text("OVO").font(.system(size: 22, weight: .bold)); Text("本地开发 · MIT 开源").foregroundStyle(MenuColors.muted) } }
                    Toggle("启动 OVO 后自动运行网关", isOn: Binding(get: { model.startGatewayAtLaunch }, set: { model.updateStartAtLaunch($0) }))
                        .toggleStyle(.switch).controlSize(.small)
                    Text("本机已配置时生效。需要授权时，由你手动继续。")
                        .font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                    Divider().overlay(MenuColors.line)
                    Button("查看本机接入") { session.selection = .access }.buttonStyle(.plain).foregroundStyle(MenuColors.cyan)
                    Button("管理 Hosts 记录") { model.refreshHosts(); session.selection = .hosts }.buttonStyle(.plain).foregroundStyle(MenuColors.cyan)
                    Button("查看 HTTPS 证书") { session.selection = .https }.buttonStyle(.plain).foregroundStyle(MenuColors.cyan)
                    Toggle("兼容旧配置：覆盖 CORS 响应头", isOn: Binding(get: { model.corsOverrideEnabled }, set: { model.updateCORSOverride($0) }))
                        .toggleStyle(.switch).controlSize(.small)
                    Text("此选项影响全部站点。默认关闭；建议在你的开发服务中配置跨域。")
                        .font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                    Divider().overlay(MenuColors.line)
                    Text("键盘操作").fontWeight(.semibold)
                    shortcutLine("添加站点", "⌘ N")
                    shortcutLine("搜索站点", "⌘ F")
                    shortcutLine("保存更改", "⌘ S")
                    shortcutLine("收起详情，再收起主面板", "Esc")
                    Text("关闭面板不会停止转发；退出 OVO 会停止网关。")
                        .font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                }.padding(.horizontal, 22).padding(.bottom, 22)
            }
            footer {
                Text("macOS first").font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                Spacer()
                Button("退出 OVO") { NSApp.terminate(nil) }.buttonStyle(MenuActionStyle(primary: false))
            }
        }
    }

    private func shortcutLine(_ title: String, _ key: String) -> some View {
        HStack { Text(title); Spacer(); Text(key).foregroundStyle(MenuColors.muted) }.font(.system(size: 12))
    }

    private func formField(_ title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(MenuColors.muted)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain).font(.system(size: 13)).padding(11)
                .background(Color.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(MenuColors.line, lineWidth: 1))
                .accessibilityLabel(title)
        }
    }

    private func draftBinding(_ keyPath: WritableKeyPath<SiteDraft, String>, rule: GatewayRule?) -> Binding<String> {
        Binding(get: { session.draft(for: rule)[keyPath: keyPath] }, set: { value in
            var draft = session.draft(for: rule)
            if keyPath == \.name, rule == nil, draft.domain.isEmpty || draft.domain == suggestedDomain(draft.name) {
                draft.domain = suggestedDomain(value)
            }
            draft[keyPath: keyPath] = value
            session.updateDraft(draft, for: rule)
        })
    }

    private func suggestedDomain(_ name: String) -> String {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty, value.unicodeScalars.allSatisfy({ $0.isASCII }) else { return "" }
        let slug = value.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        return slug.isEmpty ? "" : "\(String(slug.prefix(60))).test"
    }

    private func saveDraft() {
        guard session.selection?.draftKey != nil, !model.isSavingSite, !model.isGatewayBusy, !model.isLoadingSites else { return }
        let rule = selectedRule
        let draft = session.draft(for: rule)
        let originalSelection = session.selection
        Task {
            let saved = await model.saveSite(existingID: rule?.id, displayName: draft.name, domain: draft.domain, upstreamURL: draft.upstream, scheme: draft.https ? .https : .http, iconName: draft.iconName)
            guard saved else {
                let message = model.errorMessage ?? "站点未保存，请检查输入后重试。"
                if session.selection == originalSelection { session.editorError = message }
                else { session.notice = message }
                model.errorMessage = nil
                return
            }
            let draftUnchanged = session.draft(for: rule) == draft
            if draftUnchanged { session.clearDraft(for: rule?.id) }
            guard let id = model.lastSavedSiteID, let savedRule = model.rules.first(where: { $0.id == id }) else { return }
            if rule == nil, !draftUnchanged {
                // A save creates exactly one site, even if more typing arrived during I/O.
                session.drafts[id.uuidString] = session.draft(for: nil)
                session.clearDraft(for: nil)
                if session.selection == originalSelection { session.selection = .site(id) }
            }
            if session.selection == originalSelection, draftUnchanged {
                session.selection = .site(id)
                if rule == nil {
                    if model.isSiteReady(savedRule) && model.isGatewayRunning { openSite(savedRule) }
                    else { session.setupSiteID = id; session.selection = .gateway }
                } else if session.hostsEditingSiteID == id {
                    session.hostsEditingSiteID = nil
                    session.selection = .hosts
                }
            }
            session.notice = "\(savedRule.displayName) 已保存。"
        }
    }

    private func openSite(_ rule: GatewayRule) {
        guard rule.isEnabled else { session.notice = "站点已暂停，恢复后再打开。"; return }
        if !rule.managesHosts && !model.isSiteAccessReady(rule) {
            session.selection = .hosts
            session.notice = "此站点的 Hosts 映射已移除，请先恢复映射并应用。"
            return
        }
        guard model.isSiteReady(rule) && model.isGatewayRunning else {
            session.setupSiteID = rule.id
            session.selection = .gateway
            return
        }
        guard let url = rule.accessURL else { return }
        if model.isPreviewMode {
            session.notice = "预览：将打开 \(url.absoluteString)"
            return
        }
        if !NSWorkspace.shared.open(url) { session.notice = "无法打开默认浏览器，请复制访问地址。" }
    }

    private func copyAddress(_ rule: GatewayRule) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rule.accessURL?.absoluteString ?? rule.domain, forType: .string)
        session.notice = "已复制访问地址。"
    }

    private func siteIcon(_ rule: GatewayRule) -> OvoIcon { OvoIcon(rawValue: rule.iconName) ?? .globe }

    private func statusLabel(_ rule: GatewayRule) -> some View {
        HStack(spacing: 5) {
            Circle().fill(statusColor(rule)).frame(width: 5, height: 5)
            Text(statusText(rule)).lineLimit(1)
        }.foregroundStyle(statusColor(rule))
    }

    private func statusText(_ rule: GatewayRule) -> String {
        if !rule.isEnabled { return "已暂停" }
        if !model.isSiteReady(rule) { return "接入待配置" }
        if !model.isGatewayRunning { return "网关已停止" }
        switch model.diagnostic(for: rule.id) {
        case .unchecked: return "待检查"
        case .checking: return "检查中"
        case let .responding(code, _, _): return "已响应 · HTTP \(code)"
        case .unreachable: return "目标未连接"
        case .paused: return "已暂停"
        }
    }

    private func statusColor(_ rule: GatewayRule) -> Color {
        if !rule.isEnabled || !model.isGatewayRunning { return MenuColors.muted }
        if !model.isSiteReady(rule) { return MenuColors.amber }
        switch model.diagnostic(for: rule.id) {
        case .responding: return MenuColors.green
        case .unreachable: return MenuColors.amber
        default: return MenuColors.muted
        }
    }

    private func diagnosticText(_ rule: GatewayRule) -> String {
        switch model.diagnostic(for: rule.id) {
        case .unchecked: return "尚未检查"
        case .checking: return "检查中…"
        case let .responding(code, latency, _): return "HTTP \(code) · \(latency) ms"
        case let .unreachable(message, _): return message
        case .paused: return "站点已暂停"
        }
    }

    private func isChecking(_ rule: GatewayRule) -> Bool { if case .checking = model.diagnostic(for: rule.id) { return true }; return false }
    private func isResponding(_ rule: GatewayRule) -> Bool { if case .responding = model.diagnostic(for: rule.id) { return true }; return false }

    private func checkRow(_ icon: OvoIcon, _ title: String, _ value: String, ready: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            GeneratedIcon(icon, size: 20)
            Text(title).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 10)).foregroundStyle(ready ? MenuColors.green : MenuColors.muted)
                .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func setupStep(_ icon: OvoIcon, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            GeneratedIcon(icon, size: 23)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(MenuColors.muted)
            }
        }
    }

    private func infoNote(_ text: String, icon: OvoIcon) -> some View {
        HStack(alignment: .top, spacing: 8) {
            GeneratedIcon(icon, size: 18)
            Text(text).font(.system(size: 11)).foregroundStyle(MenuColors.muted).fixedSize(horizontal: false, vertical: true)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).menuCard()
    }

    private func iconButton(_ icon: OvoIcon, _ label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) { GeneratedIcon(icon, size: size).frame(minWidth: 26, minHeight: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func footer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12, content: content)
            .padding(.horizontal, 18).padding(.vertical, 14)
            .background(Color.black.opacity(0.13))
            .overlay(alignment: .top) { Rectangle().fill(MenuColors.line).frame(height: 0.5) }
    }
}

/// Observe the rendered fade on macOS 12 as well as newer systems. The revision
/// also animates so a rapid reversal can complete even if opacity never changed.
private struct MenuDetailFade: ViewModifier, Animatable {
    private let target: AnimatablePair<Double, Double>
    private let completion: @MainActor @Sendable () -> Void

    var animatableData: AnimatablePair<Double, Double> {
        didSet {
            guard animatableData == target else { return }
            let completion = completion
            // SwiftUI is updating its view tree; finish on the next main turn.
            DispatchQueue.main.async { completion() }
        }
    }

    init(opacity: Double, revision: Int, completion: @escaping @MainActor @Sendable () -> Void) {
        target = AnimatablePair(opacity, Double(revision))
        animatableData = target
        self.completion = completion
    }

    func body(content: Content) -> some View {
        content.opacity(animatableData.first)
    }
}

private struct MenuPanelSurface: ViewModifier {
    let width: CGFloat
    let height: CGFloat
    var detail = false
    func body(content: Content) -> some View {
        content
            .frame(width: width, height: height)
            .background(LinearGradient(
                colors: detail ? [Color(red: 0.23, green: 0.08, blue: 0.48), Color(red: 0.13, green: 0.06, blue: 0.22)] : [Color(red: 0.23, green: 0.07, blue: 0.52), Color(red: 0.26, green: 0.08, blue: 0.51), Color(red: 0.13, green: 0.05, blue: 0.25)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.25), lineWidth: 1))
    }
}

private struct MenuActionStyle: ButtonStyle {
    var primary: Bool
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(primary ? Color(red: 0.15, green: 0.09, blue: 0.29) : MenuColors.text)
            .padding(.horizontal, 13).padding(.vertical, 10)
            .background(primary ? Color(red: 0.77, green: 0.74, blue: 1) : Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? configuration.isPressed ? 0.7 : 1 : 0.4)
    }
}

private extension View {
    func menuCard() -> some View { background(MenuColors.surface, in: RoundedRectangle(cornerRadius: 10)) }
}
