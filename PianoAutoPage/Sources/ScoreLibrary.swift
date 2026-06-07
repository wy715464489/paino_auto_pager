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

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        load()
    }

    var documentsDirectory: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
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
                    measures: ScoreLibrary.equalMeasures(count: 4)
                )
            )
        }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let document = ScoreDocument(
            id: documentID,
            title: trimmedTitle.isEmpty ? "未命名乐谱" : trimmedTitle,
            pages: pages
        ).normalizedForStorage()

        documents.insert(document, at: 0)
        try save()
        return document
    }

    func update(_ document: ScoreDocument) throws {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else {
            throw ScoreLibraryError.documentNotFound
        }
        documents[index] = document.normalizedForStorage()
        documents.sort { $0.updatedAt > $1.updatedAt }
        try save()
    }

    func delete(_ document: ScoreDocument) {
        documents.removeAll { $0.id == document.id }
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

    private func load() {
        do {
            guard fileManager.fileExists(atPath: libraryURL.path) else {
                documents = []
                return
            }
            let data = try Data(contentsOf: libraryURL)
            documents = try decoder.decode([ScoreDocument].self, from: data)
                .map { $0.normalizedForStorage() }
                .sorted { $0.updatedAt > $1.updatedAt }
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
}
