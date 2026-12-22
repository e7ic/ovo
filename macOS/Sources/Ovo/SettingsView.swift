import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            if #available(macOS 13.0, *) {
                settingsForm.formStyle(.grouped)
            } else {
                ScrollView {
                    settingsForm.padding(12)
                }
            }
        }
        .padding(8)
        .onAppear {
            model.refreshSystemStatus()
        }
    }

    private var settingsForm: some View {
        Form {
            Section("代理服务") {
                SettingsRow("当前状态") {
                    SettingsStatusLabel(
                        title: model.gatewayStatusText,
                        color: model.isGatewayRunning ? .green : .secondary
                    )
                }
                SettingsRow("标准入口") {
                    Text("HTTP 80 · HTTPS 443").foregroundStyle(.secondary)
                }

                HStack {
                    Button(model.isGatewayRunning ? "停止代理" : "启动代理") {
                        model.toggleGateway()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isGatewayBusy)

                    if !model.isSystemReady {
                        Button("一键完成系统配置") {
                            model.completeSystemSetup()
                        }
                        .disabled(model.isSystemSetupWorking)
                    }
                }

                Text("OVO 只监听本机 loopback，不修改系统代理或 VPN 配置。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("系统接入") {
                SettingsRow("端口服务") {
                    SettingsStatusLabel(
                        title: model.portServiceStatus.rawValue,
                        color: model.isPortServiceEnabled ? .green : .orange
                    )
                }
                HStack {
                    if model.isPortServiceEnabled {
                        Button("重新安装") { model.installPortService() }
                        Button("移除", role: .destructive) { model.uninstallPortService() }
                    } else {
                        Button("安装端口服务") { model.installPortService() }
                    }
                    Spacer()
                }
                .disabled(model.isSystemSetupWorking)

                SettingsRow(".test 域名") {
                    SettingsStatusLabel(
                        title: model.testDomainsCovered ? "免密码可用" : "使用 Hosts 记录",
                        color: model.testDomainsCovered ? .green : .secondary
                    )
                }
                SettingsRow("Hosts") {
                    SettingsStatusLabel(
                        title: model.hostsNeedSync ? "待同步" : "已同步",
                        color: model.hostsNeedSync ? .orange : .green
                    )
                }
                HStack {
                    Button(model.hostsNeedSync ? "同步 Hosts" : "重新同步") {
                        model.synchronizeHosts()
                    }
                    Button("刷新状态") { model.refreshSystemStatus() }
                    Spacer()
                }
                .disabled(model.isSystemSetupWorking)

                SettingsRow("HTTPS 根证书") {
                    SettingsStatusLabel(
                        title: model.certificateStatus,
                        color: model.isCertificateTrusted ? .green : .orange
                    )
                }
                HStack {
                    Button(model.isCertificateTrusted ? "重新安装证书" : "生成并信任证书") {
                        model.installAndTrustCertificate()
                    }
                    Button("导出") { model.exportCertificate() }
                        .disabled(model.certificateStatus == "未生成")
                    if model.certificateStatus != "未生成" {
                        Button("移除", role: .destructive) { model.removeCertificate() }
                    }
                    Spacer()
                }
                .disabled(model.isSystemSetupWorking)
            }

            Section("运行偏好") {
                Toggle("启动应用后自动运行代理", isOn: Binding(
                    get: { model.startGatewayAtLaunch },
                    set: { model.updateStartAtLaunch($0) }
                ))
                Toggle("为本地开发覆盖 CORS 响应头", isOn: Binding(
                    get: { model.corsOverrideEnabled },
                    set: { model.updateCORSOverride($0) }
                ))
            }
        }
    }
}

private struct SettingsRow<Content: View>: View {
    let title: LocalizedStringKey
    let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        if #available(macOS 13.0, *) {
            LabeledContent { content } label: { Text(title) }
        } else {
            HStack {
                Text(title)
                Spacer()
                content
            }
        }
    }
}

private struct SettingsStatusLabel: View {
    let title: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(title)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(color)
    }
}
