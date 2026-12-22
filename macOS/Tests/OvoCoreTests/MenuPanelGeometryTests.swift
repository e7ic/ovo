import CoreGraphics
import Foundation
import Testing
@testable import OvoCore

struct MenuPanelGeometryTests {
    @Test
    func expandedMenuKeepsTheMainColumnAnchored() {
        let screen = CGRect(x: 0, y: 25, width: 1_440, height: 875)
        let collapsed = MenuPanelGeometry(visibleFrame: screen, hasDetail: false)
        let expanded = MenuPanelGeometry(visibleFrame: screen, hasDetail: true)

        #expect(collapsed.frame.width == 430)
        #expect(expanded.frame.width == 872)
        #expect(collapsed.frame.maxX == expanded.frame.maxX)
        #expect(collapsed.frame.maxY == expanded.frame.maxY)
        #expect(expanded.frame.height == 698)
        #expect(!expanded.compactLayout)
    }

    @Test
    func menuUsesOneColumnWhenTwoColumnsCannotFit() {
        let belowThreshold = MenuPanelGeometry(
            visibleFrame: CGRect(x: 0, y: 0, width: 891, height: 900), hasDetail: true
        )
        let threshold = MenuPanelGeometry(
            visibleFrame: CGRect(x: 0, y: 0, width: 892, height: 900), hasDetail: true
        )

        #expect(belowThreshold.compactLayout)
        #expect(belowThreshold.frame.width == 430)
        #expect(!threshold.compactLayout)
        #expect(threshold.frame.width == 872)
    }

    @Test
    func menuFitsShortAndNarrowDisplays() {
        let screen = CGRect(x: -1_080, y: -200, width: 400, height: 580)
        let menu = MenuPanelGeometry(visibleFrame: screen, hasDetail: true)

        #expect(menu.compactLayout)
        #expect(menu.panelWidth == 380)
        #expect(menu.frame.height == 562)
        #expect(screen.contains(menu.frame))
        #expect(menu.frame.minX == screen.minX + 10)
        #expect(menu.frame.minY == screen.minY + 10)
    }

    @Test
    func menuUsesTheProvidedDisplaysCoordinates() {
        let screen = CGRect(x: -1_920, y: 600, width: 1_920, height: 1_055)
        let menu = MenuPanelGeometry(visibleFrame: screen, hasDetail: true)

        #expect(menu.frame.maxX == -10)
        #expect(menu.frame.maxY == 1_647)
        #expect(screen.contains(menu.frame))
    }
}
