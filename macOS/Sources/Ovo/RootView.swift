import OvoCore
import SwiftUI

struct RootView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            MistBackground()

            VStack(spacing: 0) {
                AppHeader(model: model)

                Group {
                    switch model.selectedSection {
                    case .overview:
                        OverviewView(model: model)
                    case .rules:
                        RulesView(model: model)
                    case .certificates:
                        CertificatesView(model: model)
                    case .hosts:
                        HostsView(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .preferredColorScheme(.light)
        .alert(
            "OVO",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button("知道了", role: .cancel) {
                model.errorMessage = nil
            }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

private struct AppHeader: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack(alignment: .top) {
            HStack {
                OvoBrandMark()
                    .padding(.top, 15)
                Spacer()
                GatewaySwitch(model: model)
            }
            .padding(.leading, 34)
            .padding(.trailing, 34)
            .padding(.top, 10)

            AppNavigation(selection: $model.selectedSection)
            .padding(.top, 13)
        }
        .frame(height: 74)
    }
}

private struct AppNavigation: View {
    @Binding var selection: AppSection

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppSection.allCases) { section in
                Button {
                    selection = section
                } label: {
                    Text(section.rawValue)
                        .font(.system(size: 14, weight: selection == section ? .semibold : .medium))
                        .foregroundStyle(selection == section ? OvoColors.blue : OvoColors.ink.opacity(0.78))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if selection == section {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.white.opacity(0.92))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(OvoColors.blue.opacity(0.10), lineWidth: 0.8)
                                    )
                                    .shadow(color: OvoColors.blue.opacity(0.13), radius: 8, y: 3)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == section ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(width: 440, height: 42)
        .background(
            Color(red: 0.89, green: 0.92, blue: 0.97).opacity(0.70),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(OvoColors.secondaryInk.opacity(0.13), lineWidth: 0.8)
        )
        .shadow(color: OvoColors.ink.opacity(0.05), radius: 14, y: 5)
    }
}

private struct GatewaySwitch: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 9) {
            StatusDot(
                color: model.isGatewayRunning ? OvoColors.blue : OvoColors.tertiaryInk,
                size: 8
            )
            Text(model.gatewayStatusText)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(OvoColors.secondaryInk)
            Toggle("", isOn: Binding(
                get: { model.isGatewayRunning },
                set: { _ in model.toggleGateway() }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(OvoColors.blue)
            .disabled(model.isGatewayBusy)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .glassCard(radius: 12, shadow: false)
    }
}
