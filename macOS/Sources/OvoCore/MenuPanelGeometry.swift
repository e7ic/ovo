import CoreGraphics
import Foundation

/// Places the menu as a single window so the gap between its columns remains interactive.
public struct MenuPanelGeometry: Equatable, Sendable {
    public static let columnWidth: CGFloat = 430
    public static let columnGap: CGFloat = 12
    public static let preferredHeight: CGFloat = 698

    public let frame: CGRect
    public let panelWidth: CGFloat
    public let compactLayout: Bool

    public init(visibleFrame: CGRect, hasDetail: Bool) {
        let availableWidth = max(0, visibleFrame.width - 20)
        let availableHeight = max(0, visibleFrame.height - 18)
        panelWidth = min(Self.columnWidth, availableWidth)
        compactLayout = availableWidth < Self.columnWidth * 2 + Self.columnGap
        let width = hasDetail && !compactLayout
            ? Self.columnWidth * 2 + Self.columnGap
            : panelWidth
        let height = min(Self.preferredHeight, availableHeight)
        frame = CGRect(
            x: visibleFrame.maxX - 10 - width,
            y: visibleFrame.maxY - 8 - height,
            width: width,
            height: height
        )
    }
}
