@testable import Aidoku
import CoreGraphics
import Testing

struct PanelDetectorTests {
    private let width = 400
    private let height = 600

    private func page(_ panels: [CGRect], background: UInt8 = 255, ink: UInt8 = 90) -> [UInt8] {
        var pixels = [UInt8](repeating: background, count: width * height)
        for panel in panels {
            for y in Int(panel.minY)..<Int(panel.maxY) {
                for x in Int(panel.minX)..<Int(panel.maxX) { pixels[y * width + x] = ink }
            }
        }
        return pixels
    }

    private func centers(_ pixels: [UInt8], rightToLeft: Bool = false) -> [[Int]] {
        PanelDetector.panels(in: pixels, width: width, height: height, rightToLeft: rightToLeft).map {
            [Int(($0.midX * CGFloat(width)).rounded()), Int(($0.midY * CGFloat(height)).rounded())]
        }
    }

    // one wide panel above two side by side
    private let strip = [
        CGRect(x: 20, y: 20, width: 360, height: 260), CGRect(x: 20, y: 300, width: 170, height: 280),
        CGRect(x: 210, y: 300, width: 170, height: 280)
    ]

    @Test func readingDirection() {
        #expect(centers(page(strip)) == [[200, 150], [105, 440], [295, 440]])
        #expect(centers(page(strip), rightToLeft: true) == [[200, 150], [295, 440], [105, 440]])
    }

    @Test func tallPanelBesideTwo() {
        let panels = [
            CGRect(x: 20, y: 20, width: 170, height: 560), CGRect(x: 210, y: 20, width: 170, height: 270),
            CGRect(x: 210, y: 310, width: 170, height: 270)
        ]
        #expect(centers(page(panels)) == [[105, 300], [295, 155], [295, 445]])
    }

    @Test func blackMarginsAndSpecks() {
        let speck = CGRect(x: 195, y: 590, width: 8, height: 5)
        #expect(centers(page(strip + [speck], background: 0, ink: 180)).count == 3)
    }

    @Test func pagesWithoutPanels() {
        #expect(centers(page([])).isEmpty)
        #expect(centers(page([CGRect(x: 20, y: 20, width: 360, height: 560)])).isEmpty)
        #expect(centers(page([CGRect(x: 0, y: 0, width: 400, height: 600)])).isEmpty)
    }
}
