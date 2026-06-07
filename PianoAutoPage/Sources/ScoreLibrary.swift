import Foundation
import UIKit

enum ScoreLibraryError: LocalizedError {
    case noImagesSelected
    case imageConversionFailed
    case documentNotFound

    var errorDescription: String? {
        switch self {
        case .noImagesSelected:
            return "请选择至少一张乐谱图片。"
        case .imageConversionFailed:
            return "图片无法转换为本地乐谱文件。"
        case .documentNotFound:
            return "找不到这份乐谱。"
        }
    }
}

@MainActor
final class ScoreLibrary: ObservableObject {
    @Published private(set) var documents: [ScoreDocument] = []
    @Published var lastError: String?

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let fileManager: FileManager
    private let documentsDirectoryURL: URL

    init(fileManager: FileManager = .default, documentsDirectory: URL? = nil) {
        self.fileManager = fileManager
        documentsDirectoryURL = documentsDirectory ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        load()
    }

    var documentsDirectory: URL {
        documentsDirectoryURL
    }

    private var libraryURL: URL {
        documentsDirectory.appendingPathComponent("score-library.json")
    }

    private var assetRootURL: URL {
        documentsDirectory.appendingPathComponent("ScoreAssets", isDirectory: true)
    }

    func imageURL(for page: ScorePage) -> URL {
        documentsDirectory.appendingPathComponent(page.imageFileName)
    }

    func createDocument(title: String, imageData: [Data]) throws -> ScoreDocument {
        guard !imageData.isEmpty else { throw ScoreLibraryError.noImagesSelected }

        let documentID = UUID()
        let folderURL = assetRootURL.appendingPathComponent(documentID.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)

        var pages: [ScorePage] = []
        for (offset, data) in imageData.enumerated() {
            guard let image = UIImage(data: data),
                  let jpegData = image.jpegData(compressionQuality: 0.92)
            else {
                throw ScoreLibraryError.imageConversionFailed
            }

            let fileName = "page-\(offset + 1).jpg"
            let relativePath = "ScoreAssets/\(documentID.uuidString)/\(fileName)"
            let fileURL = documentsDirectory.appendingPathComponent(relativePath)
            try jpegData.write(to: fileURL, options: .atomic)

            pages.append(
                ScorePage(
                    imageFileName: relativePath,
                    order: offset,
                    measures: AutoMeasureDetector.detectMeasures(in: image)
                )
            )
        }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let document = ScoreDocument(
            id: documentID,
            title: trimmedTitle.isEmpty ? "未命名乐谱" : trimmedTitle,
            pages: pages,
            libraryOrder: 0
        ).normalizedForStorage()

        documents = documents.enumerated().map { offset, item in
            var copy = item
            copy.libraryOrder = offset + 1
            return copy
        }
        documents.insert(document, at: 0)
        normalizeLibraryOrder()
        try save()
        return document
    }

    func update(_ document: ScoreDocument) throws {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else {
            throw ScoreLibraryError.documentNotFound
        }
        var updated = document.normalizedForStorage()
        updated.libraryOrder = documents[index].libraryOrder
        documents[index] = updated
        sortDocuments()
        try save()
    }

    func autoPrepareForPerformance(documentID: UUID) throws -> ScoreDocument {
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else {
            throw ScoreLibraryError.documentNotFound
        }

        var document = documents[index]
        var pages = document.sortedPages
        for pageIndex in pages.indices {
            let url = imageURL(for: pages[pageIndex])
            if let image = UIImage(contentsOfFile: url.path) {
                pages[pageIndex].measures = AutoMeasureDetector.detectMeasures(in: image)
            }
        }

        document.pages = pages
        document = document.normalizedForStorage()
        document.libraryOrder = documents[index].libraryOrder
        documents[index] = document
        sortDocuments()
        try save()
        return document
    }

    func delete(_ document: ScoreDocument) {
        documents.removeAll { $0.id == document.id }
        normalizeLibraryOrder()
        let folderURL = assetRootURL.appendingPathComponent(document.id.uuidString, isDirectory: true)
        try? fileManager.removeItem(at: folderURL)
        do {
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func refresh() {
        load()
    }

    func moveDocuments(from source: IndexSet, to destination: Int) {
        let sourceIndexes = Set(source)
        let moving = source.sorted().compactMap { index in
            documents.indices.contains(index) ? documents[index] : nil
        }
        guard !moving.isEmpty else { return }

        var remaining = documents.enumerated()
            .filter { !sourceIndexes.contains($0.offset) }
            .map(\.element)
        let removedBeforeDestination = source.filter { $0 < destination }.count
        let insertionIndex = min(max(destination - removedBeforeDestination, 0), remaining.count)
        remaining.insert(contentsOf: moving, at: insertionIndex)
        documents = remaining
        assignLibraryOrderFromCurrentOrder()
        do {
            try save()
        } catch {
            lastError = error.localizedDescription
        }
    }

    nonisolated static func equalMeasures(count: Int) -> [MeasureRegion] {
        let safeCount = max(count, 1)
        return (0..<safeCount).map { index in
            let width = 1.0 / Double(safeCount)
            return MeasureRegion(
                index: index,
                bounds: NormalizedRect(
                    x: Double(index) * width,
                    y: 0,
                    width: width,
                    height: 1
                )
            )
        }
    }

    nonisolated static func gridMeasures(rowCount: Int, measuresPerRow: Int) -> [MeasureRegion] {
        let safeRows = min(max(rowCount, 1), 8)
        let safeMeasuresPerRow = min(max(measuresPerRow, 1), 12)
        let topMargin = 0.07
        let bottomMargin = 0.07
        let sideMargin = 0.04
        let rowGap = safeRows > 1 ? 0.035 : 0
        let usableHeight = 1 - topMargin - bottomMargin - (Double(safeRows - 1) * rowGap)
        let rowHeight = max(usableHeight / Double(safeRows), 0.04)
        let measureWidth = (1 - sideMargin * 2) / Double(safeMeasuresPerRow)

        var regions: [MeasureRegion] = []
        regions.reserveCapacity(safeRows * safeMeasuresPerRow)

        for row in 0..<safeRows {
            for column in 0..<safeMeasuresPerRow {
                let index = row * safeMeasuresPerRow + column
                regions.append(
                    MeasureRegion(
                        index: index,
                        bounds: NormalizedRect(
                            x: sideMargin + Double(column) * measureWidth,
                            y: topMargin + Double(row) * (rowHeight + rowGap),
                            width: measureWidth,
                            height: rowHeight
                        )
                    )
                )
            }
        }

        return regions
    }

    private func load() {
        do {
            guard fileManager.fileExists(atPath: libraryURL.path) else {
                documents = []
                return
            }
            let data = try Data(contentsOf: libraryURL)
            documents = try decoder.decode([ScoreDocument].self, from: data)
                .map { $0.normalizedForStorage() }
                .sorted { left, right in
                    let leftOrder = left.libraryOrder ?? Int.max
                    let rightOrder = right.libraryOrder ?? Int.max
                    if leftOrder == rightOrder {
                        return left.updatedAt > right.updatedAt
                    }
                    return leftOrder < rightOrder
                }
            normalizeLibraryOrder()
        } catch {
            documents = []
            lastError = error.localizedDescription
        }
    }

    private func save() throws {
        try fileManager.createDirectory(at: assetRootURL, withIntermediateDirectories: true)
        let data = try encoder.encode(documents)
        try data.write(to: libraryURL, options: .atomic)
    }

    private func sortDocuments() {
        documents.sort { left, right in
            let leftOrder = left.libraryOrder ?? Int.max
            let rightOrder = right.libraryOrder ?? Int.max
            if leftOrder == rightOrder {
                return left.updatedAt > right.updatedAt
            }
            return leftOrder < rightOrder
        }
    }

    private func normalizeLibraryOrder() {
        sortDocuments()
        assignLibraryOrderFromCurrentOrder()
    }

    private func assignLibraryOrderFromCurrentOrder() {
        for index in documents.indices {
            documents[index].libraryOrder = index
        }
    }
}
