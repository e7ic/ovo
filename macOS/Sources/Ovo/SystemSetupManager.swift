import AppKit
import Foundation
import OvoCore
import OvoLocalDNS
import UniformTypeIdentifiers

enum PortServiceStatus: String, Sendable {
    case enabled = "已启用"
    case notInstalled = "未安装"
    case unavailable = "不可用"
}

enum SystemSetupError: LocalizedError {
    case missingBundledPortService
    case missingPortServicePropertyList
    case authorizationCancelled
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingBundledPortService:
            "应用包内缺少 OVO 端口服务"
        case .missingPortServicePropertyList:
            "应用包内缺少端口服务配置"
        case .authorizationCancelled:
            "已取消管理员授权"
        case let .commandFailed(message):
            message
        }
    }
}

final class SystemSetupManager: @unchecked Sendable {
    private static let serviceLabel = "dev.ovo.port-service"
    private static let installedHelperPath = "/Library/PrivilegedHelperTools/dev.ovo.port-service"
    private static let installedPlistPath = "/Library/LaunchDaemons/dev.ovo.port-service.plist"
    struct ServiceFiles: Sendable {
        let executable: URL
        let propertyList: URL
    }

    private let serviceFiles: ServiceFiles?
    private let privilegedScriptRunner: (@Sendable (String, URL) throws -> Void)?
    private let certificateTrust: (@MainActor (Data) throws -> Void)?
    private let certificatePresence: (@Sendable (Data) throws -> Bool)?

    init(
        privilegedScriptRunner: (@Sendable (String, URL) throws -> Void)? = nil,
        certificateTrust: (@MainActor (Data) throws -> Void)? = nil,
        certificatePresence: (@Sendable (Data) throws -> Bool)? = nil,
        serviceFiles: ServiceFiles? = nil
    ) {
        self.serviceFiles = serviceFiles
        self.privilegedScriptRunner = privilegedScriptRunner
        self.certificateTrust = certificateTrust
        self.certificatePresence = certificatePresence
    }

    func portServiceStatus() -> PortServiceStatus {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["print", "system/\(Self.serviceLabel)"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return .notInstalled }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let description = String(data: data, encoding: .utf8) ?? ""
            return description.contains("state = running") ? .enabled : .unavailable
        } catch {
            return .unavailable
        }
    }

    /// An installed service from an older OVO still serves 80 and 443, but it
    /// cannot answer `.test` names.
    func isPortServiceCurrent() -> Bool {
        (TestDomainSetup.serviceVersion(inPropertyListAt: Self.installedPlistPath) ?? 0) >= TestDomainSetup.serviceVersion
    }

    func installPortService() throws {
        let staging = try makeStagingDirectory(prefix: "ovo-port-service")
        defer { try? FileManager.default.removeItem(at: staging) }
        let commands = try ["#!/bin/zsh", "set -euo pipefail"] + portServiceCommands(staging: staging)
        try runPrivileged(script: commands.joined(separator: "\n"), in: staging)
        try waitForPortService()
    }

    private func portServiceCommands(staging: URL) throws -> [String] {
        let files: ServiceFiles
        if let serviceFiles {
            files = serviceFiles
        } else {
            guard let directory = Bundle.main.executableURL?.deletingLastPathComponent() else {
                throw SystemSetupError.missingBundledPortService
            }
            files = ServiceFiles(
                executable: directory.appendingPathComponent("OvoPortService"),
                propertyList: Bundle.main.bundleURL
                    .appendingPathComponent("Contents/Library/LaunchDaemons/dev.ovo.port-service.plist")
            )
        }
        guard FileManager.default.isExecutableFile(atPath: files.executable.path) else {
            throw SystemSetupError.missingBundledPortService
        }
        guard FileManager.default.fileExists(atPath: files.propertyList.path) else {
            throw SystemSetupError.missingPortServicePropertyList
        }
        let stagedHelper = staging.appendingPathComponent("dev.ovo.port-service")
        let stagedPlist = staging.appendingPathComponent("dev.ovo.port-service.plist")
        try FileManager.default.copyItem(at: files.executable, to: stagedHelper)
        try FileManager.default.copyItem(at: files.propertyList, to: stagedPlist)
        return [
            "/bin/launchctl bootout system/\(Self.serviceLabel) >/dev/null 2>&1 || true",
            // bootout returns before the old service is gone; bootstrap would then fail.
            "for attempt in {1..50}; do /bin/launchctl print system/\(Self.serviceLabel) >/dev/null 2>&1 || break; /bin/sleep 0.1; done",
            "/usr/bin/install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools",
            "/usr/bin/install -o root -g wheel -m 755 \(shellQuote(stagedHelper.path)) \(Self.installedHelperPath)",
            "/usr/bin/install -o root -g wheel -m 644 \(shellQuote(stagedPlist.path)) \(Self.installedPlistPath)",
            "/bin/launchctl bootstrap system \(Self.installedPlistPath)",
            "/bin/launchctl enable system/\(Self.serviceLabel)",
            "/bin/launchctl kickstart -k system/\(Self.serviceLabel)",
        ]
    }

    private func waitForPortService() throws {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if portServiceStatus() == .enabled { return }
            Thread.sleep(forTimeInterval: 0.15)
        }
        throw SystemSetupError.commandFailed("端口服务启动失败，80 或 443 可能已被其他应用占用")
    }

    private func testResolverCommands(staging: URL) throws -> [String] {
        let path = TestDomainSetup.resolverPath
        let staged = staging.appendingPathComponent("resolver-test")
        try TestDomainSetup.resolverContents.write(to: staged, atomically: true, encoding: .utf8)
        return [
            // Checked again as root: another tool may have claimed .test meanwhile.
            "if [[ -e \(path) ]] && ! /usr/bin/grep -qxF \(shellQuote(TestDomainSetup.marker)) \(path); then print -u2 '.test 域名已由其他工具管理，OVO 没有改动它。请刷新后重试。'; exit 1; fi",
            "/usr/bin/install -d -o root -g wheel -m 755 /etc/resolver",
            "/usr/bin/install -o root -g wheel -m 644 \(shellQuote(staged.path)) \(path)",
        ] + Self.flushDNSCommands
    }

    private static let flushDNSCommands = [
        "/usr/bin/dscacheutil -flushcache",
        "/usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true",
    ]

    @MainActor
    func applyConfiguration(
        rules: [GatewayRule],
        certificateURL: URL?,
        installPortService: Bool,
        synchronizeHosts: Bool,
        installTestResolver: Bool = false,
        testDomainsCovered: Bool = false
    ) async throws {
        // Finish certificate import and interactive trust before changing Hosts
        // or the helper. Cancelling either authorization stops those later steps.
        if let certificateURL {
            try await trustRootCertificate(at: certificateURL)
        }
        guard installPortService || synchronizeHosts || installTestResolver else { return }
        try await Task.detached {
            try self.applySystemConfiguration(
                rules: rules, installPortService: installPortService,
                synchronizeHosts: synchronizeHosts, installTestResolver: installTestResolver,
                testDomainsCovered: testDomainsCovered
            )
        }.value
    }

    private func applySystemConfiguration(
        rules: [GatewayRule],
        installPortService: Bool,
        synchronizeHosts: Bool,
        installTestResolver: Bool,
        testDomainsCovered: Bool
    ) throws {
        let staging = try makeStagingDirectory(prefix: "ovo-setup")
        defer { try? FileManager.default.removeItem(at: staging) }
        var commands = ["#!/bin/zsh", "set -euo pipefail"]

        // The resolver check comes first so that a conflict changes nothing.
        if installTestResolver { commands += try testResolverCommands(staging: staging) }
        if installPortService { commands += try portServiceCommands(staging: staging) }

        if synchronizeHosts {
            let current = try String(contentsOfFile: "/etc/hosts", encoding: .utf8)
            let replacement = HostsFileReader.replacingManagedBlock(
                in: current, rules: rules, testDomainsCovered: testDomainsCovered
            )
            let originalURL = staging.appendingPathComponent("hosts-original")
            try current.write(to: originalURL, atomically: true, encoding: .utf8)
            let hostsURL = staging.appendingPathComponent("hosts")
            try replacement.write(to: hostsURL, atomically: true, encoding: .utf8)
            commands.append(contentsOf: [
                hostsUnchangedGuard(originalURL),
                "/usr/bin/install -o root -g wheel -m 644 \(shellQuote(hostsURL.path)) /etc/hosts",
                "/usr/bin/dscacheutil -flushcache",
            ])
        }

        guard commands.count > 2 else { return }
        try runPrivileged(script: commands.joined(separator: "\n"), in: staging)
        if installPortService { try waitForPortService() }
    }

    func uninstallPortService() throws {
        let staging = try makeStagingDirectory(prefix: "ovo-port-remove")
        defer { try? FileManager.default.removeItem(at: staging) }
        let script = """
        #!/bin/zsh
        set -euo pipefail
        /bin/launchctl bootout system/\(Self.serviceLabel) >/dev/null 2>&1 || true
        /bin/rm -f \(Self.installedHelperPath)
        /bin/rm -f \(Self.installedPlistPath)
        # Without the service nobody answers .test, so the setting goes with it.
        if /usr/bin/grep -qxF \(shellQuote(TestDomainSetup.marker)) \(TestDomainSetup.resolverPath) 2>/dev/null; then
            /bin/rm -f \(TestDomainSetup.resolverPath)
        fi
        \(Self.flushDNSCommands.joined(separator: "\n"))
        """
        try runPrivileged(script: script, in: staging)
    }

    func synchronizeHosts(rules: [GatewayRule], testDomainsCovered: Bool = false) throws {
        let current = try String(contentsOfFile: "/etc/hosts", encoding: .utf8)
        let replacement = HostsFileReader.replacingManagedBlock(
                in: current, rules: rules, testDomainsCovered: testDomainsCovered
            )
        let staging = try makeStagingDirectory(prefix: "ovo-hosts")
        defer { try? FileManager.default.removeItem(at: staging) }

        let hostsURL = staging.appendingPathComponent("hosts")
        let originalURL = staging.appendingPathComponent("hosts-original")
        try current.write(to: originalURL, atomically: true, encoding: .utf8)
        try replacement.write(to: hostsURL, atomically: true, encoding: .utf8)
        let script = """
        #!/bin/zsh
        set -euo pipefail
        \(hostsUnchangedGuard(originalURL))
        /usr/bin/install -o root -g wheel -m 644 \(shellQuote(hostsURL.path)) /etc/hosts
        /usr/bin/dscacheutil -flushcache
        """
        try runPrivileged(script: script, in: staging)
    }

    private func hostsUnchangedGuard(_ original: URL) -> String {
        "/usr/bin/cmp -s \(shellQuote(original.path)) /etc/hosts || { print -u2 'Hosts 已被其他程序修改，请刷新后重试。'; exit 1; }"
    }

    @MainActor
    func trustRootCertificate(at certificateURL: URL) async throws {
        do {
            // Use one validated snapshot for privileged import and GUI trust, even
            // if the source file changes while the authorization dialog is open.
            let certificateData = try RootCertificateTrust.certificateData(at: certificateURL)
            try await Task.detached {
                try self.importRootCertificate(certificateData: certificateData)
            }.value
            if let certificateTrust {
                try certificateTrust(certificateData)
            } else {
                NSApp.activate(ignoringOtherApps: true)
                try await RootCertificateTrust.install(certificateData: certificateData)
            }
        } catch RootCertificateTrustError.cancelled {
            throw SystemSetupError.authorizationCancelled
        }
    }

    private func systemKeychainContains(_ certificateData: Data) throws -> Bool {
        if let certificatePresence {
            return try certificatePresence(certificateData)
        }
        return try RootCertificateTrust.containsInSystemKeychain(certificateData: certificateData)
    }

    private func importRootCertificate(certificateData: Data) throws {
        guard try !systemKeychainContains(certificateData) else { return }
        let staging = try makeStagingDirectory(prefix: "ovo-ca-import")
        defer { try? FileManager.default.removeItem(at: staging) }
        let stagedCertificate = staging.appendingPathComponent("root.der")
        try certificateData.write(to: stagedCertificate, options: .atomic)
        let script = """
        #!/bin/zsh
        set -euo pipefail
        /usr/bin/security add-certificates -k /Library/Keychains/System.keychain \(shellQuote(stagedCertificate.path))
        """
        do {
            // Import requires filesystem write privilege. It grants no trust;
            // trust is requested separately in the interactive application.
            try runPrivileged(script: script, in: staging)
        } catch SystemSetupError.authorizationCancelled {
            throw SystemSetupError.authorizationCancelled
        } catch {
            // Another importer may have added the exact certificate meanwhile.
            // A matching name or an ignored command error is not enough.
            guard (try? systemKeychainContains(certificateData)) == true else {
                throw SystemSetupError.commandFailed("导入本机根证书失败：\(error.localizedDescription)")
            }
            return
        }
        guard try systemKeychainContains(certificateData) else {
            throw SystemSetupError.commandFailed("本机根证书未成功导入，请重新授权后再试。")
        }
    }

    func removeRootCertificate() throws {
        let staging = try makeStagingDirectory(prefix: "ovo-ca-remove")
        defer { try? FileManager.default.removeItem(at: staging) }
        let script = """
        #!/bin/zsh
        set -euo pipefail
        /usr/bin/security delete-certificate -c "OVO Root CA" /Library/Keychains/System.keychain
        """
        try runPrivileged(script: script, in: staging)
    }

    @MainActor
    func exportRootCertificate(from source: URL) throws {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "OVO-Root-CA.crt"
        panel.allowedContentTypes = [UTType(filenameExtension: "crt") ?? .data]
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
    }

    private func makeStagingDirectory(prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return url
    }

    private func runPrivileged(script: String, in directory: URL) throws {
        if let privilegedScriptRunner {
            try privilegedScriptRunner(script, directory)
            return
        }
        let scriptURL = directory.appendingPathComponent("apply.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: scriptURL.path
        )

        let appleScript = """
        on run argv
            do shell script "/bin/zsh " & quoted form of (item 1 of argv) with administrator privileges
        end run
        """
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", appleScript, "--", scriptURL.path]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if message.localizedCaseInsensitiveContains("User canceled")
                || message.contains("-128")
            {
                throw SystemSetupError.authorizationCancelled
            }
            throw SystemSetupError.commandFailed(
                message.isEmpty ? "系统配置失败" : message
            )
        }
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
