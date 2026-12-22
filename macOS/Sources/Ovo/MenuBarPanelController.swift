import AppKit
import Combine
import OvoCore
import QuartzCore
import SwiftUI

@MainActor
final class MenuBarPanelController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let session: MenuSession
    private let panel: EdgeMenuPanel
    private let statusItem: NSStatusItem
    private var hostingController: NSHostingController<MenuPanelView>?
    private var gatewayStateSubscription: AnyCancellable?
    private var globalMouseMonitor: Any?
    private var localEventMonitor: Any?
    private var notificationObservers: [NSObjectProtocol] = []
    private var trackingMenuCount = 0
    private var isDismissing = false

    init(model: AppModel, session: MenuSession) {
        self.model = model
        self.session = session
        panel = EdgeMenuPanel(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 698),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        configurePanel()
        configureStatusItem()
        installEventMonitors()
        observeApplicationState()
        observeGatewayState()

        if ProcessInfo.processInfo.environment["OVO_PREVIEW_PANEL_AUTO_OPEN"] == "1"
            || Bundle.main.object(forInfoDictionaryKey: "OVOPreviewMenuBar") as? Bool == true
        {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.showPanel()
            }
        }
    }

    func present() {
        showPanel()
    }

    func invalidate() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localEventMonitor {
            NSEvent.removeMonitor(localEventMonitor)
            self.localEventMonitor = nil
        }
        notificationObservers.forEach(NotificationCenter.default.removeObserver)
        notificationObservers.removeAll()
        gatewayStateSubscription = nil
        panel.orderOut(nil)
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible, !self.panel.isKeyWindow,
                !self.isInteractingWithAuxiliaryUI,
                NSApp.keyWindow == nil
            else { return }
            self.dismissPanel()
        }
    }

    @objc private func togglePanel() {
        panel.isVisible ? dismissPanel() : showPanel()
    }

    private func configurePanel() {
        panel.delegate = self
        panel.title = "OVO"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // WindowServer's cached silhouette does not follow a SwiftUI subview fade.
        // Keep the rounded outline inside MenuPanelSurface's opacity transition.
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.worksWhenModal = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        // Keep the same hosting hierarchy and session through menu dismissal.
        let controller = NSHostingController(
            rootView: MenuPanelView(model: model, session: session) { [weak self] expanded in
                self?.setExpanded(expanded)
            }
        )
        if #available(macOS 13.0, *) {
            controller.sizingOptions = []
        }
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentViewController = controller
        hostingController = controller
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(togglePanel)
        button.sendAction(on: [.leftMouseUp])
        updateStatusItem()
    }

    private func observeGatewayState() {
        gatewayStateSubscription = Publishers.CombineLatest(model.$gatewayState, model.$entryConflict)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.updateStatusItem()
            }
    }

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        // Copy the shared image before changing its display size.
        let icon: OvoIcon
        switch model.gatewayState {
        case _ where model.entryConflict != nil: icon = .warning
        case .failed: icon = .warning
        case .stopped: icon = .pause
        case .starting, .running: icon = .ovo
        }
        let image = OvoGeneratedAssets.image(icon).copy() as! NSImage
        image.size = NSSize(width: 18, height: 18)
        button.image = image
        button.toolTip = model.entryConflict == nil ? "OVO · 转发\(model.gatewayStatusText)" : "OVO · 有一件事需要你处理"
        button.setAccessibilityLabel(button.toolTip ?? "OVO")
    }

    private func installEventMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in self?.dismissIfPointerIsOutside() }
        }

        localEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown, event.keyCode == 53, self.panel.isVisible,
                event.window === self.panel, !self.isInteractingWithAuxiliaryUI
            {
                if !self.session.dismissDetail() {
                    self.dismissPanel()
                }
                return nil
            }
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                self.dismissIfPointerIsOutside()
            }
            return event
        }
    }

    private func observeApplicationState() {
        observe(NSApplication.didResignActiveNotification) { controller in
            guard !controller.isInteractingWithAuxiliaryUI else { return }
            controller.dismissPanel()
        }
        observe(NSApplication.didChangeScreenParametersNotification) { controller in
            controller.repositionVisiblePanel()
        }
        observe(NSMenu.didBeginTrackingNotification) { controller in
            controller.trackingMenuCount += 1
        }
        observe(NSMenu.didEndTrackingNotification) { controller in
            controller.trackingMenuCount = max(0, controller.trackingMenuCount - 1)
        }
    }

    private func observe(
        _ name: Notification.Name,
        action: @escaping @MainActor (MenuBarPanelController) -> Void
    ) {
        notificationObservers.append(
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    action(self)
                }
            }
        )
    }

    private var isInteractingWithAuxiliaryUI: Bool {
        if model.isSystemSetupWorking || trackingMenuCount > 0 || panel.attachedSheet != nil
            || panel.childWindows?.contains(where: \.isVisible) == true || NSApp.modalWindow != nil
        { return true }
        // Escape must first dismiss an input method's candidate list.
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() {
            return true
        }
        return false
    }

    private func dismissIfPointerIsOutside() {
        guard panel.isVisible, !isInteractingWithAuxiliaryUI else { return }
        let pointer = NSEvent.mouseLocation
        if panel.frame.contains(pointer) || statusButtonFrame.contains(pointer) { return }
        if NSApp.windows.contains(where: {
            $0 !== panel && $0.isVisible && $0.canBecomeKey && $0.frame.contains(pointer)
        }) { return }
        dismissPanel()
    }

    private var statusButtonFrame: NSRect {
        guard let button = statusItem.button, let window = button.window else { return .zero }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func showPanel() {
        guard !isDismissing else { return }
        let target = targetFrame(hasDetail: session.hasDetail)
        panel.alphaValue = reducedMotion ? 1 : 0
        panel.setFrame(target, display: false)
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
        model.setPanelVisible(true)
        if reducedMotion { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.78, 0.2, 1)
            panel.animator().alphaValue = 1
        }
    }

    private func dismissPanel() {
        guard panel.isVisible, !isDismissing else { return }
        isDismissing = true
        if reducedMotion {
            panel.orderOut(nil)
            finishDismissal()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                self?.panel.orderOut(nil)
                self?.finishDismissal()
            }
        }
    }

    private func finishDismissal() {
        panel.alphaValue = 1
        isDismissing = false
        model.setPanelVisible(false)
    }

    private func setExpanded(_ expanded: Bool) {
        guard panel.isVisible, !isDismissing else { return }
        let target = targetFrame(hasDetail: expanded)
        guard target != panel.frame else { return }
        panel.setFrame(target, display: true)
    }

    private func repositionVisiblePanel() {
        guard panel.isVisible else { return }
        panel.setFrame(targetFrame(hasDetail: session.hasDetail), display: true)
    }

    private func targetFrame(hasDetail: Bool) -> NSRect {
        guard let screen = statusItem.button?.window?.screen ?? panel.screen ?? NSScreen.main
            ?? NSScreen.screens.first
        else { return panel.frame }
        let geometry = MenuPanelGeometry(visibleFrame: screen.visibleFrame, hasDetail: hasDetail)
        if session.compactLayout != geometry.compactLayout {
            session.compactLayout = geometry.compactLayout
        }
        if session.panelHeight != geometry.frame.height { session.panelHeight = geometry.frame.height }
        if session.panelWidth != geometry.panelWidth { session.panelWidth = geometry.panelWidth }
        return geometry.frame
    }

    private var reducedMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

private final class EdgeMenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
