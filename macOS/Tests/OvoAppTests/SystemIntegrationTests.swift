import Foundation
import OvoCore
import OvoLocalDNS
import Testing
@testable import Ovo

/// Installs the real port service and `.test` setting with administrator rights.
/// It runs only when asked to, on a disposable machine, and never touches
/// certificate trust. See `.github/workflows/macos.yml`.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["OVO_SYSTEM_INTEGRATION"] == "1"))
@MainActor
struct SystemIntegrationTests {
    private static let installedPlist = "/Library/LaunchDaemons/dev.ovo.port-service.plist"

    @Test(.timeLimit(.minutes(3)))
    func oneAuthorizationCoversEveryTestDomain() async throws {
        let environment = ProcessInfo.processInfo.environment
        let executable = URL(fileURLWithPath: try #require(environment["OVO_SERVICE_EXECUTABLE"]))
        let bundledPlist = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/dev.ovo.port-service.plist")
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("ovo-integration-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let certificates = LocalCertificateManager(rootDirectory: work, keychainService: "dev.ovo.tests.\(UUID())")
        defer {
            try? certificates.deleteLocalMaterial()
            try? FileManager.default.removeItem(at: work)
        }
        try #require(!FileManager.default.fileExists(atPath: Self.installedPlist), "Refusing to replace a real installation")
        try #require(TestDomainSetup.state() == .missing)
        let hostsBefore = try String(contentsOfFile: "/etc/hosts", encoding: .utf8)

        func manager(_ plist: URL) -> SystemSetupManager {
            SystemSetupManager(
                privilegedScriptRunner: { script, directory in
                    let file = directory.appendingPathComponent("apply.sh")
                    try script.write(to: file, atomically: true, encoding: .utf8)
                    let result = try run("/usr/bin/sudo", ["-n", "/bin/zsh", file.path])
                    guard result.status == 0 else { throw SystemSetupError.commandFailed(result.output) }
                },
                serviceFiles: .init(executable: executable, propertyList: plist)
            )
        }

        // An older installation without a version keeps running and is recognized.
        var list = try #require(try PropertyListSerialization.propertyList(
            from: Data(contentsOf: bundledPlist), format: nil) as? [String: Any])
        list["EnvironmentVariables"] = nil
        let oldPlist = work.appendingPathComponent("old.plist")
        try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0).write(to: oldPlist)
        let setup = manager(bundledPlist)
        try manager(oldPlist).installPortService()
        #expect(setup.portServiceStatus() == .enabled)
        #expect(!setup.isPortServiceCurrent())

        // Another tool's setting stops the setup and stays as it was.
        let foreign = "nameserver 127.0.0.1\nport 1\n"
        _ = try run("/usr/bin/sudo", ["-n", "/bin/mkdir", "-p", "/etc/resolver"])
        _ = try run("/usr/bin/sudo", ["-n", "/bin/zsh", "-c", "print -n '\(foreign)' > \(TestDomainSetup.resolverPath)"])
        await #expect(throws: (any Error).self) {
            try await setup.applyConfiguration(rules: [], certificateURL: nil, installPortService: true,
                                               synchronizeHosts: false, installTestResolver: true)
        }
        #expect(try String(contentsOfFile: TestDomainSetup.resolverPath, encoding: .utf8) == foreign)
        #expect(!setup.isPortServiceCurrent())
        _ = try run("/usr/bin/sudo", ["-n", "/bin/rm", TestDomainSetup.resolverPath])

        // The one authorization: upgrade the service and add the setting.
        try await setup.applyConfiguration(rules: [], certificateURL: nil, installPortService: true,
                                           synchronizeHosts: false, installTestResolver: true)
        #expect(setup.portServiceStatus() == .enabled)
        #expect(setup.isPortServiceCurrent())
        #expect(TestDomainSetup.state() == .installed)
        #expect(await TestDomainSetup.isWorking(attempts: 10))

        // Names nobody configured in the system reach the gateway through 80 and 443.
        try certificates.createRootIfNeeded()
        let gateway = HTTPGateway(ruleLookup: { host, scheme in
            GatewayRule(domain: host, targetPort: 1, scheme: scheme, isEnabled: false)
        }, recordSink: { _ in })
        defer { gateway.stop() }
        var domains = ["first.test"]
        try await gateway.start(
            httpPort: AppModel.internalHTTPPort, httpsPort: AppModel.internalHTTPSPort,
            tlsIdentity: try certificates.makeServerIdentity(domains: domains)
        )
        let root = certificates.rootCertificateURL.path
        #expect(try await fetch("http://plain.test/", root: root).output.contains("plain.test 已暂停"))
        #expect(try await fetch("https://first.test/", root: root).output.contains("first.test 已暂停"))

        // Requests keep succeeding while five more sites are added.
        let requests = Task.detached {
            var failures: [String] = []
            for _ in 0..<60 {
                let result = try run("/usr/bin/curl", ["-sS", "--max-time", "5", "--cacert", root, "https://first.test/"])
                if result.status != 0 { failures.append(result.output) }
            }
            return failures
        }
        for index in 1...5 {
            domains.append("site-\(index).test")
            let identity = try certificates.makeServerIdentity(domains: domains)
            try await gateway.updateHTTPS(port: AppModel.internalHTTPSPort, tlsIdentity: identity)
            #expect(try await fetch("https://site-\(index).test/", root: root).output.contains("site-\(index).test 已暂停"))
        }
        #expect(try await requests.value == [])

        // With OVO closed the browser gets an error instead of waiting forever.
        gateway.stop()
        let started = Date()
        #expect(try await fetch("https://first.test/", root: root).status != 0)
        #expect(Date().timeIntervalSince(started) < 4)

        #expect(try String(contentsOfFile: "/etc/hosts", encoding: .utf8) == hostsBefore)
        try setup.uninstallPortService()
        #expect(setup.portServiceStatus() == .notInstalled)
        #expect(TestDomainSetup.state() == .missing)
        #expect(!(await TestDomainSetup.isWorking()))
        #expect(!FileManager.default.fileExists(atPath: Self.installedPlist))
    }

    private func fetch(_ url: String, root: String) async throws -> (status: Int32, output: String) {
        try await Task.detached { try run("/usr/bin/curl", ["-sS", "--max-time", "10", "--cacert", root, url]) }.value
    }
}

private func run(_ path: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}
