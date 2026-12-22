import SwiftUI

struct CertificatesView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("证书")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(OvoColors.ink)
                Text("HTTPS 本地域名需要由 OVO 根证书签发对应域名证书")
                    .font(.system(size: 13))
                    .foregroundStyle(OvoColors.tertiaryInk)
            }

            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        Image(systemName: model.isCertificateTrusted ? "checkmark.shield.fill" : "lock.shield")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(model.isCertificateTrusted ? OvoColors.green : OvoColors.blue)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("OVO Root CA")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(OvoColors.ink)
                            Text(model.certificateStatus)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(model.isCertificateTrusted ? OvoColors.green : OvoColors.orange)
                        }
                    }

                    Divider().overlay(OvoColors.line)

                    CertificateLine(title: "私钥", value: "存储在 macOS Keychain")
                    CertificateLine(title: "签发范围", value: "仅限已启用的 OVO 域名")
                    CertificateLine(title: "有效期", value: model.isCertificateTrusted ? "查看证书详情" : "尚未生成")
                    CertificateLine(title: "HTTPS 入口", value: "443")

                    Spacer()

                    HStack {
                        Button(model.isCertificateTrusted ? "重新安装证书" : "生成并信任根证书") {
                            model.installAndTrustCertificate()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(OvoColors.blue)
                        .disabled(model.isSystemSetupWorking)

                        Button("导出证书") {
                            model.exportCertificate()
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.certificateStatus == "未生成")

                        if model.certificateStatus != "未生成" {
                            Button("移除", role: .destructive) {
                                model.removeCertificate()
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.isSystemSetupWorking)
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .glassCard(radius: 16)

                VStack(alignment: .leading, spacing: 18) {
                    Text("安全原则")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(OvoColors.ink)

                    SecurityItem(
                        icon: "key",
                        title: "根私钥受 Keychain 保护",
                        detail: "仅允许 OVO 的证书服务访问，不导出明文私钥。"
                    )
                    SecurityItem(
                        icon: "person.crop.circle.badge.checkmark",
                        title: "明确授权",
                        detail: "安装或信任根证书前，始终由用户确认。"
                    )
                    SecurityItem(
                        icon: "network",
                        title: "仅监听本机",
                        detail: "端口服务把 80/443 绑定到 loopback，不向局域网开放。"
                    )
                    SecurityItem(
                        icon: "eye.slash",
                        title: "敏感字段脱敏",
                        detail: "Authorization、Cookie 等默认在详情中遮盖。"
                    )

                    Spacer()
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .glassCard(radius: 16)
            }
        }
        .padding(.horizontal, 40)
        .padding(.top, 22)
        .padding(.bottom, 30)
    }
}

private struct CertificateLine: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title).foregroundStyle(OvoColors.tertiaryInk)
            Spacer()
            Text(value).foregroundStyle(OvoColors.secondaryInk)
        }
        .font(.system(size: 12.5))
    }
}

private struct SecurityItem: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(OvoColors.blue)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(OvoColors.secondaryInk)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(OvoColors.tertiaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
