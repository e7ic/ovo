import AppKit
import Foundation
import OvoCore
import SwiftUI
import Testing
@testable import Ovo

private final class FakeServices: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [DiscoveredService]

    init(_ values: [DiscoveredService]) { self.values = values }
    func set(_ new: [DiscoveredService]) { lock.withLock { values = new } }
    func scan() -> [DiscoveredService] { lock.withLock { values } }
}

private func service(_ name: String, _ port: UInt16) -> DiscoveredService {
    DiscoveredService(processName: "node", projectPath: PreviewProjects.folder(name), port: port)
}

@MainActor
private func loadedModel(_ environment: [String: String] = [:], services: FakeServices? = nil) async throws -> AppModel {
    var scan: (@Sendable () -> [DiscoveredService])?
    if let services { scan = { services.scan() } }
    let model = AppModel(environment: environment.merging(["OVO_PREVIEW": "1"]) { $1 }, scan: scan)
    for _ in 0..<200 where model.isLoadingSites { try await Task.sleep(nanoseconds: 5_000_000) }
    try #require(!model.isLoadingSites)
    try await Task.sleep(nanoseconds: 50_000_000)
    await model.refreshServices(maximumAge: 0)
    return model
}

@Suite @MainActor
struct ProjectSiteTests {
    @Test
    func aDiscoveredProjectBecomesAWorkingSiteAndKeepsItsAddressWhenThePortChanges() async throws {
        let fake = FakeServices([service("shop-admin", 3_000)])
        let model = try await loadedModel(services: fake)
        let found = try #require(model.discoveredServices.first)
        #expect(await model.addSite(for: found))
        #expect(model.discoveredServices.isEmpty)
        let id = try #require(model.lastSavedSiteID)
        let draft = SiteDraft(rule: try #require(model.rules.first { $0.id == id }))
        func rule() throws -> GatewayRule { try #require(model.rules.first { $0.id == id }) }
        #expect(try rule().domain == "shop-admin.test" && rule().scheme == .https)
        #expect(model.status(of: try rule()) == .running(port: 3_000))

        fake.set([service("shop-admin", 3_001)])
        await model.refreshServices(maximumAge: 0)
        #expect(try rule().targetPort == 3_001 && rule().domain == "shop-admin.test")
        #expect(model.followMessage?.contains(":3001") == true)

        // The user did not edit anything, so nothing may look unsaved.
        #expect(SiteDraft(rule: try rule()) == draft)

        // Another project on the old port is not this site.
        fake.set([service("other", 3_001)])
        await model.refreshServices(maximumAge: 0)
        #expect(model.status(of: try rule()) == .waiting)
        #expect(model.discoveredServices.map(\.port) == [3_001])
    }

    @Test
    func anUnclearPortIsAskedOnceAndRemembered() async throws {
        let fake = FakeServices([])
        let model = try await loadedModel(services: fake)
        let studio = try #require(model.rules.first { $0.domain == "studio.test" })
        #expect(model.status(of: studio) == .waiting)

        fake.set([service("studio", 6_000), service("studio", 6_001)])
        await model.refreshServices(maximumAge: 0)
        #expect(model.status(of: studio) == .choosePort([6_000, 6_001]))
        #expect(await model.choosePort(6_001, id: studio.id))
        let chosen = try #require(model.rules.first { $0.id == studio.id })
        #expect(model.status(of: chosen) == .running(port: 6_001) && chosen.siblingPorts == [6_000])

        fake.set([service("studio", 6_000)])
        await model.refreshServices(maximumAge: 0)
        #expect(model.status(of: chosen) == .waiting)
        #expect(model.candidatePorts(for: chosen) == [6_000])
    }

    @Test
    func switchingBetweenProjectAndFixedPortKeepsTheAddress() async throws {
        let model = try await loadedModel()
        let studio = try #require(model.rules.first { $0.domain == "studio.test" })
        #expect(await model.saveSite(existingID: studio.id, displayName: "Studio", domain: "studio.test", upstreamURL: "5173"))
        let fixed = try #require(model.rules.first { $0.id == studio.id })
        #expect(fixed.projectPath == nil && fixed.targetHost == "localhost" && fixed.isFavorite)
        #expect(model.status(of: fixed) == .running(port: 5_173))
        let project = try #require(model.project(for: fixed))
        #expect(await model.saveSite(existingID: studio.id, displayName: "Studio", domain: "studio.test", upstreamURL: "", projectPath: project))
        #expect(model.rules.first { $0.id == studio.id }?.projectPath == project)
    }

    @Test
    func ignoringAndDeletingCanBeUndone() async throws {
        let model = try await loadedModel()
        let found = try #require(model.discoveredServices.first)
        model.setIgnored(true, project: found.ignoreKey)
        #expect(model.discoveredServices.isEmpty)
        model.setIgnored(false, project: found.ignoreKey)
        #expect(model.discoveredServices == [found])

        let before = model.rules
        #expect(await model.deleteSite(id: before[1].id))
        #expect(await model.restoreSite(before[1], at: 1))
        #expect(model.rules == before)
    }

    @Test
    func oneStatusExplainsWhatIsInTheWay() async throws {
        let conflict = try await loadedModel(["OVO_PREVIEW_CONFLICT": "1"])
        #expect(conflict.rules.allSatisfy { conflict.status(of: $0) == .unavailable })
        #expect(conflict.summaryText == "有一件事需要你处理")
        await conflict.recheckEntry()
        #expect(conflict.rules.contains { conflict.status(of: $0).isRunning })

        let first = try await loadedModel(["OVO_PREVIEW_FIRST_RUN": "1"])
        #expect(first.rules.isEmpty && !first.discoveredServices.isEmpty)
        #expect(await first.addSite(for: try #require(first.discoveredServices.first)))
        let added = try #require(first.rules.first)
        #expect(first.status(of: added) == .needsSetup)
        first.completeSystemSetup()
        #expect(first.status(of: added).isRunning)
        first.toggleGateway()
        #expect(first.status(of: added) == .paused)
    }
}

/// Draws the preview to image files, so changes to the panel can be looked at.
/// Runs only when `OVO_SNAPSHOT_DIR` names a folder.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["OVO_SNAPSHOT_DIR"] != nil)) @MainActor
struct PanelSnapshotTests {
    @Test
    func drawEveryPage() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["OVO_SNAPSHOT_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared

        let daily = try await loadedModel()
        let studio = try #require(daily.rules.first).id, api = daily.rules[1].id
        try await draw(daily, "home", nil, folder)
        try await draw(daily, "site-running", .site(studio), folder)
        try await draw(daily, "site-waiting", .site(api), folder)
        try await draw(daily, "new", .newSite, folder)
        try await draw(daily, "mac", .mac, folder)
        try await draw(daily, "fixed-port", .site(studio), folder) { session, model in
            var draft = session.draft(for: model.rules[0])
            draft.projectPath = nil
            draft.upstream = "80"
            session.updateDraft(draft, for: model.rules[0])
            session.say("已删除 文档。") {}
            session.isSearching = true
        }
        let conflict = try await loadedModel(["OVO_PREVIEW_CONFLICT": "1"])
        try await draw(conflict, "conflict", .mac, folder)
        let first = try await loadedModel(["OVO_PREVIEW_FIRST_RUN": "1"])
        try await draw(first, "first-run", nil, folder)
        #expect(await first.addSite(for: try #require(first.discoveredServices.first)))
        try await draw(first, "first-setup", .mac, folder)
        let hosts = try await loadedModel(["OVO_PREVIEW_HOSTS_ONLY": "1"])
        try await draw(hosts, "hosts", .hosts, folder)
    }

    private func draw(
        _ model: AppModel, _ name: String, _ selection: MenuSelection?, _ folder: URL,
        prepare: (MenuSession, AppModel) -> Void = { _, _ in }
    ) async throws {
        let session = MenuSession()
        session.selection = selection
        prepare(session, model)
        let width: CGFloat = selection == nil ? 430 : 872
        let view = NSHostingView(rootView: MenuPanelView(model: model, session: session).background(Color(white: 0.55)))
        let frame = NSRect(x: 0, y: 0, width: width, height: 698)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = frame
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(nanoseconds: 600_000_000)
        view.layoutSubtreeIfNeeded()
        // Twice the size, whatever display the machine has.
        let image = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(width) * 2, pixelsHigh: 1_396, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        image.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: image)
        let data = try #require(image.representation(using: .png, properties: [:]))
        try data.write(to: folder.appendingPathComponent("\(name).png"))
    }
}
