import CoreGraphics
import Foundation

struct TimeSignature: Codable, Equatable, Hashable, Identifiable {
    var beatsPerMeasure: Int
    var beatUnit: Int

    var id: String { "\(beatsPerMeasure)/\(beatUnit)" }
    var displayName: String { id }

    static let common: [TimeSignature] = [
        TimeSignature(beatsPerMeasure: 2, beatUnit: 4),
        TimeSignature(beatsPerMeasure: 3, beatUnit: 4),
        TimeSignature(beatsPerMeasure: 4, beatUnit: 4),
        TimeSignature(beatsPerMeasure: 6, beatUnit: 8)
    ]

    static let fourFour = TimeSignature(beatsPerMeasure: 4, beatUnit: 4)
}

struct NormalizedRect: Codable, Equatable, Hashable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var minX: Double { x }
    var maxX: Double { x + width }

    func denormalized(in size: CGSize) -> CGRect {
        CGRect(
            x: x * size.width,
            y: y * size.height,
            width: width * size.width,
            height: height * size.height
        )
    }

    func clamped() -> NormalizedRect {
        let safeX = min(max(x, 0), 1)
        let safeY = min(max(y, 0), 1)
        let safeWidth = min(max(width, 0.01), 1 - safeX)
        let safeHeight = min(max(height, 0.01), 1 - safeY)
        return NormalizedRect(x: safeX, y: safeY, width: safeWidth, height: safeHeight)
    }
}

struct MeasureRegion: Codable, Equatable, Hashable, Identifiable {
    var id: UUID
    var index: Int
    var bounds: NormalizedRect
    var timeSignature: TimeSignature?

    init(
        id: UUID = UUID(),
        index: Int,
        bounds: NormalizedRect,
        timeSignature: TimeSignature? = nil
    ) {
        self.id = id
        self.index = index
        self.bounds = bounds
        self.timeSignature = timeSignature
    }
}

struct ScorePage: Codable, Equatable, Hashable, Identifiable {
    var id: UUID
    var imageFileName: String
    var order: Int
    var rotationDegrees: Double
    var crop: NormalizedRect?
    var measures: [MeasureRegion]

    init(
        id: UUID = UUID(),
        imageFileName: String,
        order: Int,
        rotationDegrees: Double = 0,
        crop: NormalizedRect? = nil,
        measures: [MeasureRegion] = []
    ) {
        self.id = id
        self.imageFileName = imageFileName
        self.order = order
        self.rotationDegrees = rotationDegrees
        self.crop = crop
        self.measures = measures
    }
}

struct ScoreDocument: Codable, Equatable, Identifiable {
    var id: UUID
    var title: String
    var defaultTimeSignature: TimeSignature
    var pages: [ScorePage]
    var createdAt: Date
    var updatedAt: Date
    var libraryOrder: Int?

    init(
        id: UUID = UUID(),
        title: String,
        defaultTimeSignature: TimeSignature = .fourFour,
        pages: [ScorePage] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        libraryOrder: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.defaultTimeSignature = defaultTimeSignature
        self.pages = pages
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.libraryOrder = libraryOrder
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case defaultTimeSignature
        case pages
        case createdAt
        case updatedAt
        case libraryOrder
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        defaultTimeSignature = try container.decode(TimeSignature.self, forKey: .defaultTimeSignature)
        pages = try container.decode([ScorePage].self, forKey: .pages)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        libraryOrder = try container.decodeIfPresent(Int.self, forKey: .libraryOrder)
    }

    var sortedPages: [ScorePage] {
        pages.sorted { $0.order < $1.order }
    }

    var totalMeasureCount: Int {
        pages.reduce(0) { $0 + $1.measures.count }
    }

    func pageIndex(containingMeasure measureIndex: Int) -> Int? {
        sortedPages.firstIndex { page in
            page.measures.contains { $0.index == measureIndex }
        }
    }

    func firstMeasureIndex(onPage pageIndex: Int) -> Int? {
        guard sortedPages.indices.contains(pageIndex) else { return nil }
        return sortedPages[pageIndex].measures.map(\.index).min()
    }

    func lastMeasureIndex(onPage pageIndex: Int) -> Int? {
        guard sortedPages.indices.contains(pageIndex) else { return nil }
        return sortedPages[pageIndex].measures.map(\.index).max()
    }

    func timeSignature(forMeasure measureIndex: Int) -> TimeSignature {
        for page in pages {
            if let measure = page.measures.first(where: { $0.index == measureIndex }) {
                return measure.timeSignature ?? defaultTimeSignature
            }
        }
        return defaultTimeSignature
    }

    func normalizedForStorage() -> ScoreDocument {
        var copy = self
        var nextMeasureIndex = 0
        var sorted = copy.sortedPages
        for pageOffset in sorted.indices {
            sorted[pageOffset].order = pageOffset
            sorted[pageOffset].measures.sort { left, right in
                let rowTolerance = 0.04
                if abs(left.bounds.y - right.bounds.y) > rowTolerance {
                    return left.bounds.y < right.bounds.y
                }
                return left.bounds.minX < right.bounds.minX
            }
            for measureOffset in sorted[pageOffset].measures.indices {
                sorted[pageOffset].measures[measureOffset].index = nextMeasureIndex
                sorted[pageOffset].measures[measureOffset].bounds = sorted[pageOffset].measures[measureOffset].bounds.clamped()
                nextMeasureIndex += 1
            }
        }
        copy.pages = sorted
        copy.updatedAt = Date()
        return copy
    }
}

struct TrackingState: Equatable {
    var isRunning: Bool = false
    var currentMeasureIndex: Int = 0
    var beatInMeasure: Double = 0
    var measureProgress: Double = 0
    var bpm: Double = 0
    var confidence: Double = 0
    var lastOnsetAt: TimeInterval?
    var status: String = "等待开始"
}

struct TempoEstimate: Equatable {
    var bpm: Double
    var confidence: Double
}

struct PageTurnController {
    static func shouldTurnPage(
        document: ScoreDocument,
        currentPageIndex: Int,
        currentMeasureIndex: Int,
        confidence: Double,
        minimumConfidence: Double = 0.35
    ) -> Bool {
        guard confidence >= minimumConfidence,
              currentPageIndex < document.sortedPages.count - 1,
              let lastMeasure = document.lastMeasureIndex(onPage: currentPageIndex)
        else {
            return false
        }
        return currentMeasureIndex >= lastMeasure
    }

    static func shouldAdvanceToNextScore(
        document: ScoreDocument,
        currentPageIndex: Int,
        currentMeasureIndex: Int,
        confidence: Double,
        minimumConfidence: Double = 0.35
    ) -> Bool {
        guard confidence >= minimumConfidence,
              currentPageIndex >= document.sortedPages.count - 1,
              let lastMeasure = document.lastMeasureIndex(onPage: currentPageIndex)
        else {
            return false
        }
        return currentMeasureIndex >= lastMeasure
    }
}

struct PerformanceQueue: Equatable {
    var documents: [ScoreDocument]
    private(set) var currentIndex: Int

    init(documents: [ScoreDocument], startDocumentID: UUID) {
        self.documents = documents.map { $0.normalizedForStorage() }
        currentIndex = self.documents.firstIndex { $0.id == startDocumentID } ?? 0
    }

    var currentDocument: ScoreDocument? {
        guard documents.indices.contains(currentIndex) else { return nil }
        return documents[currentIndex]
    }

    var hasNextScore: Bool {
        currentIndex < documents.count - 1
    }

    mutating func advanceToNextScore() -> ScoreDocument? {
        guard hasNextScore else { return nil }
        currentIndex += 1
        return currentDocument
    }
}
