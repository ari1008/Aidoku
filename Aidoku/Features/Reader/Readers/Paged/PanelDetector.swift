import UIKit

/// Finds comic panels by cutting the page along its empty gutters, rows first and then columns.
/// Pages without clear gutters, such as full-page art, return no panels.
struct PanelDetector {
    private let pixels: [UInt8]
    private let width: Int
    private let height: Int
    private let rightToLeft: Bool
    private let background: Int

    private static let sampleWidth = 400
    private static let allowedCount = 2...20

    /// Half-open pixel bounds.
    private struct Area {
        var x: Range<Int>
        var y: Range<Int>
    }

    /// Panels in reading order, in coordinates from 0 to 1.
    static func panels(in image: UIImage, rightToLeft: Bool) -> [CGRect] {
        guard let source = image.cgImage, source.width > 0 else { return [] }
        let height = source.height * sampleWidth / source.width
        guard (1...sampleWidth * 4).contains(height) else { return [] }
        var pixels = [UInt8](repeating: 255, count: sampleWidth * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: sampleWidth, height: height, bitsPerComponent: 8, bytesPerRow: sampleWidth,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: sampleWidth, height: height))
            return true
        }
        return drawn ? panels(in: pixels, width: sampleWidth, height: height, rightToLeft: rightToLeft) : []
    }

    /// - Parameter pixels: Gray levels, row by row from the top.
    static func panels(in pixels: [UInt8], width: Int, height: Int, rightToLeft: Bool) -> [CGRect] {
        guard pixels.count == width * height,
              let background = marginColor(pixels, width: width, height: height) else { return [] }
        // a scan is rarely straight, and gutters only show once it is: the angle with the most panels wins
        var best: (panels: [CGRect], angle: Double) = ([], 0)
        for angle in tilts {
            let straight = angle == 0 ? pixels : rotate(pixels, width: width, height: height, by: angle, background: background)
            let detector = Self(pixels: straight, width: width, height: height, rightToLeft: rightToLeft, background: background)
            let found = detector.split(Area(x: 0..<width, y: 0..<height))
                // page numbers, specks and the dark edge of a scan are not panels
                .filter { $0.x.count * $0.y.count * 100 >= width * height && min($0.x.count, $0.y.count) * 20 >= width }
                .map { CGRect(x: $0.x.lowerBound, y: $0.y.lowerBound, width: $0.x.count, height: $0.y.count) }
            if found.count > best.panels.count { best = (found, angle) }
        }
        // a few pieces of a full-page drawing are not panels either
        let covered = best.panels.reduce(0) { $0 + $1.width * $1.height }
        guard allowedCount.contains(best.panels.count), covered >= CGFloat(width * height) * 0.5 else { return [] }

        let page = CGRect(x: 0, y: 0, width: 1, height: 1)
        let center = CGPoint(x: Double(width) / 2, y: Double(height) / 2)
        let back = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: best.angle).translatedBy(x: -center.x, y: -center.y)
        let unit = CGAffineTransform(scaleX: 1 / CGFloat(width), y: 1 / CGFloat(height))
        return best.panels.map { $0.applying(back).applying(unit).insetBy(dx: -0.01, dy: -0.01).intersection(page) }
    }

    /// Tilts to correct, in radians, the smallest first so that a straight page stays as it is.
    private static let tilts = [0, 0.4, -0.4, 0.8, -0.8, 1.2, -1.2, 1.6, -1.6].map { $0 * Double.pi / 180 }

    private static func rotate(_ pixels: [UInt8], width: Int, height: Int, by angle: Double, background: Int) -> [UInt8] {
        let (sine, cosine) = (sin(angle), cos(angle))
        let (midX, midY) = (Double(width) / 2, Double(height) / 2)
        var result = [UInt8](repeating: UInt8(background), count: pixels.count)
        for y in 0..<height {
            for x in 0..<width {
                let (dx, dy) = (Double(x) - midX, Double(y) - midY)
                let sourceX = Int((midX + dx * cosine - dy * sine).rounded())
                let sourceY = Int((midY + dx * sine + dy * cosine).rounded())
                guard (0..<width).contains(sourceX), (0..<height).contains(sourceY) else { continue }
                result[y * width + x] = pixels[sourceY * width + sourceX]
            }
        }
        return result
    }

    /// The color of the page margins, or nil when the art reaches the edges.
    private static func marginColor(_ pixels: [UInt8], width: Int, height: Int) -> Int? {
        var edge: [UInt8] = []
        for x in 0..<width { edge += [pixels[x], pixels[(height - 1) * width + x]] }
        for y in 0..<height { edge += [pixels[y * width], pixels[y * width + width - 1]] }
        edge.sort()
        guard !edge.isEmpty else { return nil }
        let color = Int(edge[edge.count / 2])
        let same = edge.filter { abs(Int($0) - color) <= 40 }.count
        return (color > 200 || color < 55) && same * 10 >= edge.count * 6 ? color : nil
    }

    private func split(_ area: Area) -> [Area] {
        let rows = segments(area.y, length: area.x.count) { y in ink(x: area.x, y: y..<(y + 1)) }
        if rows.count > 1 { return rows.flatMap { split(Area(x: area.x, y: $0)) } }
        guard let row = rows.first else { return [] }
        let columns = segments(area.x, length: row.count) { x in ink(x: x..<(x + 1), y: row) }
        if columns.count > 1 {
            return (rightToLeft ? columns.reversed() : columns).flatMap { split(Area(x: $0, y: row)) }
        }
        guard let column = columns.first else { return [] }
        return [Area(x: column, y: row)]
    }

    private func ink(x: Range<Int>, y: Range<Int>) -> Int {
        var count = 0
        for line in y {
            for column in x where abs(Int(pixels[line * width + column]) - background) > 40 { count += 1 }
        }
        return count
    }

    /// Parts of the range separated by gutters. Lines with at most 1% of ink count as empty, to tolerate scan noise.
    private func segments(_ range: Range<Int>, length: Int, ink: (Int) -> Int) -> [Range<Int>] {
        let gutter = max(2, width / 200)
        var result: [Range<Int>] = []
        for line in range where ink(line) * 100 > length {
            if let last = result.last, line - last.upperBound < gutter {
                result[result.count - 1] = last.lowerBound..<(line + 1)
            } else if let last = result.last, line - last.upperBound > width / 25 {
                // too wide for a gutter: a pale sky or snow, which stays in the panels on both sides
                result[result.count - 1] = last.lowerBound..<line
                result.append(last.upperBound..<(line + 1))
            } else {
                result.append(line..<(line + 1))
            }
        }
        return result
    }
}
