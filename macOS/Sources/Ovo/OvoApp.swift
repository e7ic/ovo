import AppKit
import OvoCore
import SwiftUI

@MainActor
final class OvoAppDelegate: NSObject, NSApplicationDelegate {
    let model: AppModel
    let menuSession = MenuSession()
    private var previewWindow: NSWindow?
    private var menuBarPanelController: MenuBarPanelController?
    private var previewScreenObserver: NSObjectProtocol?

    private static var previewMenuBarRequested: Bool {
        Bundle.main.object(forInfoDictionaryKey: "OVOPreviewMenuBar") as? Bool == true
    }

    private static var previewWindowRequested: Bool {
        // A menu preview can also carry the general preview flag for data isolation.
        guard !previewMenuBarRequested else { return false }
        let environment = ProcessInfo.processInfo.environment
        return environment["OVO_PREVIEW_WINDOW"] == "1"
            || environment["OVO_PREVIEW_EXPANDED"] == "1"
            || CommandLine.arguments.contains("--preview-window")
            || CommandLine.arguments.contains("--preview-expanded")
            || Bundle.main.object(forInfoDictionaryKey: "OVOPreviewMode") as? Bool == true
    }

    override init() {
        var environment = ProcessInfo.processInfo.environment
        if Self.previewWindowRequested || Self.previewMenuBarRequested {
            environment["OVO_PREVIEW"] = "1"
        }
        model = AppModel(environment: environment)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if Self.previewWindowRequested {
            showPreviewWindow()
        } else {
            menuBarPanelController = MenuBarPanelController(model: model, session: menuSession)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let previewWindow {
            previewWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            menuBarPanelController?.present()
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        menuBarPanelController?.invalidate()
        if let previewScreenObserver {
            NotificationCenter.default.removeObserver(previewScreenObserver)
        }
        if model.isGatewayRunning { model.toggleGateway() }
    }

    private func showPreviewWindow() {
        let expanded = ProcessInfo.processInfo.environment["OVO_PREVIEW_EXPANDED"] == "1"
            || CommandLine.arguments.contains("--preview-expanded")
        if expanded { menuSession.selection = .gateway }
        let frame = previewFrame(hasDetail: menuSession.hasDetail)
        let rootView = MenuPanelView(model: model, session: menuSession) { [weak self] expanded in
            self?.resizePreviewWindow(expanded: expanded)
        }
        let controller = NSHostingController(rootView: rootView)
        if #available(macOS 13.0, *) {
            controller.sizingOptions = []
        }
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = NSColor.clear.cgColor
        let window = MenuPreviewWindow(
            contentRect: frame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.onEscape = { [weak self] in
            guard let self else { return }
            if !self.menuSession.dismissDetail() {
                self.previewWindow?.orderOut(nil)
            }
        }
        window.contentViewController = controller
        window.title = "OVO Menu Preview"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        // Match the menu panel: a system shadow can outlive the fading detail.
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        previewWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        previewScreenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.resizePreviewWindow(expanded: self.menuSession.hasDetail)
            }
        }
    }

    private func previewFrame(hasDetail: Bool) -> NSRect {
        let visibleFrame = (previewWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first)?
            .visibleFrame ?? NSRect(x: 0, y: 0, width: 1_280, height: 800)
        let geometry = MenuPanelGeometry(visibleFrame: visibleFrame, hasDetail: hasDetail)
        if menuSession.compactLayout != geometry.compactLayout {
            menuSession.compactLayout = geometry.compactLayout
        }
        if menuSession.panelHeight != geometry.frame.height {
            menuSession.panelHeight = geometry.frame.height
        }
        if menuSession.panelWidth != geometry.panelWidth {
            menuSession.panelWidth = geometry.panelWidth
        }
        return geometry.frame
    }

    private func resizePreviewWindow(expanded: Bool) {
        guard let window = previewWindow else { return }
        let target = previewFrame(hasDetail: expanded)
        guard window.frame != target else { return }
        window.setFrame(target, display: true)
    }
}

private final class MenuPreviewWindow: NSWindow {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        guard attachedSheet == nil else {
            super.cancelOperation(sender)
            return
        }
        onEscape?()
    }
}

@main
struct OvoDesktopApp: App {
    @NSApplicationDelegateAdaptor(OvoAppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(model: appDelegate.model)
                .frame(width: 540, height: 470)
        }
    }
}
