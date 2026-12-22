import AppKit
import SwiftUI

enum OvoIcon: String, CaseIterable {
    case ovo
    case gateway
    case studio
    case api
    case docs
    case globe
    case lock
    case link
    case terminal
    case warning
    case success
    case info
    case settings
    case favorite
    case search
    case copy
    case open
    case add
    case close
    case arrowRight = "arrow-right"
    case refresh
    case pause
    case play
}

@MainActor
enum OvoGeneratedAssets {
    private static let resources: Bundle = {
        if let url = Bundle.main.url(forResource: "Ovo_Ovo", withExtension: "bundle"),
           let bundle = Bundle(url: url)
        {
            return bundle
        }
        return .module
    }()

    private static var images: [OvoIcon: NSImage] = [:]

    static func image(_ icon: OvoIcon) -> NSImage {
        if let image = images[icon] {
            return image
        }

        // SwiftPM's process rule flattens PNG resources. Also support a preserved directory.
        let url = resources.url(forResource: icon.rawValue, withExtension: "png")
            ?? resources.url(
                forResource: icon.rawValue,
                withExtension: "png",
                subdirectory: "GeneratedIcons"
            )
        guard let url, let image = NSImage(contentsOf: url) else {
            fatalError("Missing generated icon: \(icon.rawValue).png in \(resources.bundlePath)")
        }
        image.isTemplate = false
        images[icon] = image
        return image
    }
}

struct GeneratedIcon: View {
    let icon: OvoIcon
    let size: CGFloat

    init(_ icon: OvoIcon, size: CGFloat = 24) {
        self.icon = icon
        self.size = size
    }

    var body: some View {
        Image(nsImage: OvoGeneratedAssets.image(icon))
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
