import Foundation
import OvoCore
import ServiceManagement

/// What was last seen behind a site.
enum SiteConnection: Equatable {
    case running(port: UInt16)
    case waiting
    case choosePort([UInt16])
}

enum SiteStatus: Equatable {
    /// The port accepts connections. That says nothing about the application itself.
    case running(port: UInt16)
    case waiting
    case choosePort([UInt16])
    case paused
    case unavailable
    case needsSetup
    case checking

    var text: String {
        switch self {
        case let .running(port): "正常 · :\(port)"
        case .waiting: "等待服务启动"
        case .choosePort: "需要选一个端口"
        case .paused: "已暂停"
        case .unavailable: "暂时打不开"
        case .needsSetup: "待设置"
        case .checking: "正在查看…"
        }
    }

    var isRunning: Bool { if case .running = self { true } else { false } }
}

extension AppModel {
    /// The one sentence at the top of the panel.
    var summaryText: String {
        if isLoadingSites { return "正在读取地址…" }
        if rules.isEmpty { return "先挑一个项目，给它一个地址" }
        if isSystemSetupWorking || gatewayState == .starting { return "正在应用设置…" }
        if !isSystemReady { return "有一件事需要你处理" }
        if case .failed = gatewayState { return "有一件事需要你处理" }
        if !isGatewayRunning { return "已全部暂停" }
        let running = rules.filter { status(of: $0).isRunning }.count
        return running > 0 ? "\(running) 个地址正常使用中" : "地址已就绪，等你的服务启动"
    }
}

enum LoginItem {
    static var isAvailable: Bool {
        if #available(macOS 13.0, *) { true } else { false }
    }

    static var isEnabled: Bool {
        guard #available(macOS 13.0, *) else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    static var needsApproval: Bool {
        guard #available(macOS 13.0, *) else { return false }
        return SMAppService.mainApp.status == .requiresApproval
    }

    static func setEnabled(_ enabled: Bool) throws {
        guard #available(macOS 13.0, *) else { return }
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

/// Made-up projects for the labeled preview. Previews never look at real processes.
enum PreviewProjects {
    static func folder(_ name: String) -> String { NSHomeDirectory() + "/code/" + name }

    static var services: [DiscoveredService] {
        [
            DiscoveredService(processName: "node", projectPath: folder("docs"), port: 4_321),
            DiscoveredService(processName: "node", projectPath: folder("shop-admin"), port: 3_000),
            DiscoveredService(processName: "node", projectPath: folder("studio"), port: 5_173),
        ]
    }
}
