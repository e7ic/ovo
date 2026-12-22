import AppKit
import OvoCore
import SwiftUI

private extension Bundle {
    static let ovoResources: Bundle = {
        if let url = Bundle.main.url(forResource: "Ovo_Ovo", withExtension: "bundle"),
           let bundle = Bundle(url: url)
        {
            return bundle
        }
        return .module
    }()
}

@MainActor
enum OvoRasterAssets {
    static let brandMark = load("OvoCrab")
    static let compactMark = load("OvoMark")
    static let proxyDevice = load("ProxyDevice")

    static func load(_ name: String) -> NSImage {
        guard let url = Bundle.ovoResources.url(forResource: name, withExtension: "png"),
              let image = NSImage(contentsOf: url)
        else {
            assertionFailure("Missing raster asset: \(name).png")
            return NSImage(size: .zero)
        }
        return image
    }

    static func loadSVG(_ name: String) -> NSImage {
        guard let url = Bundle.ovoResources.url(forResource: name, withExtension: "svg"),
              let image = NSImage(contentsOf: url)
        else {
            assertionFailure("Missing vector asset: \(name).svg")
            return NSImage(size: .zero)
        }
        return image
    }
}

enum OvoColors {
    static let ink = Color(red: 0.035, green: 0.085, blue: 0.16)
    static let secondaryInk = Color(red: 0.23, green: 0.31, blue: 0.44)
    static let tertiaryInk = Color(red: 0.48, green: 0.56, blue: 0.68)
    static let blue = Color(red: 0.02, green: 0.39, blue: 0.98)
    static let softBlue = Color(red: 0.36, green: 0.62, blue: 1.0)
    static let green = Color(red: 0.05, green: 0.66, blue: 0.25)
    static let orange = Color(red: 1.0, green: 0.43, blue: 0.02)
    static let purple = Color(red: 0.48, green: 0.13, blue: 1.0)
    static let line = Color(red: 0.79, green: 0.84, blue: 0.91).opacity(0.56)
    static let card = Color.white.opacity(0.64)
}

struct MistBackground: View {
    var body: some View {
        ZStack {
            Color(red: 0.965, green: 0.98, blue: 1.0)
            RadialGradient(
                colors: [Color(red: 1.0, green: 0.91, blue: 0.89).opacity(0.78), .clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: 640
            )
            RadialGradient(
                colors: [Color(red: 0.78, green: 0.93, blue: 1.0).opacity(0.62), .clear],
                center: .topTrailing,
                startRadius: 0,
                endRadius: 720
            )
            LinearGradient(
                colors: [Color.white.opacity(0.54), Color(red: 0.93, green: 0.97, blue: 1.0).opacity(0.62)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

struct GlassCardModifier: ViewModifier {
    var radius: CGFloat = 18
    var shadow: Bool = true

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(OvoColors.card)
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .stroke(Color.white.opacity(0.88), lineWidth: 1)
                    )
            )
            .shadow(
                color: shadow ? Color(red: 0.25, green: 0.42, blue: 0.66).opacity(0.11) : .clear,
                radius: 24,
                y: 10
            )
    }
}

extension View {
    func glassCard(radius: CGFloat = 18, shadow: Bool = true) -> some View {
        modifier(GlassCardModifier(radius: radius, shadow: shadow))
    }
}

struct OvoBrandMark: View {
    var body: some View {
        Image(nsImage: OvoRasterAssets.brandMark)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: 40, height: 40)
            .accessibilityLabel("OVO")
    }
}

struct ProxyDeviceImage: View {
    var body: some View {
        Image(nsImage: OvoRasterAssets.proxyDevice)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .accessibilityHidden(true)
    }
}

struct StatusDot: View {
    var color: Color = OvoColors.blue
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .shadow(color: color.opacity(0.3), radius: 3)
    }
}

struct ToolbarIconButton: View {
    let title: String
    let systemImage: String
    var role: ButtonRole?
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(OvoColors.secondaryInk)
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct FlowMeter: View {
    let intensity: Double

    var body: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(Color.white.opacity(0.58))
                    .overlay(Capsule().stroke(Color.white.opacity(0.95), lineWidth: 2))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [OvoColors.softBlue.opacity(0.3), OvoColors.blue.opacity(0.82)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: max(34, 142 * min(max(intensity, 0), 1)))
                    .padding(5)
                    .blur(radius: 1.2)
            }
            .frame(width: 30, height: 156)
            .shadow(color: OvoColors.blue.opacity(0.12), radius: 12)

            Text("流量")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(OvoColors.secondaryInk)
        }
    }

}

enum OvoFormatters {
    static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    static let fullTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static func bytes(_ count: Int64) -> String {
        if count < 1_024 { return "\(count) B" }
        return String(format: "%.2f KB", Double(count) / 1_024)
    }

    static func statusColor(_ status: Int?) -> Color {
        guard let status else { return OvoColors.tertiaryInk }
        switch status {
        case 200..<400: return OvoColors.green
        case 400..<500: return OvoColors.orange
        default: return Color.red
        }
    }

    static func methodColor(_ method: String) -> Color {
        switch method.uppercased() {
        case "GET": OvoColors.blue
        case "POST": OvoColors.orange
        case "PUT", "PATCH": OvoColors.purple
        case "DELETE": Color.red
        case "OPTIONS": OvoColors.tertiaryInk
        case "CONNECT": OvoColors.purple
        default: OvoColors.secondaryInk
        }
    }
}
