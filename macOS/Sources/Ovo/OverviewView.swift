import OvoCore
import SwiftUI

struct OverviewView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 19) {
            OverviewHero(model: model)
                .frame(height: 238)

            TrafficWorkspaceView(model: model)
                .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 22)
    }
}

private struct OverviewHero: View {
    @ObservedObject var model: AppModel

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(model.currentLatency)")
                        .font(.system(size: 50, weight: .medium, design: .rounded))
                        .foregroundStyle(OvoColors.ink)
                    Text("ms")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(OvoColors.ink)
                }

                Text("本地代理")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(OvoColors.ink)

                HStack(spacing: 8) {
                    StatusDot(color: model.isGatewayRunning ? OvoColors.blue : OvoColors.tertiaryInk)
                    Text(model.gatewayStatusText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(model.isGatewayRunning ? OvoColors.blue : OvoColors.secondaryInk)
                }
                .padding(.top, 3)

                Text(model.gatewayAddressText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(OvoColors.secondaryInk)
                    .padding(.top, 10)

                if model.isSystemReady {
                    Text("配置域名无需追加端口")
                        .font(.system(size: 12))
                        .foregroundStyle(OvoColors.tertiaryInk)
                } else {
                    Button {
                        model.completeSystemSetup()
                    } label: {
                        Label("一键配置并启动", systemImage: "bolt.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(OvoColors.blue, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isSystemSetupWorking)
                }
            }
            .frame(width: 230, alignment: .leading)
            .position(x: 114 + 115, y: geometry.size.height / 2 - 8)

            ProxyDeviceImage()
                .frame(width: min(780, geometry.size.width * 0.54), height: 252)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2 + 5)
                .offset(y: 2)

            FlowMeter(intensity: min(1, Double(model.records.count) / 14.0))
                .frame(width: 120)
                .position(x: geometry.size.width * 0.80, y: geometry.size.height / 2 + 6)
        }
    }
}
