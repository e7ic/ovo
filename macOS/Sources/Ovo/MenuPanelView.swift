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
    private var isBusy: Bool { model.isSavingSite || model.isGatewayBusy || model.isLoadingSites }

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
        .onChange(of: session.isSearching) { if $0 { searchFocused = true } }
        .background(shortcuts)
        .alert("OVO", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .onChange(of: model.followMessage) { message in
            guard let message else { return }
            session.say(message)
            model.followMessage = nil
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
            Button("手动添加") { session.selection = .newSite }
                .keyboardShortcut("n", modifiers: .command)
            Button("搜索地址") {
                guard !model.rules.isEmpty else { return }
                if session.compactLayout { session.selection = nil }
                session.isSearching = true
                searchFocused = true
            }.keyboardShortcut("f", modifiers: .command)
            Button("保存更改") { saveDraft() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(session.selection?.draftKey == nil || isBusy)
        }
        .hidden()
        .accessibilityHidden(true)
    }

    private var mainPanel: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                GeneratedIcon(.ovo, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text("OVO").font(.system(size: 20, weight: .bold))
                    Text(model.summaryText).font(.system(size: 12)).foregroundStyle(MenuColors.muted)
                }
                Spacer(minLength: 4)
                if model.isGatewayBusy { ProgressView().controlSize(.small).tint(MenuColors.cyan) }
                if !model.rules.isEmpty {
                    iconButton(.search, session.isSearching ? "关闭搜索" : "搜索地址", size: 20) {
                        session.isSearching.toggle()
                        if !session.isSearching { session.query = "" }
                    }
                }
            }
            .padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 14)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if session.isSearching {
                        HStack(spacing: 8) {
                            GeneratedIcon(.search, size: 16)
                            TextField("搜索名称或域名", text: $session.query)
                                .textFieldStyle(.plain).focused($searchFocused)
                                .accessibilityLabel("搜索地址")
                                .onAppear { searchFocused = true }
                        }
                        .padding(10).background(Color.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if let problem = homeProblem { problemCard(problem) }
                    if model.isLoadingSites {
                        HStack(spacing: 10) { ProgressView().controlSize(.small); Text("正在读取地址…").foregroundStyle(MenuColors.muted) }
                            .frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else {
                        if !model.discoveredServices.isEmpty {
                            sectionTitle("发现正在运行的服务")
                            VStack(spacing: 7) {
                                ForEach(model.discoveredServices) { discoveredRow($0) }
                            }
                        }
                        if !model.rules.isEmpty {
                            sectionTitle("我的地址")
                            if visibleRules.isEmpty {
                                Text("没有匹配的地址。").font(.system(size: 12)).foregroundStyle(MenuColors.muted).padding(.horizontal, 4)
                            }
                            VStack(spacing: 7) {
                                ForEach(visibleRules) { siteRow($0) }
                            }
                        } else if model.discoveredServices.isEmpty {
                            emptyState
                        }
                    }
                }.padding(.horizontal, 12).padding(.bottom, 16)
            }
            if let notice = session.notice {
                HStack(spacing: 10) {
                    Text(notice).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let undo = session.undo {
                        Button("撤销") { session.notice = nil; undo() }
                            .buttonStyle(.plain).foregroundStyle(MenuColors.cyan)
                    }
                    iconButton(.close, "关闭提示", size: 12) { session.notice = nil }
                }
                .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 6)
                .background(Color.black.opacity(0.22))
            }
            footer {
                Button { session.select(.newSite) } label: {
                    HStack(spacing: 7) { GeneratedIcon(.add, size: 17); Text("手动添加") }
                }.buttonStyle(MenuActionStyle(primary: false))
                Spacer()
                Button { session.select(.mac) } label: {
                    HStack(spacing: 7) { GeneratedIcon(.settings, size: 17); Text("这台 Mac") }
                }.buttonStyle(MenuActionStyle(primary: false))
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

    private struct HomeProblem {
        let title: String
        let detail: String
        let action: String
        var resumes = false
    }

    /// At most one thing to fix, and only once there is an address it affects.
    private var homeProblem: HomeProblem? {
        guard !model.rules.isEmpty, !model.isLoadingSites, !model.isGatewayBusy else { return nil }
        if let owner = model.entryConflict {
            return HomeProblem(
                title: "\(owner.port) 端口被 \(owner.processName ?? "另一个程序") 占用",
                detail: "你的地址暂时打不开。退出它之后，OVO 会自己恢复。", action: "查看处理方法"
            )
        }
        if model.portServiceStatus == .unavailable {
            return HomeProblem(title: "80 和 443 入口没有在运行", detail: "你的地址暂时打不开，OVO 正在重试。", action: "查看")
        }
        if !model.isSystemReady {
            return HomeProblem(title: "还差一步设置", detail: "看一下要改动什么，确认后地址就能打开。", action: "去设置")
        }
        if case .failed = model.gatewayState {
            return HomeProblem(title: "转发没有在运行", detail: "你的地址暂时打不开。", action: "重新开始", resumes: true)
        }
        if !model.isGatewayRunning {
            return HomeProblem(title: "全部地址已暂停", detail: "恢复后，地址会继续使用原来的设置。", action: "恢复", resumes: true)
        }
        return nil
    }

    private func problemCard(_ problem: HomeProblem) -> some View {
        warningCard(problem.title, problem.detail) {
            Button(problem.action) {
                if problem.resumes { model.toggleGateway() } else { session.selection = .mac }
            }.buttonStyle(MenuActionStyle(primary: false))
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            GeneratedIcon(.terminal, size: 48)
            Text("启动你的开发服务").font(.system(size: 16, weight: .semibold))
            Text("像平常一样运行 npm run dev，\nOVO 会在这里显示它。")
                .font(.system(size: 12)).foregroundStyle(MenuColors.muted).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.vertical, 44)
    }

    private func discoveredRow(_ service: DiscoveredService) -> some View {
        let name = model.suggestion(for: service)?.name
        return HStack(spacing: 12) {
            GeneratedIcon(.terminal, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(name ?? "Docker 里的服务").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(sourceText(service))
                    .font(.system(size: 11)).foregroundStyle(MenuColors.muted).lineLimit(1).truncationMode(.middle)
                    .help(service.projectPath ?? "")
            }
            Spacer(minLength: 0)
            Button("忽略") { ignore(service, name: name ?? ":\(service.port)") }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(MenuColors.muted)
                .accessibilityLabel("忽略 \(name ?? "端口 \(service.port)")")
            Button(name == nil ? "起名…" : "添加") { add(service) }
                .buttonStyle(MenuActionStyle(primary: true)).disabled(isBusy)
                .accessibilityLabel("添加 \(name ?? "端口 \(service.port)")")
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
        .background(MenuColors.surface, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(MenuColors.line, lineWidth: 0.5))
    }

    private func sourceText(_ service: DiscoveredService) -> String {
        guard let project = service.projectPath else { return ":\(service.port) · 需要你起个名字" }
        return "\(service.processName) · :\(service.port) · \(folderText(project))"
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
                        statusLabel(rule).font(.system(size: 11))
                    }
                    Spacer(minLength: 0)
                }.padding(.leading, 12).padding(.vertical, 12).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看 \(rule.displayName)，\(model.status(of: rule).text)")
            .accessibilityValue(session.selection == .site(rule.id) ? "已展开" : "已收起")
            iconButton(.open, "在浏览器打开 \(rule.displayName)", size: 19) { openSite(rule) }
                .padding(.trailing, 10)
        }
        .background(MenuColors.surface, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(session.selection == .site(rule.id) ? MenuColors.cyan : MenuColors.line, lineWidth: session.selection == .site(rule.id) ? 1.3 : 0.5))
        .contextMenu {
            Button("复制地址") { copyAddress(rule) }
            Button(rule.isFavorite ? "取消置顶" : "置顶") { Task { _ = await model.toggleFavorite(id: rule.id) } }
            Button(rule.isEnabled ? "暂停" : "恢复") { togglePause(rule) }
            Divider()
            Button("删除", role: .destructive) { delete(rule) }
        }
    }

    private var detailPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if session.compactLayout {
                    Button { session.dismissDetail() } label: {
                        GeneratedIcon(.arrowRight, size: 18).rotationEffect(.degrees(180))
                    }.buttonStyle(.plain).accessibilityLabel("返回主面板")
                }
                GeneratedIcon(detailIcon, size: 34)
                VStack(alignment: .leading, spacing: 4) {
                    Text(selectedRule?.displayName ?? displayedSelection?.title ?? "地址详情")
                        .font(.system(size: 18, weight: .semibold)).lineLimit(1)
                        .accessibilityAddTraits(.isHeader).accessibilityFocused($detailHeadingFocused)
                    if let rule = selectedRule {
                        statusLabel(rule).font(.system(size: 11))
                    } else {
                        Text(detailSubtitle).font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                    }
                }
                Spacer(minLength: 4)
                if let rule = selectedRule {
                    iconButton(.favorite, rule.isFavorite ? "取消置顶" : "置顶", size: 21) {
                        Task { _ = await model.toggleFavorite(id: rule.id) }
                    }.opacity(rule.isFavorite ? 1 : 0.45).disabled(model.isSavingSite)
                }
                iconButton(.close, "收起详情", size: 18) { session.dismissDetail() }
            }.padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 16)
            if displayedSelection == .newSite {
                newSitePanel
            } else if let rule = selectedRule {
                sitePanel(rule)
            } else if displayedSelection == .hosts {
                hostsPanel
            } else {
                macPanel
            }
        }
        .modifier(MenuPanelSurface(width: session.panelWidth, height: session.panelHeight, detail: true))
        .accessibilityElement(children: .contain).accessibilityLabel("详情面板")
    }

    private var detailIcon: OvoIcon {
        if let rule = selectedRule { return siteIcon(rule) }
        switch displayedSelection {
        case .newSite: return .add
        case .hosts: return .docs
        default: return .gateway
        }
    }

    private var detailSubtitle: String {
        switch displayedSelection {
        case .newSite: return "用于没有自动出现的服务"
        case .hosts: return "自定义域名写在这里"
        default: break
        }
        if model.isSystemSetupWorking { return "正在应用设置…" }
        if model.entryConflict != nil || model.portServiceStatus == .unavailable { return "需要处理" }
        return model.isSystemReady && !model.canEnableTestDomains ? "一切就绪" : "还没有设置完"
    }

    // MARK: - One address

    private func sitePanel(_ rule: GatewayRule) -> some View {
        let draft = editingDraft
        let problem = draftProblem(draft, excluding: rule.id)
        return VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text(rule.accessURL?.absoluteString ?? rule.domain)
                            .font(.system(size: 14, weight: .semibold)).textSelection(.enabled)
                        Spacer(minLength: 4)
                        iconButton(.copy, "复制地址", size: 19) { copyAddress(rule) }
                    }.padding(14).menuCard()

                    siteAdvice(rule)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("连接到").font(.system(size: 11, weight: .medium)).foregroundStyle(MenuColors.muted)
                        HStack(alignment: .top, spacing: 8) {
                            if let project = model.project(for: rule) {
                                targetChoice("跟随项目", "\(folderText(project))\n端口变了自动跟上", selected: draft.projectPath != nil) {
                                    updateDraft(for: rule) {
                                        $0.projectPath = project
                                        $0.upstream = SiteDraft(rule: rule).upstream
                                    }
                                }
                            }
                            targetChoice("固定端口", "始终连接你填写的端口", selected: draft.projectPath == nil) {
                                updateDraft(for: rule) {
                                    $0.projectPath = nil
                                    if $0.upstream.isEmpty { $0.upstream = String(rule.targetPort) }
                                }
                            }
                        }
                    }
                    if draft.projectPath == nil {
                        formField("端口", placeholder: "8080", text: draftBinding(\.upstream, rule: rule))
                    }
                    formField("名称", placeholder: "例如 Studio", text: draftBinding(\.name, rule: rule))
                    formField("域名", placeholder: "studio.test", text: draftBinding(\.domain, rule: rule))
                    if isDirty { draftHint(problem, domain: draft.domain, savedDomain: rule.domain) }
                    if !draft.https {
                        HStack {
                            Text("这个地址还在用 HTTP。").font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                            Spacer()
                            Button("改用 HTTPS") { updateDraft(for: rule) { $0.https = true } }
                                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(MenuColors.cyan)
                        }
                    }
                    if let error = session.editorError { infoNote(error, icon: .warning) }
                    Button("删除这个地址") { delete(rule) }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(MenuColors.amber).disabled(isBusy)
                }.padding(.horizontal, 22).padding(.bottom, 20)
            }
            footer {
                if isDirty {
                    Button("放弃更改") { session.clearDraft(for: rule.id) }.buttonStyle(MenuActionStyle(primary: false))
                    Spacer(minLength: 4)
                    Button(model.isSavingSite ? "正在保存…" : "保存") { saveDraft() }
                        .buttonStyle(MenuActionStyle(primary: true)).disabled(isBusy || problem != nil)
                } else {
                    Button { togglePause(rule) } label: {
                        HStack(spacing: 6) {
                            GeneratedIcon(rule.isEnabled ? .pause : .play, size: 16)
                            Text(rule.isEnabled ? "暂停" : "恢复")
                        }
                    }.buttonStyle(MenuActionStyle(primary: false)).disabled(isBusy)
                    Spacer(minLength: 4)
                    Button("在浏览器打开") { openSite(rule) }
                        .buttonStyle(MenuActionStyle(primary: true)).disabled(!rule.isEnabled)
                }
            }
        }
    }

    /// Says what to do about anything but a working address.
    @ViewBuilder
    private func siteAdvice(_ rule: GatewayRule) -> some View {
        switch model.status(of: rule) {
        case .waiting:
            let source = rule.projectPath.map { "上次来自 \(folderText($0))。" } ?? "没有服务在使用 :\(rule.targetPort)。"
            warningCard("服务没有在运行", source + "像平常一样启动它，地址会自己恢复，打开着的页面也会自动刷新。") {
                let ports = model.candidatePorts(for: rule)
                if !ports.isEmpty {
                    Text("这个项目还开着别的端口，是它吗？").font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                    portButtons(ports, rule: rule)
                }
            }
        case let .choosePort(ports):
            warningCard("这个项目开着几个端口", "选一个给 \(rule.domain) 用，OVO 会记住。") {
                portButtons(ports, rule: rule)
            }
        case .needsSetup:
            if !rule.managesHosts, !model.isSiteAccessReady(rule), !model.isCoveredTestDomain(rule.domain) {
                warningCard("Hosts 记录已移除", "恢复 \(rule.domain) 的记录后，这个地址才能打开。") {
                    Button("管理 Hosts 记录") { session.selection = .hosts }.buttonStyle(MenuActionStyle(primary: false))
                }
            } else {
                warningCard("还差一步设置", "这个地址已保存。设置完这台 Mac 就能打开。") {
                    Button("去设置") { session.setupSiteID = rule.id; session.selection = .mac }
                        .buttonStyle(MenuActionStyle(primary: false))
                }
            }
        case .unavailable:
            warningCard("暂时打不开", "问题出在这台 Mac 的入口，不是你的服务。") {
                Button("查看原因") { session.selection = .mac }.buttonStyle(MenuActionStyle(primary: false))
            }
        case .paused:
            infoNote(rule.isEnabled ? "全部地址都已暂停。" : "已暂停，浏览器会显示暂停说明。恢复后立即可用。", icon: .pause)
        case .running, .checking:
            EmptyView()
        }
    }

    private func portButtons(_ ports: [UInt16], rule: GatewayRule) -> some View {
        HStack(spacing: 8) {
            ForEach(ports.prefix(4), id: \.self) { port in
                Button(":\(String(port))") {
                    Task {
                        if await model.choosePort(port, id: rule.id) { session.say("\(rule.displayName) 连接到 :\(port)。") }
                    }
                }.buttonStyle(MenuActionStyle(primary: false)).disabled(isBusy)
                    .accessibilityLabel("连接到端口 \(String(port))")
            }
        }
    }

    private func targetChoice(_ title: String, _ detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(MenuColors.muted).lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .background(selected ? Color.white.opacity(0.14) : MenuColors.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? MenuColors.cyan : MenuColors.line, lineWidth: selected ? 1.3 : 0.5))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var newSitePanel: some View {
        let draft = editingDraft
        let isStarted = draft != SiteDraft()
        let problem = draftProblem(draft, excluding: nil)
        return VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    formField("端口", placeholder: "8080", text: draftBinding(\.upstream, rule: nil))
                    formField("名称", placeholder: "例如 Blog", text: draftBinding(\.name, rule: nil))
                    formField("域名", placeholder: "blog.test", text: draftBinding(\.domain, rule: nil))
                    if isStarted {
                        draftHint(problem, domain: draft.domain, savedDomain: nil)
                    } else {
                        Text("HTTPS 会自动开启。").font(.system(size: 11)).foregroundStyle(MenuColors.muted)
                    }
                    if let error = session.editorError { infoNote(error, icon: .warning) }
                }.padding(.horizontal, 22).padding(.bottom, 20)
            }
            footer {
                if isStarted {
                    Button("清空") { session.clearDraft(for: nil) }.buttonStyle(MenuActionStyle(primary: false))
                }
                Spacer(minLength: 4)
                Button(model.isSavingSite ? "正在添加…" : "添加") { saveDraft() }
                    .buttonStyle(MenuActionStyle(primary: true)).disabled(isBusy || problem != nil)
            }
        }
    }

    // MARK: - This Mac

    private var macPanel: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    if let owner = model.entryConflict {
                        warningCard("\(owner.processName ?? "另一个程序") 正在使用 \(owner.port) 端口", conflictAdvice(owner)) {
                            if let command = stopCommand(owner) {
                                Text(command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                                    .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 7))
                            }
                            Button("重新检查") { Task { await model.recheckEntry() } }.buttonStyle(MenuActionStyle(primary: false))
                        }
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        macRow(model.testDomainsCovered, ".test 域名", testDomainText)
                        macRow(model.isPortServiceEnabled, "80 和 443 入口", entryText, warns: model.portServiceStatus == .unavailable)
                        macRow(model.isCertificateTrusted, "本机证书", certificateText)
                    }.padding(16).menuCard()

                    if model.rules.isEmpty, !model.isSystemReady {
                        infoNote("先在主面板添加一个地址，再一起设置。", icon: .info)
                    } else if model.portServiceStatus != .unavailable, !model.isSystemReady {
                        setupSummary
                    } else if model.isSystemReady {
                        testDomainAdvice
                    }
                    if model.isSystemSetupWorking {
                        HStack(spacing: 9) {
                            ProgressView().controlSize(.small)
                            Text("正在应用设置，请完成 macOS 授权…").font(.system(size: 11))
                        }
                    }
                    if model.corsOverrideEnabled {
                        warningCard("旧选项“覆盖 CORS 响应头”还开着", "它会改动全部地址的跨域响应。新版不再提供这个选项，建议改在开发服务里配置跨域。关闭后不能再打开。") {
                            Button("关闭它") { model.updateCORSOverride(false) }.buttonStyle(MenuActionStyle(primary: false))
                        }
                    }
                    if model.isSystemReady, !model.rules.isEmpty || LoginItem.isAvailable {
                        VStack(alignment: .leading, spacing: 16) {
                            if !model.rules.isEmpty {
                                switchRow("转发全部地址", "关闭后，所有地址都暂时打不开", isOn: model.isGatewayRunning) { _ in model.toggleGateway() }
                                    .disabled(isBusy)
                            }
                            if LoginItem.isAvailable {
                                switchRow("登录时启动", "开机后地址直接可用", isOn: model.opensAtLogin) { model.setOpensAtLogin($0) }
                            }
                        }.padding(16).menuCard()
                    }
                    VStack(alignment: .leading, spacing: 13) {
                        if showsHostsLink {
                            linkButton("自定义域名的 Hosts 记录") { model.refreshHosts(); session.selection = .hosts }
                        }
                        if !model.ignoredProjects.isEmpty {
                            linkButton("重新显示已忽略的 \(model.ignoredProjects.count) 个服务") { model.showIgnoredProjects() }
                        }
                        if model.isCertificateTrusted {
                            linkButton("导出本机证书（公钥）…") { model.exportCertificate() }
                        }
                    }
                    Text("OVO 只读取你自己启动的开发服务的名称、端口和所在文件夹，数据只留在这台 Mac。")
                        .font(.system(size: 11)).foregroundStyle(MenuColors.muted).fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 8) {
                        shortcutLine("手动添加", "⌘ N")
                        shortcutLine("搜索地址", "⌘ F")
                        shortcutLine("保存更改", "⌘ S")
                        shortcutLine("收起详情，再收起主面板", "Esc")
                    }
                }.padding(.horizontal, 22).padding(.bottom, 22)
            }
            footer {
                Button("退出 OVO") { NSApp.terminate(nil) }.buttonStyle(MenuActionStyle(primary: false))
                    .help("关闭面板不会停止转发，退出 OVO 会停止")
                Spacer(minLength: 4)
                if !model.rules.isEmpty, model.portServiceStatus != .unavailable, !model.isSystemReady {
                    Button(model.isPortServiceEnabled || model.certificateStatus != "未生成" ? "继续设置" : "开始设置") {
                        model.completeSystemSetup()
                    }.buttonStyle(MenuActionStyle(primary: true)).disabled(isBusy)
                } else if model.isSystemReady, model.isGatewayRunning, let rule = model.rules.first(where: { $0.id == session.setupSiteID }) {
                    Button("打开 \(rule.domain)") {
                        session.setupSiteID = nil
                        session.selection = .site(rule.id)
                        openSite(rule)
                    }.buttonStyle(MenuActionStyle(primary: true))
                }
            }
        }
        .onAppear { model.refreshSystemStatus() }
    }

    private var setupSummary: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("这次会做").font(.system(size: 12, weight: .semibold))
            if !model.isPortServiceEnabled { setupLine("安装 80 和 443 入口，只接受本机访问") }
            if model.canEnableTestDomains { setupLine("让 .test 域名指向本机，以后新增地址不再需要密码") }
            if model.hostsNeedSync { setupLine("把现有地址的域名写入 Hosts") }
            if model.requiresHTTPSCertificate, !model.isCertificateTrusted { setupLine("生成并信任本机证书") }
            Text("macOS 会请你确认，证书可能单独确认一次。取消后，地址会保留。")
                .font(.system(size: 11)).foregroundStyle(MenuColors.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func setupLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("·").foregroundStyle(MenuColors.cyan)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 12))
    }

    @ViewBuilder
    private var testDomainAdvice: some View {
        if model.canEnableTestDomains {
            VStack(alignment: .leading, spacing: 10) {
                infoNote("再授权一次，以后新增、改名或删除 .test 地址都不需要密码。更新入口时，已打开的页面会重连一次。", icon: .globe)
                Button("启用 .test 免密码") { model.completeSystemSetup() }
                    .buttonStyle(MenuActionStyle(primary: false)).disabled(isBusy)
            }
        } else if model.testDomainState == .ownedByAnotherTool {
            infoNote("这台 Mac 的 .test 域名已由其他工具管理（/etc/resolver/test）。OVO 没有改动它，会继续使用 Hosts 记录。", icon: .info)
        } else if !model.testDomainsCovered {
            infoNote(".test 设置已写入，但没有生效，可能被 VPN 或其他 DNS 工具接管。OVO 会继续使用 Hosts 记录。", icon: .warning)
        }
    }

    private var testDomainText: String {
        if model.testDomainsCovered { return "全部指向本机，新增地址不再需要密码" }
        switch model.testDomainState {
        case .ownedByAnotherTool: return "由其他工具管理，OVO 改用 Hosts 记录"
        case .installed where model.isPortServiceCurrent: return "没有生效，OVO 改用 Hosts 记录"
        default: return "设置后，.test 域名都指向本机"
        }
    }

    private var entryText: String {
        if let owner = model.entryConflict { return "\(owner.port) 被占用" }
        switch model.portServiceStatus {
        case .enabled: return "只接受本机访问"
        case .notInstalled: return "设置后，地址后面不用再写端口"
        case .unavailable: return "没有在运行，OVO 正在重试"
        }
    }

    private var certificateText: String {
        if model.isCertificateTrusted { return "已受信任，私钥保存在钥匙串" }
        if !model.rules.isEmpty, !model.requiresHTTPSCertificate { return "现有地址都用 HTTP，暂时不需要" }
        return model.certificateStatus == "未生成" ? "设置后，浏览器会信任 HTTPS" : "已生成，还没有受信任"
    }

    private func conflictAdvice(_ owner: PortStatus.Owner) -> String {
        stopCommand(owner) == nil
            ? "OVO 不会替你关闭别的程序。退出它之后，OVO 会自己恢复。"
            : "OVO 不会替你关闭别的程序。如果它是用 Homebrew 安装的，可以在终端运行下面的命令，之后 OVO 会自己恢复。"
    }

    private func stopCommand(_ owner: PortStatus.Owner) -> String? {
        switch owner.processName {
        case "nginx": return "sudo brew services stop nginx"
        case "httpd": return "sudo apachectl stop"
        case "caddy": return "sudo brew services stop caddy"
        default: return nil
        }
    }

    private var showsHostsLink: Bool {
        model.hostsReadFailed || model.managedHostsRecords.contains {
            // The first setup writes `.test` names by itself, so there is nothing to manage yet.
            $0.status != .covered && !($0.status == .pendingAdd && $0.domain.hasSuffix(".test"))
        }
    }

    private func macRow(_ ready: Bool, _ title: String, _ detail: String, warns: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 11) {
            GeneratedIcon(ready ? .success : warns ? .warning : .info, size: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(MenuColors.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }

    private func switchRow(_ title: String, _ detail: String, isOn: Bool, set: @escaping @MainActor @Sendable (Bool) -> Void) -> some View {
        // Passing `set` directly crashes the Swift 6.1.2 compiler.
        Toggle(isOn: Binding(get: { isOn }, set: { set($0) })) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(MenuColors.muted)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).controlSize(.small).tint(Color(red: 0.65, green: 0.54, blue: 0.97))
    }

    private func linkButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(MenuColors.cyan)
    }

    private var hostsPanel: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("不以 .test 结尾的域名要写入系统 Hosts，才会指向这台 Mac。删除记录不会删除地址，但恢复之前它打不开。")
                        .font(.system(size: 12)).foregroundStyle(MenuColors.muted)
                    if model.hostsReadFailed {
                        infoNote("无法读取系统 Hosts，以下为上次读取的记录。请刷新成功后再应用。", icon: .warning)
                    }
                    if model.managedHostsRecords.isEmpty {
                        infoNote("还没有 OVO 的 Hosts 记录。", icon: .globe)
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
                Text("用于：\(rule.displayName)").font(.system(size: 11)).foregroundStyle(MenuColors.muted)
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
                        Button(rule.managesHosts ? "删除记录" : "恢复记录") {
                            Task { _ = await model.setHostsManaged(!rule.managesHosts, id: rule.id) }
                        }.foregroundStyle(rule.managesHosts ? MenuColors.amber : MenuColors.cyan)
                    }
                }.buttonStyle(.plain).font(.system(size: 12))
                    .disabled(model.isGatewayBusy || model.isSavingSite || model.isLoadingSites)
            } else {
                Text("原来的地址已删除或改名。点击“应用到 Hosts”清理这条旧记录。")
                    .font(.system(size: 11)).foregroundStyle(MenuColors.amber)
            }
            if !record.unmanagedAddresses.isEmpty {
                Text("管理区块外也有此域名：\(record.unmanagedAddresses.joined(separator: "、"))。这些手动记录会保留；删除 OVO 的记录后仍可能生效。")
                    .font(.system(size: 11)).foregroundStyle(MenuColors.amber)
            }
        }.padding(14).menuCard()
    }

    private func shortcutLine(_ title: String, _ key: String) -> some View {
        HStack { Text(title); Spacer(); Text(key) }.font(.system(size: 11)).foregroundStyle(MenuColors.muted)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func folderText(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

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

    private func draftProblem(_ draft: SiteDraft, excluding id: UUID?) -> String? {
        do {
            _ = try SiteConfigurationValidator.validate(
                name: draft.name, domain: draft.domain,
                // A following site has no port to type.
                upstreamURL: draft.projectPath == nil ? draft.upstream : "localhost:3000",
                existingRules: model.rules, excludingID: id
            )
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func draftHint(_ problem: String?, domain: String, savedDomain: String?) -> some View {
        Text(problem ?? domainHint(domain, savedDomain: savedDomain))
            .font(.system(size: 11)).foregroundStyle(problem == nil ? MenuColors.muted : MenuColors.amber)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func domainHint(_ input: String, savedDomain: String?) -> String {
        let domain = GatewayRule.normalized(input)
        if domain == savedDomain || model.isCoveredTestDomain(domain) { return "保存后立即生效，不需要密码。" }
        if domain.hasSuffix(".test") { return "保存后需要授权一次。" }
        return model.testDomainsCovered
            ? "自定义域名要写入 Hosts，需要一次密码。用 .test 域名则不需要。"
            : "自定义域名要写入 Hosts，需要一次密码。"
    }

    private func updateDraft(for rule: GatewayRule, _ change: (inout SiteDraft) -> Void) {
        var draft = session.draft(for: rule)
        change(&draft)
        session.updateDraft(draft, for: rule)
    }

    private func draftBinding(_ keyPath: WritableKeyPath<SiteDraft, String>, rule: GatewayRule?) -> Binding<String> {
        Binding(get: { session.draft(for: rule)[keyPath: keyPath] }, set: { value in
            var draft = session.draft(for: rule)
            // SwiftUI can write an unchanged value back when a field loses focus.
            guard draft[keyPath: keyPath] != value else { return }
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
        return slug.isEmpty ? "" : "\(String(slug.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))).test"
    }

    private func add(_ service: DiscoveredService) {
        guard service.projectPath != nil else {
            var draft = session.draft(for: nil)
            draft.upstream = String(service.port)
            session.updateDraft(draft, for: nil)
            session.selection = .newSite
            return
        }
        Task {
            guard await model.addSite(for: service),
                  let rule = model.rules.first(where: { $0.id == model.lastSavedSiteID })
            else {
                session.say(model.errorMessage ?? "没有添加成功，请再试一次。")
                model.errorMessage = nil
                return
            }
            announce(rule)
        }
    }

    /// Tells the user a new address works, or takes them to what is still missing.
    private func announce(_ rule: GatewayRule) {
        let address = rule.accessURL?.absoluteString ?? rule.domain
        if model.entryConflict != nil || model.portServiceStatus == .unavailable {
            session.say("已添加 \(address)，入口恢复后可用。")
        } else if !model.isSiteReady(rule) {
            session.setupSiteID = rule.id
            session.selection = .mac
            session.say("已添加 \(address)，设置完这台 Mac 就能打开。")
        } else if !model.isGatewayRunning {
            session.say("已添加 \(address)，恢复转发后可用。")
        } else {
            session.say("\(address) 可以用了。")
        }
    }

    private func ignore(_ service: DiscoveredService, name: String) {
        model.setIgnored(true, project: service.ignoreKey)
        session.say("不再提示 \(name)。") { model.setIgnored(false, project: service.ignoreKey) }
    }

    private func delete(_ rule: GatewayRule) {
        guard let index = model.rules.firstIndex(where: { $0.id == rule.id }) else { return }
        Task {
            guard await model.deleteSite(id: rule.id) else { return }
            session.clearDraft(for: rule.id)
            if session.selection == .site(rule.id) { session.selection = nil }
            session.say(model.hostsNeedSync ? "已删除 \(rule.displayName)。它的 Hosts 记录可以稍后清理。" : "已删除 \(rule.displayName)。") {
                Task { await model.restoreSite(rule, at: index) }
            }
        }
    }

    private func togglePause(_ rule: GatewayRule) {
        Task {
            guard await model.setSiteEnabled(!rule.isEnabled, id: rule.id) else { return }
            session.say(rule.isEnabled ? "\(rule.displayName) 已暂停，其他地址不受影响。" : "\(rule.displayName) 已恢复。")
            await model.refreshServices()
        }
    }

    private func saveDraft() {
        guard session.selection?.draftKey != nil, !isBusy else { return }
        let rule = selectedRule
        let draft = session.draft(for: rule)
        guard draftProblem(draft, excluding: rule?.id) == nil else { return }
        let originalSelection = session.selection
        Task {
            let saved = await model.saveSite(
                existingID: rule?.id, displayName: draft.name, domain: draft.domain, upstreamURL: draft.upstream,
                scheme: draft.https ? .https : .http, iconName: draft.iconName, projectPath: draft.projectPath
            )
            guard saved else {
                let message = model.errorMessage ?? "没有保存成功，请检查后再试。"
                if session.selection == originalSelection { session.editorError = message }
                else { session.say(message) }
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
            }
            let stayedHere = session.selection == originalSelection
            if stayedHere { session.selection = .site(id) }
            if rule == nil, stayedHere {
                announce(savedRule)
            } else if rule != nil, stayedHere, draftUnchanged, session.hostsEditingSiteID == id {
                session.hostsEditingSiteID = nil
                session.selection = .hosts
                session.say("\(savedRule.displayName) 已保存。")
            } else {
                session.say(model.isSiteReady(savedRule) ? "\(savedRule.displayName) 已保存，立即生效。" : "\(savedRule.displayName) 已保存。")
            }
            await model.refreshServices()
        }
    }

    private func openSite(_ rule: GatewayRule) {
        guard rule.isEnabled else { session.say("\(rule.displayName) 已暂停，恢复后再打开。"); return }
        if !rule.managesHosts && !model.isSiteAccessReady(rule) && model.isPortServiceEnabled {
            session.selection = .hosts
            session.say("\(rule.domain) 的 Hosts 记录已移除，请先恢复并应用。")
            return
        }
        guard model.isSiteReady(rule) && model.isGatewayRunning else {
            session.setupSiteID = rule.id
            session.selection = .mac
            return
        }
        guard let url = rule.accessURL else { return }
        if model.isPreviewMode {
            session.say("预览：将打开 \(url.absoluteString)")
            return
        }
        if !NSWorkspace.shared.open(url) { session.say("没能打开默认浏览器，请复制地址。") }
    }

    private func copyAddress(_ rule: GatewayRule) {
        let address = rule.accessURL?.absoluteString ?? rule.domain
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(address, forType: .string)
        session.say("已复制 \(address)")
    }

    private func siteIcon(_ rule: GatewayRule) -> OvoIcon { OvoIcon(rawValue: rule.iconName) ?? .globe }

    private func statusLabel(_ rule: GatewayRule) -> some View {
        let status = model.status(of: rule)
        let color: Color = switch status {
        case .running: MenuColors.green
        case .paused, .checking: MenuColors.muted
        default: MenuColors.amber
        }
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(status.text).lineLimit(1)
        }.foregroundStyle(color)
    }

    private func warningCard<Content: View>(_ title: String, _ detail: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 11) {
            GeneratedIcon(.warning, size: 23)
            VStack(alignment: .leading, spacing: 9) {
                Text(title).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.system(size: 12)).foregroundStyle(MenuColors.muted).fixedSize(horizontal: false, vertical: true)
                content()
            }
            Spacer(minLength: 0)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(MenuColors.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(MenuColors.amber.opacity(0.45), lineWidth: 0.8))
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
