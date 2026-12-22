import OvoCore
import SwiftUI

struct TrafficWorkspaceView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HSplitView {
            trafficPane
                .frame(minWidth: 560, idealWidth: 700)

            InspectorView(model: model, record: model.selectedRecord)
                .frame(minWidth: 500, idealWidth: 660)
        }
        .glassCard(radius: 18)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var trafficPane: some View {
        VStack(spacing: 0) {
            trafficToolbar
                .padding(.horizontal, 24)
                .frame(height: 62)

            Divider().overlay(OvoColors.line)

            filterBar
                .padding(.horizontal, 24)
                .frame(height: 56)

            TrafficList(model: model)
                .padding(.horizontal, 24)

            HStack(spacing: 8) {
                StatusDot(color: model.session.isSaved ? OvoColors.green : OvoColors.blue, size: 7)
                Text(model.session.isSaved ? "已保存 · 退出应用后保留" : "未保存 · 退出应用后清除")
                    .font(.system(size: 12))
                    .foregroundStyle(OvoColors.tertiaryInk)
                Spacer()
            }
            .padding(.horizontal, 24)
            .frame(height: 42)
        }
    }

    private var trafficToolbar: some View {
        HStack(spacing: 16) {
            Text("实时流量")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(OvoColors.ink)

            HStack(spacing: 7) {
                StatusDot(color: model.isCapturePaused ? OvoColors.orange : OvoColors.blue, size: 7)
                Text(model.isCapturePaused ? "已暂停" : "监听中")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.isCapturePaused ? OvoColors.orange : OvoColors.blue)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.48), in: Capsule())

            Divider()
                .frame(height: 22)

            Menu {
                Button("新建临时会话") { model.clearTraffic() }
                Divider()
                if model.savedSessions.isEmpty {
                    Text("暂无已保存会话")
                } else {
                    ForEach(model.savedSessions) { savedSession in
                        Menu(savedSession.name) {
                            Button("打开") { model.loadSession(savedSession) }
                            Button("删除", role: .destructive) {
                                model.deleteSavedSession(savedSession)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "clock")
                        .font(.system(size: 12))
                    Text(model.session.isSaved ? model.session.name : "临时会话")
                        .font(.system(size: 12))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .medium))
                }
                .foregroundStyle(OvoColors.tertiaryInk)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            ToolbarIconButton(
                title: model.isCapturePaused ? "继续" : "暂停",
                systemImage: model.isCapturePaused ? "play.fill" : "pause.fill"
            ) {
                model.toggleCapturePause()
            }

            ToolbarIconButton(title: "清空", systemImage: "trash") {
                model.clearTraffic()
            }

            Button {
                model.saveSession()
            } label: {
                Label("保存会话", systemImage: "square.and.arrow.down")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.48), in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .foregroundStyle(OvoColors.secondaryInk)
        }
    }

    private var filterBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(OvoColors.tertiaryInk)
                TextField("搜索域名或路径", text: $model.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(Color.white.opacity(0.48), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(OvoColors.line, lineWidth: 0.7))

            Picker("方法", selection: $model.methodFilter) {
                ForEach(MethodFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 124)

            Picker("状态", selection: $model.statusFilter) {
                ForEach(StatusFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 124)
        }
    }
}

private struct TrafficList: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TrafficHeaderRow()
                .frame(height: 38)

            Divider().overlay(OvoColors.line)

            if model.filteredRecords.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(OvoColors.softBlue)
                    Text("暂无匹配流量")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(OvoColors.secondaryInk)
                    Text("启动代理并访问已配置域名后，记录会显示在这里")
                        .font(.system(size: 11))
                        .foregroundStyle(OvoColors.tertiaryInk)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.filteredRecords) { record in
                            Button {
                                model.selectedRecordID = record.id
                            } label: {
                                TrafficRow(
                                    record: record,
                                    isSelected: model.selectedRecordID == record.id
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(record.request.method) \(record.host)\(record.request.path)")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.never)
            }
        }
        .background(Color.white.opacity(0.26), in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(OvoColors.line, lineWidth: 0.7))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

private struct TrafficHeaderRow: View {
    var body: some View {
        TrafficColumns(
            time: Text("时间"),
            method: Text("方法"),
            host: Text("域名"),
            path: Text("路径"),
            status: Text("状态"),
            duration: Text("耗时"),
            size: Text("大小")
        )
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(OvoColors.secondaryInk)
        .padding(.horizontal, 14)
    }
}

private struct TrafficRow: View {
    let record: TrafficRecord
    let isSelected: Bool

    var body: some View {
        TrafficColumns(
            time: Text(OvoFormatters.time.string(from: record.startedAt)),
            method: Text(record.request.method)
                .foregroundStyle(OvoFormatters.methodColor(record.request.method)),
            host: Text(record.host),
            path: Text(record.request.path),
            status: Text(record.statusCode.map(String.init) ?? "—")
                .foregroundStyle(OvoFormatters.statusColor(record.statusCode)),
            duration: Text("\(record.durationMilliseconds) ms"),
            size: Text(OvoFormatters.bytes(record.downloadedByteCount))
        )
        .font(.system(size: 11.5, weight: .regular))
        .foregroundStyle(OvoColors.secondaryInk)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(isSelected ? OvoColors.blue.opacity(0.10) : Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(OvoColors.line.opacity(0.7))
                .frame(height: 1)
        }
    }
}

private struct TrafficColumns<Time: View, Method: View, Host: View, Path: View, Status: View, Duration: View, Size: View>: View {
    let time: Time
    let method: Method
    let host: Host
    let path: Path
    let status: Status
    let duration: Duration
    let size: Size

    var body: some View {
        HStack(spacing: 8) {
            time.frame(width: 72, alignment: .leading)
            method.frame(width: 76, alignment: .leading)
            host.frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)
            path.frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)
            status.frame(width: 58, alignment: .leading)
            duration.frame(width: 64, alignment: .leading)
            size.frame(width: 72, alignment: .trailing)
        }
    }
}
