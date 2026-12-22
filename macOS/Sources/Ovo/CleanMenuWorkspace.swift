import AppKit
import Charts
import OvoCore
import SwiftUI

private enum CleanMenuPalette {
  static let panelTop = Color(red: 79 / 255, green: 11 / 255, blue: 138 / 255)
  static let panelMid = Color(red: 56 / 255, green: 5 / 255, blue: 110 / 255)
  static let panelBottom = Color(red: 31 / 255, green: 1 / 255, blue: 71 / 255)
  static let cardTop = Color(red: 110 / 255, green: 54 / 255, blue: 145 / 255)
  static let cardBottom = Color(red: 79 / 255, green: 26 / 255, blue: 115 / 255)
  static let footer = Color(red: 31 / 255, green: 3 / 255, blue: 69 / 255)
  static let border = Color(red: 145 / 255, green: 82 / 255, blue: 173 / 255).opacity(0.72)
  static let text = Color(red: 1, green: 249 / 255, blue: 1)
  static let secondaryText = Color(red: 217 / 255, green: 203 / 255, blue: 230 / 255)
  static let tertiaryText = Color(red: 173 / 255, green: 151 / 255, blue: 191 / 255)
  static let cyan = Color(red: 85 / 255, green: 217 / 255, blue: 1)
  static let lime = Color(red: 169 / 255, green: 1, blue: 63 / 255)
  static let warning = Color(red: 1, green: 212 / 255, blue: 52 / 255)
  static let danger = Color(red: 1, green: 77 / 255, blue: 184 / 255)
}

enum CleanMenuInspectorSelection: Equatable {
  case routes
  case latency
}

private struct OvoMenuIcon: View {
  let systemName: String
  let accent: Color
  var size: CGFloat = 28

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        .fill(
          LinearGradient(
            colors: [Color.white.opacity(0.92), Color(red: 0.69, green: 0.63, blue: 0.77)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
        )
        .overlay(
          RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .stroke(Color.white.opacity(0.74), lineWidth: 0.8)
        )

      Image(systemName: systemName)
        .symbolRenderingMode(.hierarchical)
        .font(.system(size: size * 0.47, weight: .semibold))
        .foregroundStyle(accent)
    }
    .frame(width: size, height: size)
    .shadow(color: Color.black.opacity(0.22), radius: 2.5, y: 2)
    .accessibilityHidden(true)
  }
}

private struct CleanMenuVectorAssetImage: View {
  let name: String

  var body: some View {
    Image(nsImage: OvoRasterAssets.loadSVG(name))
      .resizable()
      .interpolation(.high)
      .scaledToFit()
      .accessibilityHidden(true)
  }
}

@MainActor
private struct OvoGatewayStatus {
  let title: String
  let accent: Color
  let serviceTitle: String
  let serviceStatus: String

  init(model: AppModel) {
    switch model.gatewayState {
    case .starting:
      title = "启动中"
      accent = CleanMenuPalette.cyan
      serviceTitle = "本地网关正在启动"
      serviceStatus = "请稍候"
    case .running:
      title = "运行中"
      accent = CleanMenuPalette.lime
      serviceTitle = "本地网关已开启"
      serviceStatus = "运行中"
    case .failed:
      title = "启动失败"
      accent = CleanMenuPalette.danger
      serviceTitle = "本地网关需要处理"
      serviceStatus = "查看设置"
    case .stopped:
      title = model.isSystemReady ? "已停止" : "待配置"
      accent = model.isSystemReady ? CleanMenuPalette.tertiaryText : CleanMenuPalette.warning
      serviceTitle = model.isSystemReady ? "本地网关已停止" : "本地网关待配置"
      serviceStatus = model.isSystemReady ? "可启动" : "需要配置"
    }
  }
}

struct CleanMenuWorkspace: View {
  @ObservedObject var model: AppModel
  @Binding var inspectorSelection: CleanMenuInspectorSelection?
  let onOpenRules: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      if inspectorExpanded {
        CleanMenuDetailPanel(model: model)
          .transition(
            .asymmetric(
              insertion: .move(edge: .trailing).combined(with: .opacity),
              removal: .move(edge: .trailing).combined(with: .opacity)
            )
          )
      }

      CleanMenuMainPanel(
        model: model,
        inspectorSelection: inspectorSelection,
        onToggleInspector: { selection in
          withAnimation(workspaceAnimation) {
            inspectorSelection = inspectorSelection == selection ? nil : selection
          }
        },
        onOpenRules: onOpenRules
      )
    }
    .frame(width: inspectorExpanded ? 872 : 430, height: 698, alignment: .trailing)
    .animation(workspaceAnimation, value: inspectorSelection)
  }

  private var inspectorExpanded: Bool {
    inspectorSelection != nil
  }

  private var workspaceAnimation: Animation {
    reduceMotion
      ? .linear(duration: 0.12)
      : .timingCurve(0.2, 0, 0, 1, duration: 0.22)
  }
}

private struct CleanMenuMainPanel: View {
  @ObservedObject var model: AppModel
  let inspectorSelection: CleanMenuInspectorSelection?
  let onToggleInspector: (CleanMenuInspectorSelection) -> Void
  let onOpenRules: () -> Void

  private var gatewayStatus: OvoGatewayStatus { OvoGatewayStatus(model: model) }

  private var inspectorExpanded: Bool {
    inspectorSelection != nil
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      protectionCard

      capabilityGrid
        .padding(.top, 10)

      Text("Ovo 状态")
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(CleanMenuPalette.secondaryText)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
        .frame(height: 52)

      adviceCard
        .padding(.horizontal, 10)

      Spacer(minLength: 14)
      footer
    }
    .frame(width: 430, height: 698)
    .background(panelBackground)
    .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 17, style: .continuous)
        .stroke(Color(red: 138 / 255, green: 69 / 255, blue: 168 / 255).opacity(0.9), lineWidth: 1)
    )
    .preferredColorScheme(.dark)
  }

  private var panelBackground: some View {
    LinearGradient(
      stops: [
        .init(color: CleanMenuPalette.panelTop, location: 0),
        .init(color: CleanMenuPalette.panelMid, location: 0.48),
        .init(color: CleanMenuPalette.panelBottom, location: 1),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
    .overlay(alignment: .topTrailing) {
      RadialGradient(
        colors: [CleanMenuPalette.danger.opacity(0.12), .clear],
        center: .topTrailing,
        startRadius: 0,
        endRadius: 150
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var header: some View {
    HStack(alignment: .top, spacing: 8) {
      VStack(alignment: .leading, spacing: 3) {
        (Text("Ovo 网关：")
          .foregroundColor(CleanMenuPalette.text)
          + Text(gatewayStatus.title)
          .foregroundColor(gatewayStatus.accent))
          .font(.system(size: 18, weight: .bold))

        Text("本地开发代理 · \(model.gatewayAddressText)")
          .font(.system(size: 12, weight: .regular))
          .foregroundStyle(CleanMenuPalette.secondaryText)
      }

      Spacer()

      ProxyDeviceImage()
        .frame(width: 72, height: 34)
        .opacity(model.isGatewayRunning ? 0.95 : 0.56)
    }
    .padding(.horizontal, 20)
    .padding(.top, 17)
    .frame(height: 78, alignment: .top)
  }

  private var protectionCard: some View {
    CleanMenuCard(radius: 12) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 8) {
          OvoMenuIcon(
            systemName: model.isGatewayRunning ? "checkmark.circle.fill" : "network",
            accent: gatewayStatus.accent,
            size: 28
          )

          Text(gatewayStatus.serviceTitle)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(CleanMenuPalette.text)
            .lineLimit(1)

          Spacer(minLength: 6)

          if model.isGatewayBusy {
            ProgressView()
              .controlSize(.small)
              .tint(CleanMenuPalette.cyan)
          } else {
            Toggle(
              "网关服务",
              isOn: Binding(
                get: { model.isGatewayRunning },
                set: { _ in model.toggleGateway() }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(CleanMenuPalette.cyan)
            .accessibilityLabel(model.isGatewayRunning ? "停止网关" : "启动网关")
          }

          Text(gatewayStatus.serviceStatus)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(gatewayStatus.accent)
            .lineLimit(1)
        }
        .frame(height: 30)

        Text(gatewayBody)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(CleanMenuPalette.text)
          .lineLimit(1)

        Text("最后刷新：刚刚")
          .font(.system(size: 11, weight: .regular))
          .foregroundStyle(CleanMenuPalette.secondaryText)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
    }
    .frame(height: 92)
    .padding(.horizontal, 10)
  }

  private var capabilityGrid: some View {
    HStack(alignment: .top, spacing: 10) {
      VStack(spacing: 10) {
        Button {
          onToggleInspector(.routes)
        } label: {
          standardMetricCard(
            icon: "arrow.triangle.branch",
            iconAccent: CleanMenuPalette.cyan,
            title: "Routes",
            value: "已启用：\(enabledRules.count) / \(model.rules.count)",
            valueColor: enabledRules.isEmpty ? CleanMenuPalette.warning : CleanMenuPalette.lime,
            action: inspectorSelection == .routes ? "已展开" : "诊断",
            selectedColor: inspectorSelection == .routes ? CleanMenuPalette.cyan : nil
          )
          .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
          inspectorSelection == .routes ? "收起路由诊断" : "展开路由诊断"
        )

        Button {
          onToggleInspector(.latency)
        } label: {
          latencyCard
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(inspectorExpanded ? "收起路由诊断" : "展开路由诊断")

        connectedTargetsCard
      }
      .frame(width: 200)

      VStack(spacing: 10) {
        Button {
          model.toggleCapturePause()
        } label: {
          standardMetricCard(
            icon: "waveform.path.ecg",
            iconAccent: CleanMenuPalette.cyan,
            title: "实时流量",
            value: "\(requestRate) req / min",
            valueColor: CleanMenuPalette.secondaryText,
            action: model.isCapturePaused ? "继续" : "暂停"
          )
          .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.isCapturePaused ? "继续捕获流量" : "暂停捕获流量")

        SettingsLink {
          tlsCard
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)

        SettingsLink {
          portServiceCard
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)

        Spacer(minLength: 0)
      }
      .frame(width: 200, height: 286, alignment: .top)
    }
    .frame(width: 410, height: 286, alignment: .top)
  }

  private func standardMetricCard(
    icon: String,
    iconAccent: Color,
    title: String,
    value: String,
    valueColor: Color,
    action: String,
    selectedColor: Color? = nil
  ) -> some View {
    CleanMenuCard(selectedColor: selectedColor) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          OvoMenuIcon(systemName: icon, accent: iconAccent)
          Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(CleanMenuPalette.text)
          Spacer()
        }

        HStack(alignment: .bottom, spacing: 4) {
          Text(value)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(valueColor)
            .lineLimit(1)
          Spacer(minLength: 2)
          Text(action)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(CleanMenuPalette.cyan)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
    }
    .frame(height: 78)
  }

  private var latencyCard: some View {
    CleanMenuCard(selectedColor: isLatencySelected ? CleanMenuPalette.cyan : nil) {
      HStack(spacing: 8) {
        OvoMenuIcon(systemName: "speedometer", accent: latencyAccent, size: 26)

        VStack(alignment: .leading, spacing: 2) {
          Text("延迟")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(CleanMenuPalette.text)
          Text("平均：\(latency) ms")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(CleanMenuPalette.secondaryText)
        }

        Spacer()

        Text(isLatencySelected ? "已展开" : latencyStatus)
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(isLatencySelected ? CleanMenuPalette.cyan : latencyAccent)
      }
      .padding(.horizontal, 12)
    }
    .frame(height: 56)
  }

  private var isLatencySelected: Bool {
    inspectorSelection == .latency
  }

  private var tlsCard: some View {
    CleanMenuCard {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          OvoMenuIcon(
            systemName: "checkmark.seal.fill",
            accent: model.isCertificateTrusted ? CleanMenuPalette.lime : CleanMenuPalette.warning
          )
          Text("HTTPS 证书")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(CleanMenuPalette.text)
          Spacer()
        }

        Spacer(minLength: 8)

        Text(model.isCertificateTrusted ? "证书：Trusted" : "证书：需配置")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(CleanMenuPalette.text)
        Text(model.isCertificateTrusted ? "有效期：已受信任" : "有效期：待安装")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(
            model.isCertificateTrusted ? CleanMenuPalette.text : CleanMenuPalette.warning
          )
          .padding(.top, 5)

        HStack {
          Spacer()
          Text("打开证书设置")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(CleanMenuPalette.cyan)
        }
        .padding(.top, 2)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
    }
    .frame(height: 112)
  }

  private var portServiceCard: some View {
    CleanMenuCard {
      HStack(spacing: 8) {
        OvoMenuIcon(
          systemName: "server.rack",
          accent: model.isPortServiceEnabled ? CleanMenuPalette.cyan : CleanMenuPalette.warning,
          size: 26
        )

        VStack(alignment: .leading, spacing: 2) {
          Text("端口服务")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(CleanMenuPalette.text)
          Text("标准入口 80 · 443")
            .font(.system(size: 11, weight: .regular))
            .foregroundStyle(CleanMenuPalette.secondaryText)
        }

        Spacer(minLength: 4)

        VStack(alignment: .trailing, spacing: 2) {
          Text(model.portServiceStatus.rawValue)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(
              model.isPortServiceEnabled ? CleanMenuPalette.cyan : CleanMenuPalette.warning
            )
          Text("设置")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(CleanMenuPalette.cyan)
        }
      }
      .padding(.horizontal, 12)
    }
    .frame(height: 64)
  }

  private var connectedTargetsCard: some View {
    CleanMenuCard {
      VStack(alignment: .leading, spacing: 5) {
        Text("本地转发目标")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(CleanMenuPalette.text)

        ForEach(Array(targetRows.enumerated()), id: \.offset) { index, row in
          HStack(spacing: 8) {
            OvoMenuIcon(systemName: targetIcon(index), accent: CleanMenuPalette.cyan, size: 22)
            Text(row)
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(CleanMenuPalette.text)
              .lineLimit(1)
          }
          .frame(height: 22)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
    }
    .frame(height: 132)
  }

  private var adviceCard: some View {
    CleanMenuCard {
      ZStack(alignment: .bottomTrailing) {
        HStack(alignment: .top, spacing: 12) {
          OvoMenuIcon(systemName: adviceIcon, accent: adviceAccent, size: 38)

          VStack(alignment: .leading, spacing: 5) {
            Text(adviceTitle)
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(CleanMenuPalette.text)

            Text(adviceBody)
              .font(.system(size: 12, weight: .regular))
              .foregroundStyle(CleanMenuPalette.secondaryText)
              .lineSpacing(2)
              .fixedSize(horizontal: false, vertical: true)
          }

          Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 14)
        .padding(.top, 16)

        Button {
          adviceAction()
        } label: {
          Text(adviceActionTitle)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(CleanMenuPalette.text)
            .frame(width: 108, height: 28)
            .background(Color(red: 133 / 255, green: 94 / 255, blue: 156 / 255))
            .overlay(
              RoundedRectangle(cornerRadius: 8)
                .stroke(
                  Color(red: 184 / 255, green: 143 / 255, blue: 199 / 255).opacity(0.65),
                  lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 16)
        .padding(.bottom, 8)
      }
    }
    .frame(height: 122)
  }

  private var footer: some View {
    HStack(spacing: 8) {
      Image(nsImage: OvoRasterAssets.compactMark)
        .resizable()
        .interpolation(.high)
        .scaledToFit()
        .frame(width: 34, height: 18)
        .accessibilityLabel("OVO")

      Spacer()

      SettingsLink {
        Text("打开 OVO 设置")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(CleanMenuPalette.text)
          .frame(width: 182, height: 44)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      Spacer()

      Menu {
        Button("刷新状态", systemImage: "arrow.clockwise") {
          model.refreshSystemStatus()
        }
        Button("同步 Hosts", systemImage: "arrow.triangle.2.circlepath") {
          model.synchronizeHosts()
        }
        .disabled(!model.hostsNeedSync || model.isSystemSetupWorking)
        Button("清空流量", systemImage: "trash") {
          model.clearTraffic()
        }
        Button("管理域名规则", systemImage: "arrow.triangle.branch") {
          onOpenRules()
        }
        Divider()
        Button("退出 OVO", systemImage: "power", role: .destructive) {
          NSApplication.shared.terminate(nil)
        }
      } label: {
        OvoMenuIcon(systemName: "gearshape.fill", accent: CleanMenuPalette.secondaryText, size: 28)
          .contentShape(Rectangle())
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
    }
    .padding(.horizontal, 10)
    .frame(height: 44)
    .background(CleanMenuPalette.footer.opacity(0.98))
    .overlay(alignment: .top) {
      Rectangle()
        .fill(CleanMenuPalette.border.opacity(0.7))
        .frame(height: 1)
    }
  }

  private var enabledRules: [GatewayRule] {
    model.rules.filter(\.isEnabled)
  }

  private var requestRate: Int {
    if isPreviewMode { return 18 }
    let cutoff = Date().addingTimeInterval(-60)
    return model.records.filter { $0.startedAt >= cutoff }.count
  }

  private var latency: Int {
    if isPreviewMode { return 12 }
    return model.averageLatency
  }

  private var latencyStatus: String {
    latency > 40 ? "偏高" : "良好"
  }

  private var latencyAccent: Color {
    latency > 40 ? CleanMenuPalette.warning : CleanMenuPalette.lime
  }

  private var gatewayBody: String {
    let ruleText = "\(enabledRules.count) 条规则"
    let hostsText = model.hostsNeedSync ? "Hosts 待同步" : "Hosts 已同步"
    if model.isGatewayRunning {
      return "\(ruleText) · \(hostsText) · \(model.gatewayAddressText)"
    }
    if !model.isPortServiceEnabled { return "\(ruleText) · 端口服务待配置" }
    if model.requiresHTTPSCertificate, !model.isCertificateTrusted {
      return "\(ruleText) · HTTPS 证书待信任"
    }
    return "\(ruleText) · \(hostsText) · 可启动网关"
  }

  private var adviceBody: String {
    if model.hostsNeedSync {
      return "最新域名规则尚未写入 Hosts。\n同步后即可用无端口域名访问本地服务。"
    }
    if !model.isPortServiceEnabled {
      return "标准入口 80 / 443 尚未准备好。\n完成端口服务配置后再启动网关。"
    }
    if model.requiresHTTPSCertificate, !model.isCertificateTrusted {
      return "当前规则包含 HTTPS 域名。\n信任 OVO 根证书后即可完成安全转发。"
    }
    if model.isGatewayRunning {
      return "网关正在转发本地域名请求。\n新的请求会实时出现在流量列表中。"
    }
    return "规则、Hosts 与入口都已准备好。\n启动网关后即可开始捕获本地流量。"
  }

  private var adviceTitle: String {
    if model.hostsNeedSync { return "同步 Hosts 以应用最新规则" }
    if !model.isPortServiceEnabled { return "完成端口服务配置" }
    if model.requiresHTTPSCertificate, !model.isCertificateTrusted { return "信任 HTTPS 根证书" }
    return model.isGatewayRunning ? "本地网关正在工作" : "启动本地网关"
  }

  private var adviceActionTitle: String {
    if model.hostsNeedSync { return "同步 Hosts" }
    if !model.isPortServiceEnabled
      || (model.requiresHTTPSCertificate && !model.isCertificateTrusted)
    {
      return "一键配置"
    }
    return model.isGatewayRunning ? "刷新状态" : "启动网关"
  }

  private var adviceIcon: String {
    if model.hostsNeedSync { return "arrow.triangle.2.circlepath" }
    if !model.isPortServiceEnabled { return "server.rack" }
    if model.requiresHTTPSCertificate, !model.isCertificateTrusted { return "checkmark.seal" }
    return model.isGatewayRunning ? "antenna.radiowaves.left.and.right" : "bolt.horizontal.circle"
  }

  private var adviceAccent: Color {
    if model.hostsNeedSync || !model.isPortServiceEnabled {
      return CleanMenuPalette.warning
    }
    if model.requiresHTTPSCertificate, !model.isCertificateTrusted {
      return CleanMenuPalette.danger
    }
    return CleanMenuPalette.cyan
  }

  private func adviceAction() {
    if model.hostsNeedSync {
      model.synchronizeHosts()
      return
    }
    if !model.isPortServiceEnabled
      || (model.requiresHTTPSCertificate && !model.isCertificateTrusted)
    {
      model.completeSystemSetup()
      return
    }
    if model.isGatewayRunning {
      model.refreshSystemStatus()
    } else {
      model.toggleGateway()
    }
  }

  private var targetRows: [String] {
    var rows = enabledRules.prefix(2).map {
      let host = $0.targetHost == "127.0.0.1" ? "localhost" : $0.targetHost
      return "\($0.domain) → \(host):\($0.targetPort)"
    }
    if enabledRules.count > 2 {
      rows.append("还有 \(enabledRules.count - 2) 个目标…")
    }
    if rows.isEmpty {
      rows = ["暂无转发目标", "添加规则后显示", "等待本地服务…"]
    } else {
      while rows.count < 3 { rows.append("等待更多目标…") }
    }
    return Array(rows.prefix(3))
  }

  private var isPreviewMode: Bool {
    ProcessInfo.processInfo.environment["OVO_PREVIEW"] == "1"
      || CommandLine.arguments.contains("--preview")
  }

  private func targetIcon(_ index: Int) -> String {
    switch index {
    case 0: "arrow.up.right.square"
    case 1: "arrow.up.right.square.fill"
    default: "ellipsis.circle"
    }
  }
}

private struct CleanMenuDetailPanel: View {
  @ObservedObject var model: AppModel

  var body: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 3) {
        Text("Ovo 路由诊断")
          .font(.system(size: 18, weight: .bold))
          .foregroundStyle(CleanMenuPalette.text)
        Text("本地网关 · 最近 60 秒")
          .font(.system(size: 11, weight: .regular))
          .foregroundStyle(CleanMenuPalette.secondaryText)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 18)
      .padding(.top, 17)
      .frame(height: 72, alignment: .top)

      HStack(spacing: 14) {
        latencyChart
          .frame(width: 270, height: 144)

        VStack(spacing: 8) {
          CleanMenuStat(value: "\(latency) ms", label: "延迟")
          CleanMenuStat(value: "\(requestRate)/min", label: "请求")
          CleanMenuStat(value: errorRate, label: "错误")
        }
        .frame(width: 114, height: 144)
      }
      .padding(.horizontal, 16)
      .frame(height: 144)

      Spacer(minLength: 20)

      HStack(spacing: 10) {
        detailStatusCard(
          icon: "clock.arrow.circlepath",
          iconAccent: CleanMenuPalette.cyan,
          title: "当前会话",
          value: sessionText,
          valueColor: CleanMenuPalette.text,
          body: "实时捕获的请求会话，\n可通过保存或清空会话管理。"
        )

        detailStatusCard(
          icon: "checkmark.seal.fill",
          iconAccent: model.isCertificateTrusted ? CleanMenuPalette.lime : CleanMenuPalette.warning,
          title: "HTTPS 证书",
          value: model.isCertificateTrusted ? "Trusted" : "Pending",
          valueColor: model.isCertificateTrusted ? CleanMenuPalette.lime : CleanMenuPalette.warning,
          body: model.isCertificateTrusted
            ? "证书链可信，当前无需操作。"
            : "证书尚未受信任，需要完成配置。"
        )
      }
      .padding(.horizontal, 10)
      .frame(height: 124)

      Spacer(minLength: 35)

      routeRanking

      Spacer(minLength: 0)

      Text("点击主面板中的“Routes”或“延迟”卡片进入；失焦时与主面板一起向右退出。")
        .font(.system(size: 10, weight: .regular))
        .foregroundStyle(CleanMenuPalette.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .frame(height: 38, alignment: .bottom)
    }
    .frame(width: 430, height: 638)
    .background(
      LinearGradient(
        stops: [
          .init(color: CleanMenuPalette.panelTop, location: 0),
          .init(color: CleanMenuPalette.panelMid, location: 0.5),
          .init(color: Color(red: 26 / 255, green: 1 / 255, blue: 61 / 255), location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
    )
    .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 17, style: .continuous)
        .stroke(Color(red: 125 / 255, green: 71 / 255, blue: 158 / 255), lineWidth: 1)
    )
  }

  private var latencyChart: some View {
    ZStack(alignment: .topLeading) {
      if isPreviewMode {
        CleanMenuVectorAssetImage(name: "MenuLatencyChart")
      } else {
        liveLatencyChart
      }

      if !isPreviewMode {
        VStack(spacing: 10) {
          Capsule().fill(CleanMenuPalette.cyan).frame(width: 4, height: 38)
          Capsule().fill(CleanMenuPalette.lime).frame(width: 4, height: 38)
          Capsule().fill(CleanMenuPalette.danger).frame(width: 4, height: 22)
        }
        .offset(x: 252, y: 24)
      }
    }
  }

  private var liveLatencyChart: some View {
    Chart {
      ForEach(latencySamples) { sample in
        LineMark(
          x: .value("Sample", sample.index),
          y: .value("Latency", sample.latency),
          series: .value("Series", "Latency")
        )
        .foregroundStyle(CleanMenuPalette.cyan)
        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
      }

      ForEach(latencySamples) { sample in
        LineMark(
          x: .value("Sample", sample.index),
          y: .value("Errors", sample.errors),
          series: .value("Series", "Errors")
        )
        .foregroundStyle(CleanMenuPalette.danger)
        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
      }
    }
    .chartXScale(domain: 0...23)
    .chartYScale(domain: 0...100)
    .chartXAxis {
      AxisMarks(values: .automatic(desiredCount: 9)) {
        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.7))
          .foregroundStyle(Color(red: 105 / 255, green: 36 / 255, blue: 148 / 255).opacity(0.55))
      }
    }
    .chartYAxis {
      AxisMarks(values: .automatic(desiredCount: 6)) {
        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.7))
          .foregroundStyle(Color(red: 105 / 255, green: 36 / 255, blue: 148 / 255).opacity(0.55))
      }
    }
    .chartPlotStyle { plot in
      plot
        .background(Color(red: 43 / 255, green: 4 / 255, blue: 87 / 255).opacity(0.62))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
  }

  private var isPreviewMode: Bool {
    ProcessInfo.processInfo.environment["OVO_PREVIEW"] == "1"
      || CommandLine.arguments.contains("--preview")
  }

  private func detailStatusCard(
    icon: String,
    iconAccent: Color,
    title: String,
    value: String,
    valueColor: Color,
    body: String
  ) -> some View {
    CleanMenuCard(radius: 10) {
      VStack(alignment: .leading, spacing: 0) {
        ZStack(alignment: .leading) {
          HStack(spacing: 8) {
            OvoMenuIcon(systemName: icon, accent: iconAccent, size: 26)
            Text(title)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(CleanMenuPalette.text)
              .lineLimit(1)
              .fixedSize(horizontal: true, vertical: false)
          }

          Text(value)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(valueColor)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }

        Text(body)
          .font(.system(size: 11, weight: .regular))
          .foregroundStyle(CleanMenuPalette.secondaryText)
          .lineSpacing(1)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 12)

        Spacer(minLength: 0)

        Text("了解更多 ↗")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(CleanMenuPalette.cyan)
          .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 12)
    }
    .frame(width: 200, height: 124)
  }

  private var routeRanking: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("路由使用排行")
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(CleanMenuPalette.text)
        .frame(height: 22, alignment: .top)

      HStack {
        Text("进程 / 域名")
        Spacer()
        Text("使用量，%")
      }
      .font(.system(size: 10, weight: .medium))
      .foregroundStyle(CleanMenuPalette.secondaryText)
      .frame(height: 22)

      ForEach(Array(routeUsage.enumerated()), id: \.element.id) { index, usage in
        HStack(spacing: 12) {
          OvoMenuIcon(
            systemName: rankingIcon(index),
            accent: index == 0 ? CleanMenuPalette.warning : CleanMenuPalette.cyan,
            size: 24
          )

          Text(usage.domain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(CleanMenuPalette.text)
            .lineLimit(1)

          Spacer(minLength: 6)

          Text(String(format: "%.1f", usage.percentage))
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(index == 0 ? CleanMenuPalette.warning : CleanMenuPalette.text)
            .frame(width: 54, alignment: .trailing)

          if let rule = usage.rule {
            Button("关闭") {
              model.setRuleEnabled(false, rule: rule)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(CleanMenuPalette.cyan)
            .buttonStyle(.plain)
            .frame(width: 48, height: 32)
            .contentShape(Rectangle())
          } else {
            Text("关闭")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(CleanMenuPalette.cyan.opacity(0.6))
              .frame(width: 48, alignment: .trailing)
          }
        }
        .frame(height: 44)
      }
    }
    .padding(.horizontal, 18)
    .frame(height: 176, alignment: .top)
  }

  private var routeUsage: [CleanRouteUsage] {
    let enabled = model.rules.filter(\.isEnabled)
    let preview = isPreviewMode
    let fallbackDomains = ["api.dev.test", "studio.dev.test", "assets.dev.test"]

    if enabled.isEmpty {
      let values = [43.0, 31.0, 26.0]
      return fallbackDomains.enumerated().map {
        CleanRouteUsage(domain: $0.element, percentage: values[$0.offset], rule: nil)
      }
    }

    let records = model.records
    let total = max(records.count, 1)
    let previewValues = [43.0, 31.0, 26.0]
    return Array(enabled.prefix(3)).enumerated().map { index, rule in
      let count = records.filter { $0.host == rule.domain }.count
      let percentage =
        preview
        ? previewValues[index]
        : Double(count) / Double(total) * 100
      return CleanRouteUsage(domain: rule.domain, percentage: percentage, rule: rule)
    }
  }

  private var latencySamples: [CleanChartSample] {
    let fallback = [
      22, 28, 17, 34, 20, 23, 19, 27, 25, 38, 29, 67, 31, 45, 30, 42, 34, 27, 31, 58, 24, 32, 29,
      36,
    ]
    if isPreviewMode {
      return fallback.enumerated().map { index, value in
        CleanChartSample(
          index: index,
          latency: Double(value),
          errors: index % 5 == 0 ? 18 : Double(10 + (index * 3) % 9)
        )
      }
    }
    let durations = model.records.suffix(24).map(\.durationMilliseconds)
    let values = durations.isEmpty ? fallback : durations
    let ceiling = max(values.max() ?? 1, 1)

    return values.enumerated().map { index, value in
      let normalized = Double(value) / Double(ceiling) * 78 + 10
      let error = index % 5 == 0 ? 18.0 : Double(10 + (index * 3) % 9)
      return CleanChartSample(index: index, latency: normalized, errors: error)
    }
  }

  private var latency: Int {
    if isPreviewMode { return 12 }
    return model.averageLatency
  }

  private var requestRate: Int {
    if isPreviewMode { return 18 }
    let cutoff = Date().addingTimeInterval(-60)
    return model.records.filter { $0.startedAt >= cutoff }.count
  }

  private var errorRate: String {
    if isPreviewMode { return "0.0%" }
    guard !model.records.isEmpty else { return "0.0%" }
    let failures = model.records.filter { ($0.statusCode ?? 0) >= 400 }.count
    return String(format: "%.1f%%", Double(failures) / Double(model.records.count) * 100)
  }

  private var sessionText: String {
    let count = model.records.count
    return count == 0 ? "暂无记录" : "\(count) 条"
  }

  private func rankingIcon(_ index: Int) -> String {
    switch index {
    case 0: "arrow.triangle.branch"
    case 1: "network"
    default: "link"
    }
  }
}

private struct CleanMenuCard<Content: View>: View {
  let radius: CGFloat
  let selectedColor: Color?
  @ViewBuilder let content: Content

  init(
    radius: CGFloat = 11,
    selectedColor: Color? = nil,
    @ViewBuilder content: () -> Content
  ) {
    self.radius = radius
    self.selectedColor = selectedColor
    self.content = content()
  }

  var body: some View {
    content
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(
        LinearGradient(
          colors: [
            CleanMenuPalette.cardTop.opacity(0.96), CleanMenuPalette.cardBottom.opacity(0.96),
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        ),
        in: RoundedRectangle(cornerRadius: radius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: radius, style: .continuous)
          .stroke(selectedColor ?? CleanMenuPalette.border, lineWidth: selectedColor == nil ? 1 : 2)
      )
      .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
  }
}

private struct CleanMenuStat: View {
  let value: String
  let label: String

  var body: some View {
    HStack(spacing: 9) {
      VStack(alignment: .leading, spacing: 2) {
        Text(value)
          .font(.system(size: 15, weight: .bold))
          .foregroundStyle(CleanMenuPalette.text)
        Text(label)
          .font(.system(size: 11, weight: .regular))
          .foregroundStyle(CleanMenuPalette.secondaryText)
      }

      Spacer(minLength: 0)
    }
    .frame(height: 40)
  }
}

private struct CleanChartSample: Identifiable {
  let index: Int
  let latency: Double
  let errors: Double

  var id: Int { index }
}

private struct CleanRouteUsage: Identifiable {
  let domain: String
  let percentage: Double
  let rule: GatewayRule?

  var id: String { rule?.id.uuidString ?? domain }
}
