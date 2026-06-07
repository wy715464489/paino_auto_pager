import CoreGraphics
import UIKit

enum AutoMeasureDetector {
    static func detectMeasures(in image: UIImage) -> [MeasureRegion] {
        guard let bitmap = ScoreBitmap(image: image, targetWidth: 900) else {
            return ScoreLibrary.gridMeasures(rowCount: 4, measuresPerRow: 4)
        }

        let systems = detectSystems(in: bitmap)
        guard !systems.isEmpty else {
            return ScoreLibrary.gridMeasures(rowCount: 4, measuresPerRow: 4)
        }

        var measures: [MeasureRegion] = []
        for system in systems {
            let boundaries = detectBarBoundaries(in: bitmap, system: system)
            if boundaries.count >= 3 {
                measures.append(contentsOf: measuresFromBoundaries(boundaries, system: system))
            } else {
                measures.append(contentsOf: fallbackMeasures(for: system))
            }
        }

        if measures.count < 2 {
            return ScoreLibrary.gridMeasures(rowCount: max(systems.count, 1), measuresPerRow: 4)
        }

        for index in measures.indices {
            measures[index].index = index
        }
        return measures
    }

    private static func detectSystems(in bitmap: ScoreBitmap) -> [NormalizedRect] {
        let rowDensity = (0..<bitmap.height).map { bitmap.darkFractionInRow($0) }
        let average = rowDensity.reduce(0, +) / Double(max(rowDensity.count, 1))
        let threshold = max(average * 1.9, 0.035)
        let candidateRows = rowDensity.enumerated()
            .filter { $0.element >= threshold }
            .map(\.offset)

        let lineGroups = mergeIndexes(candidateRows, maxGap: max(1, bitmap.height / 250))
        guard !lineGroups.isEmpty else { return [] }

        var systems: [(start: Int, end: Int, lineCount: Int)] = []
        var currentStart = lineGroups[0].start
        var currentEnd = lineGroups[0].end
        var currentLineCount = 1
        let maximumLineGap = max(8, bitmap.height / 28)

        for group in lineGroups.dropFirst() {
            if group.start - currentEnd <= maximumLineGap {
                currentEnd = group.end
                currentLineCount += 1
            } else {
                if currentLineCount >= 4 {
                    systems.append((currentStart, currentEnd, currentLineCount))
                }
                currentStart = group.start
                currentEnd = group.end
                currentLineCount = 1
            }
        }
        if currentLineCount >= 4 {
            systems.append((currentStart, currentEnd, currentLineCount))
        }

        if systems.isEmpty {
            return []
        }

        return systems.map { system in
            let padding = max(12, (system.end - system.start) / 2)
            let y0 = max(0, system.start - padding)
            let y1 = min(bitmap.height - 1, system.end + padding)
            return NormalizedRect(
                x: 0.04,
                y: Double(y0) / Double(bitmap.height),
                width: 0.92,
                height: max(Double(y1 - y0) / Double(bitmap.height), 0.06)
            ).clamped()
        }
    }

    private static func detectBarBoundaries(in bitmap: ScoreBitmap, system: NormalizedRect) -> [Double] {
        let x0 = max(0, Int(system.x * Double(bitmap.width)))
        let x1 = min(bitmap.width - 1, Int(system.maxX * Double(bitmap.width)))
        let y0 = max(0, Int(system.y * Double(bitmap.height)))
        let y1 = min(bitmap.height - 1, Int((system.y + system.height) * Double(bitmap.height)))
        guard x1 > x0, y1 > y0 else { return [] }

        let columnDensity = (x0...x1).map { bitmap.darkFractionInColumn($0, yRange: y0...y1) }
        let average = columnDensity.reduce(0, +) / Double(max(columnDensity.count, 1))
        let threshold = max(average * 2.4, 0.18)
        let candidates = columnDensity.enumerated()
            .filter { $0.element >= threshold }
            .map { x0 + $0.offset }
        let groups = mergeIndexes(candidates, maxGap: max(1, bitmap.width / 300))

        var boundaries = groups.map { group -> Double in
            Double(group.start + group.end) / 2 / Double(bitmap.width)
        }
        .filter { $0 > system.x + 0.025 && $0 < system.maxX - 0.025 }
        .sorted()

        boundaries = removeDenseBoundaries(boundaries, minimumGap: 0.055)
        boundaries.insert(system.x, at: 0)
        boundaries.append(system.maxX)
        return boundaries
    }

    private static func removeDenseBoundaries(_ boundaries: [Double], minimumGap: Double) -> [Double] {
        boundaries.reduce(into: [Double]()) { result, boundary in
            guard let last = result.last else {
                result.append(boundary)
                return
            }
            if boundary - last >= minimumGap {
                result.append(boundary)
            }
        }
    }

    private static func measuresFromBoundaries(_ boundaries: [Double], system: NormalizedRect) -> [MeasureRegion] {
        zip(boundaries.dropLast(), boundaries.dropFirst()).compactMap { left, right in
            let width = right - left
            guard width >= 0.045 else { return nil }
            return MeasureRegion(
                index: 0,
                bounds: NormalizedRect(x: left, y: system.y, width: width, height: system.height).clamped()
            )
        }
    }

    private static func fallbackMeasures(for system: NormalizedRect) -> [MeasureRegion] {
        (0..<4).map { index in
            let width = system.width / 4
            return MeasureRegion(
                index: 0,
                bounds: NormalizedRect(
                    x: system.x + Double(index) * width,
                    y: system.y,
                    width: width,
                    height: system.height
                ).clamped()
            )
        }
    }

    private static func mergeIndexes(_ indexes: [Int], maxGap: Int) -> [(start: Int, end: Int)] {
        guard let first = indexes.first else { return [] }
        var groups: [(start: Int, end: Int)] = []
        var start = first
        var end = first

        for index in indexes.dropFirst() {
            if index - end <= maxGap {
                end = index
            } else {
                groups.append((start, end))
                start = index
                end = index
            }
        }
        groups.append((start, end))
        return groups
    }
}

private struct ScoreBitmap {
    let width: Int
    let height: Int
    private let darkPixels: [UInt8]

    init?(image: UIImage, targetWidth: Int) {
        guard let cgImage = image.cgImage else { return nil }
        let scale = min(1, Double(targetWidth) / Double(max(cgImage.width, 1)))
        width = max(1, Int(Double(cgImage.width) * scale))
        height = max(1, Int(Double(cgImage.height) * scale))

        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        guard let context = CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var dark = [UInt8](repeating: 0, count: width * height)
        for offset in 0..<(width * height) {
            let base = offset * 4
            let red = Double(rgba[base])
            let green = Double(rgba[base + 1])
            let blue = Double(rgba[base + 2])
            let luminance = (0.299 * red + 0.587 * green + 0.114 * blue) / 255
            dark[offset] = luminance < 0.62 ? 1 : 0
        }
        darkPixels = dark
    }

    func darkFractionInRow(_ y: Int) -> Double {
        guard y >= 0, y < height else { return 0 }
        let start = y * width
        let count = darkPixels[start..<(start + width)].reduce(0) { $0 + Int($1) }
        return Double(count) / Double(width)
    }

    func darkFractionInColumn(_ x: Int, yRange: ClosedRange<Int>) -> Double {
        guard x >= 0, x < width else { return 0 }
        let lower = max(0, yRange.lowerBound)
        let upper = min(height - 1, yRange.upperBound)
        guard upper >= lower else { return 0 }

        var count = 0
        for y in lower...upper {
            count += Int(darkPixels[y * width + x])
        }
        return Double(count) / Double(upper - lower + 1)
    }
}
