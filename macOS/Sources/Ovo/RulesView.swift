import OvoCore
import SwiftUI

struct RulesView: View {
    @ObservedObject var model: AppModel
    @State private var showingNewRule = false
    @State private var editingRule: GatewayRule?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("本地域名规则")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(OvoColors.ink)
                    Text("把不带端口的开发域名转发到实际服务端口")
                        .font(.system(size: 13))
                        .foregroundStyle(OvoColors.tertiaryInk)
                }
                Spacer()
                if model.hostsNeedSync {
                    Button {
                        model.synchronizeHosts()
                    } label: {
                        Label("同步 Hosts", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isSystemSetupWorking)
                }
                Button {
                    showingNewRule = true
                } label: {
                    Label("添加规则", systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .foregroundStyle(.white)
                        .background(OvoColors.blue, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                RuleMetric(title: "已配置", value: "\(model.rules.count)", subtitle: "条规则")
                RuleMetric(title: "已启用", value: "\(model.rules.filter(\.isEnabled).count)", subtitle: "正在参与匹配")
                RuleMetric(title: "标准入口", value: "80 · 443", subtitle: "访问域名无需端口")
            }

            VStack(spacing: 0) {
                HStack {
                    Text("状态").frame(width: 72, alignment: .leading)
                    Text("协议").frame(width: 80, alignment: .leading)
                    Text("域名").frame(maxWidth: .infinity, alignment: .leading)
                    Text("转发目标").frame(maxWidth: .infinity, alignment: .leading)
                    Text("操作").frame(width: 112, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(OvoColors.secondaryInk)
                .padding(.horizontal, 22)
                .frame(height: 42)

                Divider().overlay(OvoColors.line)

                if model.rules.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(OvoColors.softBlue)
                        Text("还没有域名规则")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(OvoColors.secondaryInk)
                        Text("添加后，OVO 会生成对应的本机 hosts 映射")
                            .font(.system(size: 12))
                            .foregroundStyle(OvoColors.tertiaryInk)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.rules) { rule in
                                HStack {
                                    Toggle("", isOn: Binding(
                                        get: { rule.isEnabled },
                                        set: { model.setRuleEnabled($0, rule: rule) }
                                    ))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.mini)
                                    .tint(OvoColors.blue)
                                    .frame(width: 72, alignment: .leading)

                                    Text(rule.scheme.rawValue)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(rule.scheme == .https ? OvoColors.purple : OvoColors.blue)
                                        .frame(width: 80, alignment: .leading)

                                    Text(rule.domain)
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                    Text(rule.targetHost + ":" + String(rule.targetPort))
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                    HStack(spacing: 4) {
                                        Button {
                                            editingRule = rule
                                        } label: {
                                            Text("编辑")
                                                .frame(width: 48, height: 28)
                                                .contentShape(Rectangle())
                                        }
                                        Button(role: .destructive) {
                                            model.removeRule(rule)
                                        } label: {
                                            Image(systemName: "trash")
                                                .frame(width: 32, height: 28)
                                                .contentShape(Rectangle())
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(OvoColors.secondaryInk)
                                    .frame(width: 112, alignment: .trailing)
                                }
                                .font(.system(size: 12.5))
                                .foregroundStyle(OvoColors.secondaryInk)
                                .padding(.horizontal, 22)
                                .frame(height: 48)
                                .overlay(alignment: .bottom) {
                                    Rectangle()
                                        .fill(OvoColors.line.opacity(0.75))
                                        .frame(height: 1)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .glassCard(radius: 16)

            HStack(spacing: 10) {
                Image(systemName: "info.circle")
                Text(model.hostsNeedSync
                    ? "规则已变更，请同步 Hosts 后使用无端口域名。"
                    : "域名已映射到 127.0.0.1；HTTP 与 HTTPS 均无需追加目标端口。")
            }
            .font(.system(size: 12))
            .foregroundStyle(model.hostsNeedSync ? OvoColors.orange : OvoColors.tertiaryInk)
        }
        .padding(.horizontal, 40)
        .padding(.top, 22)
        .padding(.bottom, 28)
        .sheet(isPresented: $showingNewRule) {
            RuleEditorSheet { domain, targetHost, targetPort, scheme in
                model.addRule(
                    domain: domain,
                    targetHost: targetHost,
                    targetPort: targetPort,
                    scheme: scheme
                )
            }
        }
        .sheet(item: $editingRule) { rule in
            RuleEditorSheet(existingRule: rule) { domain, targetHost, targetPort, scheme in
                var updated = rule
                updated.domain = GatewayRule.normalized(domain)
                updated.targetHost = targetHost
                updated.targetPort = targetPort
                updated.scheme = scheme
                model.updateRule(updated)
            }
        }
    }
}

private struct RuleMetric: View {
    let title: String
    let value: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(OvoColors.tertiaryInk)
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .foregroundStyle(OvoColors.ink)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(OvoColors.tertiaryInk)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 14, shadow: false)
    }
}

private struct RuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var domain: String
    @State private var targetHost: String
    @State private var targetPort: String
    @State private var scheme: GatewayScheme
    let onSave: (String, String, UInt16, GatewayScheme) -> Void

    init(
        existingRule: GatewayRule? = nil,
        onSave: @escaping (String, String, UInt16, GatewayScheme) -> Void
    ) {
        _domain = State(initialValue: existingRule?.domain ?? "")
        _targetHost = State(initialValue: existingRule?.targetHost ?? "127.0.0.1")
        _targetPort = State(initialValue: existingRule.map { String($0.targetPort) } ?? "3000")
        _scheme = State(initialValue: existingRule?.scheme ?? .http)
        self.onSave = onSave
    }

    private var parsedPort: UInt16? { UInt16(targetPort) }
    private var canSave: Bool {
        !GatewayRule.normalized(domain).isEmpty
            && !targetHost.trimmingCharacters(in: .whitespaces).isEmpty
            && parsedPort != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("配置域名转发")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(OvoColors.ink)

            Form {
                TextField("域名", text: $domain, prompt: Text("api.dev.test"))
                Picker("入口协议", selection: $scheme) {
                    ForEach(GatewayScheme.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                TextField("目标主机", text: $targetHost)
                TextField("目标端口", text: $targetPort)
            }
            .formStyle(.grouped)

            HStack {
                Text("访问地址：\(scheme == .https ? "https" : "http")://\(GatewayRule.normalized(domain).isEmpty ? "域名" : GatewayRule.normalized(domain))")
                    .font(.system(size: 11))
                    .foregroundStyle(OvoColors.tertiaryInk)
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    guard let parsedPort else { return }
                    onSave(domain, targetHost, parsedPort, scheme)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(24)
        .frame(width: 480, height: 400)
    }
}
