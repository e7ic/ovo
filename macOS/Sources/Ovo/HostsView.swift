import OvoCore
import SwiftUI

struct HostsView: View {
    @ObservedObject var model: AppModel
    @State private var searchText = ""

    private var filteredEntries: [HostsEntry] {
        guard !searchText.isEmpty else { return model.hosts }
        let needle = searchText.lowercased()
        return model.hosts.filter {
            $0.address.lowercased().contains(needle)
                || $0.hostnames.joined(separator: " ").lowercased().contains(needle)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Hosts")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(OvoColors.ink)
                    Text("查看系统 hosts 与 OVO 管理的本地域名映射")
                        .font(.system(size: 13))
                        .foregroundStyle(OvoColors.tertiaryInk)
                }
                Spacer()
                Button {
                    model.synchronizeHosts()
                } label: {
                    Label(model.hostsNeedSync ? "同步 OVO 映射" : "重新同步", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .tint(OvoColors.blue)
                .disabled(model.isSystemSetupWorking)

                Button {
                    model.refreshHosts()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(OvoColors.tertiaryInk)
                TextField("搜索 IP 或域名", text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .glassCard(radius: 10, shadow: false)

            VStack(spacing: 0) {
                HStack {
                    Text("地址").frame(width: 180, alignment: .leading)
                    Text("域名").frame(maxWidth: .infinity, alignment: .leading)
                    Text("来源").frame(width: 100, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(OvoColors.secondaryInk)
                .padding(.horizontal, 22)
                .frame(height: 42)

                Divider().overlay(OvoColors.line)

                if filteredEntries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(OvoColors.softBlue)
                        Text("没有匹配的 hosts 记录")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(OvoColors.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(filteredEntries) { entry in
                                HStack {
                                    Text(entry.address)
                                        .frame(width: 180, alignment: .leading)
                                    Text(entry.hostnames.joined(separator: "  "))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(entry.isManagedByOvo ? "OVO" : "系统")
                                        .foregroundStyle(entry.isManagedByOvo ? OvoColors.blue : OvoColors.tertiaryInk)
                                        .frame(width: 100, alignment: .trailing)
                                }
                                .font(.system(size: 12.5))
                                .foregroundStyle(OvoColors.secondaryInk)
                                .padding(.horizontal, 22)
                                .frame(height: 44)
                                .overlay(alignment: .bottom) {
                                    Rectangle()
                                        .fill(OvoColors.line.opacity(0.72))
                                        .frame(height: 1)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .glassCard(radius: 16)

            HStack(spacing: 9) {
                Image(systemName: model.hostsNeedSync ? "exclamationmark.triangle" : "lock.shield")
                Text(model.hostsNeedSync
                    ? "规则与 Hosts 尚未同步。"
                    : "OVO 只维护 # OVO BEGIN 与 # OVO END 之间的记录，不改动其他内容。")
            }
            .font(.system(size: 12))
            .foregroundStyle(model.hostsNeedSync ? OvoColors.orange : OvoColors.tertiaryInk)
        }
        .padding(.horizontal, 40)
        .padding(.top, 22)
        .padding(.bottom, 30)
    }
}
