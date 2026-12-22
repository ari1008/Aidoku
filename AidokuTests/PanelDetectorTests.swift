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

    @Test func tiltedScan() {
        let straight = page(strip)
        var tilted = [UInt8](repeating: 255, count: width * height)
        let angle = 1.2 * Double.pi / 180
        for y in 0..<height {
            for x in 0..<width {
                let (dx, dy) = (Double(x) - 200, Double(y) - 300)
                let (fromX, fromY) = (Int(200 + dx * cos(angle) + dy * sin(angle)), Int(300 - dx * sin(angle) + dy * cos(angle)))
                guard (0..<width).contains(fromX), (0..<height).contains(fromY) else { continue }
                tilted[y * width + x] = straight[fromY * width + fromX]
            }
        }
        let found = centers(tilted)
        #expect(found.count == 3)
        // turned around the middle of the page, the first panel moves to the right
        #expect(found.first.map { abs($0[0] - 203) <= 2 && abs($0[1] - 150) <= 2 } == true)
    }

    @Test func fullPageArtWithAPaleSky() {
        let art = [CGRect(x: 170, y: 280, width: 60, height: 90), CGRect(x: 0, y: 420, width: 400, height: 180)]
        #expect(centers(page(art)).isEmpty)
    }
}
