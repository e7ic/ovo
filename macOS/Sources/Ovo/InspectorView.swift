import OvoCore
import SwiftUI

private enum RequestDetailTab: String, CaseIterable, Identifiable {
    case headers = "Headers"
    case query = "Query"
    case body = "Body"
    case raw = "Raw"
    var id: String { rawValue }
}

private enum ResponseDetailTab: String, CaseIterable, Identifiable {
    case headers = "Headers"
    case body = "Body"
    case raw = "Raw"
    case preview = "Preview"
    var id: String { rawValue }
}

struct InspectorView: View {
    @ObservedObject var model: AppModel
    let record: TrafficRecord?

    var body: some View {
        VStack(spacing: 0) {
            inspectorHeader
                .padding(.horizontal, 22)
                .frame(height: 62)

            Divider().overlay(OvoColors.line)

            if let record {
                metadata(record)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)

                HStack(spacing: 10) {
                    RequestDetailCard(request: record.request)
                    ResponseDetailCard(response: record.response)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(OvoColors.softBlue)
                    Text("选择一条流量查看请求与响应")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(OvoColors.secondaryInk)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var inspectorHeader: some View {
        HStack(spacing: 14) {
            Text("请求与响应")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(OvoColors.ink)

            if let record {
                Text(record.request.method)
                    .foregroundStyle(OvoFormatters.methodColor(record.request.method))
                Text(record.request.path)
                Text("·")
                Text(record.statusCode.map(String.init) ?? "—")
                    .foregroundStyle(OvoFormatters.statusColor(record.statusCode))
                Text("· \(record.durationMilliseconds) ms · \(OvoFormatters.bytes(record.downloadedByteCount))")
            }

            Spacer()

            ToolbarIconButton(title: "复制", systemImage: "doc.on.doc") {
                model.copySelectedURL()
            }
            ToolbarIconButton(title: "保存记录", systemImage: "doc.badge.arrow.up") {
                model.saveSession()
            }
            Button {
                model.selectedRecordID = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.5), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(OvoColors.secondaryInk)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(OvoColors.secondaryInk)
    }

    private func metadata(_ record: TrafficRecord) -> some View {
        HStack(spacing: 0) {
            MetadataCell(title: "协议", value: record.request.version)
            MetadataCell(title: "目标地址", value: "\(record.host):\(record.scheme.defaultPort)")
            MetadataCell(title: "匹配规则", value: record.matchedRuleID == nil ? "未命中" : "默认直连")
            MetadataCell(title: "上行", value: OvoFormatters.bytes(record.uploadedByteCount))
            MetadataCell(title: "下行", value: OvoFormatters.bytes(record.downloadedByteCount))
            MetadataCell(title: "总耗时", value: "\(record.durationMilliseconds) ms")
        }
        .frame(height: 58)
        .background(Color.white.opacity(0.34), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(OvoColors.line, lineWidth: 0.7))
    }
}

private struct MetadataCell: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(OvoColors.tertiaryInk)
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(OvoColors.secondaryInk)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .overlay(alignment: .trailing) {
            Divider().overlay(OvoColors.line)
        }
    }
}

private struct RequestDetailCard: View {
    let request: HTTPRequestSnapshot
    @State private var selectedTab: RequestDetailTab = .headers

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("请求")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(OvoColors.ink)
                    Text("\(request.method) \(request.path) \(request.version)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(OvoColors.blue)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11))
                    .foregroundStyle(OvoColors.secondaryInk)
            }
            .padding(12)

            DetailTabBar(selection: $selectedTab)

            Group {
                switch selectedTab {
                case .headers:
                    RequestOverviewView(request: request)
                case .query:
                    QueryItemsView(items: request.queryItems)
                case .body:
                    BodyTextView(messageBody: request.body, emptyText: "无请求体")
                case .raw:
                    MonospacedTextView(text: request.rawHead)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(OvoColors.line, lineWidth: 0.7))
    }
}

private struct RequestOverviewView: View {
    let request: HTTPRequestSnapshot

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(request.headers) { header in
                    InspectorFieldRow(
                        name: header.name,
                        value: header.value,
                        isSensitive: header.isSensitive
                    )
                }

                DetailSectionDivider(title: "查询参数")

                if request.queryItems.isEmpty {
                    DetailEmptyRow(text: "无查询参数")
                } else {
                    ForEach(request.queryItems) { item in
                        InspectorFieldRow(name: item.name, value: item.value)
                    }
                }

                DetailSectionDivider(title: "请求体")

                if request.body.text.isEmpty {
                    DetailEmptyRow(text: "无请求体")
                } else {
                    Text(request.body.text)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(OvoColors.secondaryInk)
                        .textSelection(.enabled)
                        .padding(12)
                }
            }
        }
    }
}

private struct DetailSectionDivider: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Divider().overlay(OvoColors.line)
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(OvoColors.secondaryInk)
                .padding(.horizontal, 12)
        }
        .padding(.top, 3)
        .padding(.bottom, 4)
    }
}

private struct DetailEmptyRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(OvoColors.tertiaryInk)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
    }
}

private struct InspectorFieldRow: View {
    let name: String
    let value: String
    var isSensitive = false
    @AppStorage("showSensitiveValues") private var showSensitiveValues = false

    private var displayedValue: String {
        isSensitive && !showSensitiveValues ? "••••••••••••" : value
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(name)
                .frame(width: 92, alignment: .leading)
                .foregroundStyle(OvoColors.secondaryInk)
            Text(displayedValue)
                .foregroundStyle(OvoColors.secondaryInk)
                .lineLimit(3)
            if isSensitive, !showSensitiveValues {
                Text("已脱敏")
                    .font(.system(size: 9, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(OvoColors.line.opacity(0.5), in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10.5))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

private struct ResponseDetailCard: View {
    let response: HTTPResponseSnapshot?
    @State private var selectedTab: ResponseDetailTab = .headers

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("响应")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(OvoColors.ink)
                Spacer()
                if let response {
                    Text("\(response.statusCode) \(response.reasonPhrase)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(OvoFormatters.statusColor(response.statusCode))
                }
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11))
                    .foregroundStyle(OvoColors.secondaryInk)
            }
            .padding(12)

            DetailTabBar(selection: $selectedTab)

            if let response {
                Group {
                    switch selectedTab {
                    case .headers:
                        VStack(spacing: 0) {
                            HeaderFieldsView(headers: response.headers)
                                .frame(maxHeight: 170)
                            Divider().overlay(OvoColors.line)
                            BodyTextView(messageBody: response.body, emptyText: "无响应体")
                        }
                    case .body, .preview:
                        BodyTextView(messageBody: response.body, emptyText: "无响应体")
                    case .raw:
                        MonospacedTextView(text: response.rawHead + response.body.text)
                    }
                }
            } else {
                Text("等待响应")
                    .font(.system(size: 12))
                    .foregroundStyle(OvoColors.tertiaryInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(OvoColors.line, lineWidth: 0.7))
    }
}

private struct DetailTabBar<T: RawRepresentable & CaseIterable & Hashable & Identifiable>: View where T.RawValue == String, T.AllCases: RandomAccessCollection {
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 20) {
            ForEach(Array(T.allCases)) { tab in
                Button {
                    selection = tab
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 10.5, weight: selection == tab ? .medium : .regular))
                        .foregroundStyle(selection == tab ? OvoColors.blue : OvoColors.secondaryInk)
                        .frame(minWidth: 48)
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(selection == tab ? OvoColors.blue : Color.clear)
                                .frame(height: 1.5)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(OvoColors.line)
                .frame(height: 1)
        }
    }
}

private struct HeaderFieldsView: View {
    let headers: [HTTPHeaderField]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(headers) { header in
                    InspectorFieldRow(
                        name: header.name,
                        value: header.value,
                        isSensitive: header.isSensitive
                    )
                }
            }
        }
    }
}

private struct QueryItemsView: View {
    let items: [QueryItem]

    var body: some View {
        if items.isEmpty {
            Text("无查询参数")
                .font(.system(size: 11))
                .foregroundStyle(OvoColors.tertiaryInk)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HeaderFieldsView(headers: items.map { HTTPHeaderField(name: $0.name, value: $0.value) })
        }
    }
}

private struct BodyTextView: View {
    let messageBody: MessageBody
    let emptyText: String

    var bodyView: some View {
        MonospacedTextView(text: messageBody.text)
    }

    var body: some View {
        if messageBody.text.isEmpty {
            Text(emptyText)
                .font(.system(size: 11))
                .foregroundStyle(OvoColors.tertiaryInk)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            bodyView
        }
    }
}

private struct MonospacedTextView: View {
    let text: String

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(text)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(OvoColors.secondaryInk)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(12)
        }
    }
}
