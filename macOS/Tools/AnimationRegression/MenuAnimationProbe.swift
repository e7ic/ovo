import AppKit
import QuartzCore
import SwiftUI

/// Temporary QA instrumentation, enabled only by an explicitly marked preview bundle.
/// This view publishes no SwiftUI state and performs file I/O after a sample burst.
struct MenuAnimationProbe: NSViewRepresentable {
    let label: String
    let state: String
    let isExpanded: Bool

    func makeNSView(context: Context) -> MenuAnimationProbeView {
        MenuAnimationProbeView()
    }

    func updateNSView(_ view: MenuAnimationProbeView, context: Context) {
        view.configure(label: label, state: state, isExpanded: isExpanded)
    }

    static func dismantleNSView(_ view: MenuAnimationProbeView, coordinator: ()) {
        view.stop()
    }
}

@MainActor
final class MenuAnimationProbeView: NSView {
    private static let output = URL(fileURLWithPath: "/private/tmp/ovo-animation-trace.jsonl")
    private static let outputQueue = DispatchQueue(label: "ovo.animation-probe.output")
    private var timer: Timer?
    private var label = ""
    private var state = ""
    private var expanded = false
    private var event = 0
    private var beganAt = 0.0
    private var buffer = Data()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    func configure(label: String, state: String, isExpanded: Bool) {
        guard Bundle.main.object(forInfoDictionaryKey: "OVOAnimationProbe") as? Bool == true else { return }
        guard self.label != label || self.state != state || expanded != isExpanded else { return }
        self.label = label
        self.state = state
        expanded = isExpanded
        begin()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard Bundle.main.object(forInfoDictionaryKey: "OVOAnimationProbe") as? Bool == true else { return }
        if window == nil { stop() } else { begin() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func begin() {
        stop()
        guard window != nil else { return }
        event += 1
        beganAt = CACurrentMediaTime()
        sample()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sample()
                if CACurrentMediaTime() - self.beganAt >= 0.8 { self.stop() }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        guard !buffer.isEmpty else { return }
        let data = buffer
        buffer = Data()
        let output = Self.output
        Self.outputQueue.async {
            if !FileManager.default.fileExists(atPath: output.path) {
                FileManager.default.createFile(atPath: output.path, contents: nil)
            }
            guard let handle = try? FileHandle(forWritingTo: output) else { return }
            defer { try? handle.close() }
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } catch { /* An unavailable QA trace must never affect application behavior. */ }
        }
    }

    private func sample() {
        guard let window, let root = window.contentView, bounds.width > 0 else { return }
        let layout = window.convertToScreen(convert(bounds, to: nil))
        var presentation = layout
        var calibration = 0.0
        var presentationAvailable = false
        var animatedAncestorCount = 0
        var observedLayerOpacity: Double?
        var observedPresentationOpacity: Double?
        var observedAncestorCount = 0
        var presentationAncestorCount = 0
        if let backing = layer, let rootLayer = root.layer {
            let modelInRoot = backing.convert(backing.bounds, to: rootLayer)
            let modelOnScreen = window.convertToScreen(root.convert(modelInRoot, to: nil))
            calibration = max(abs(layout.minX - modelOnScreen.minX), abs(layout.width - modelOnScreen.width))
            if let shown = backing.presentation(), let shownRoot = rootLayer.presentation() {
                let shownInRoot = shown.convert(shown.bounds, to: shownRoot)
                presentation = window.convertToScreen(root.convert(shownInRoot, to: nil))
                presentationAvailable = true
            }
            var ancestor: CALayer? = backing
            var modelOpacity = 1.0
            var presentationOpacity = 1.0
            while let current = ancestor {
                observedAncestorCount += 1
                modelOpacity *= Double(current.opacity)
                if let shown = current.presentation() {
                    presentationAncestorCount += 1
                    presentationOpacity *= Double(shown.opacity)
                } else {
                    presentationOpacity *= Double(current.opacity)
                }
                if !(current.animationKeys() ?? []).isEmpty { animatedAncestorCount += 1 }
                if current === rootLayer { break }
                ancestor = current.superlayer
            }
            observedLayerOpacity = modelOpacity
            observedPresentationOpacity = presentationOpacity
        }
        let expectedWidth = min(430.0, window.frame.width)
        let row: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier,
            "label": label, "state": state, "expanded": expanded, "event": event,
            "time": CACurrentMediaTime(), "elapsed": CACurrentMediaTime() - beganAt,
            "scale": window.backingScaleFactor, "visible": window.isVisible,
            "windowAlpha": window.alphaValue,
            "activationPolicy": NSApp.activationPolicy().rawValue,
            "window": rect(window.frame), "layout": rect(layout),
            "presentation": rect(presentation), "presentationAvailable": presentationAvailable,
            "layerCalibrationError": calibration, "animatedAncestorCount": animatedAncestorCount,
            // These observed ancestors may not include SwiftUI's private opacity renderer.
            "observedLayerOpacity": observedLayerOpacity as Any? ?? NSNull(),
            "observedPresentationOpacity": observedPresentationOpacity as Any? ?? NSNull(),
            "observedAncestorCount": observedAncestorCount,
            "presentationAncestorCount": presentationAncestorCount,
            "expectedMainX": window.frame.maxX - expectedWidth,
            "expectedMainWidth": expectedWidth,
        ]
        if let encoded = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
            buffer.append(encoded)
            buffer.append(0x0a)
        }
    }

    private func rect(_ value: NSRect) -> [String: Double] {
        ["x": value.minX, "y": value.minY, "width": value.width, "height": value.height]
    }
}
