import XCTest
import UIKit
@testable import PianoAutoPage

final class PianoAutoPageTests: XCTestCase {
    @MainActor
    func testDocumentListReorderPersistsAndNormalizesLibraryOrder() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PianoAutoPageTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }

        let imageData = try XCTUnwrap(makeJPEGData())
        let library = ScoreLibrary(documentsDirectory: directory)
        _ = try library.createDocument(title: "A", imageData: [imageData])
        _ = try library.createDocument(title: "B", imageData: [imageData])
        _ = try library.createDocument(title: "C", imageData: [imageData])

        XCTAssertEqual(library.documents.map(\.title), ["C", "B", "A"])

        library.moveDocuments(from: IndexSet(integer: 2), to: 0)

        XCTAssertEqual(library.documents.map(\.title), ["A", "C", "B"])
        XCTAssertEqual(library.documents.map(\.libraryOrder), [0, 1, 2])

        let reloaded = ScoreLibrary(documentsDirectory: directory)
        XCTAssertEqual(reloaded.documents.map(\.title), ["A", "C", "B"])
        XCTAssertEqual(reloaded.documents.map(\.libraryOrder), [0, 1, 2])
    }

    func testNormalizedDocumentAssignsLinearMeasureIndexes() {
        var document = makeDocument(pageMeasureCounts: [3, 2]).normalizedForStorage()
        document.pages[0].measures.reverse()

        let normalized = document.normalizedForStorage()
        let indexes = normalized.sortedPages.flatMap { $0.measures.map(\.index) }

        XCTAssertEqual(indexes, [0, 1, 2, 3, 4])
        XCTAssertEqual(normalized.firstMeasureIndex(onPage: 1), 3)
        XCTAssertEqual(normalized.lastMeasureIndex(onPage: 1), 4)
    }

    func testNormalizedDocumentOrdersMultiRowMeasuresTopToBottom() {
        let measures = [
            MeasureRegion(index: 0, bounds: NormalizedRect(x: 0.55, y: 0.50, width: 0.40, height: 0.25)),
            MeasureRegion(index: 0, bounds: NormalizedRect(x: 0.05, y: 0.50, width: 0.40, height: 0.25)),
            MeasureRegion(index: 0, bounds: NormalizedRect(x: 0.55, y: 0.10, width: 0.40, height: 0.25)),
            MeasureRegion(index: 0, bounds: NormalizedRect(x: 0.05, y: 0.10, width: 0.40, height: 0.25))
        ]
        let document = ScoreDocument(
            title: "Rows",
            pages: [ScorePage(imageFileName: "page.jpg", order: 0, measures: measures)]
        )

        let normalized = document.normalizedForStorage()
        let orderedBounds = normalized.sortedPages[0].measures.map(\.bounds)

        XCTAssertEqual(orderedBounds.map(\.y), [0.10, 0.10, 0.50, 0.50])
        XCTAssertEqual(orderedBounds.map(\.x), [0.05, 0.55, 0.05, 0.55])
        XCTAssertEqual(normalized.sortedPages[0].measures.map(\.index), [0, 1, 2, 3])
    }

    func testAutoMeasureDetectorFindsMeasuresInSyntheticScoreImage() throws {
        let image = makeSyntheticScoreImage()
        let measures = AutoMeasureDetector.detectMeasures(in: image)

        XCTAssertEqual(measures.count, 8)
        XCTAssertLessThan(measures[0].bounds.y, measures[4].bounds.y)
        XCTAssertEqual(measures.map(\.index), Array(0..<8))
    }

    func testPageTurnTriggersOnLastMeasureWithEnoughConfidence() {
        let document = makeDocument(pageMeasureCounts: [4, 4]).normalizedForStorage()

        XCTAssertFalse(PageTurnController.shouldTurnPage(
            document: document,
            currentPageIndex: 0,
            currentMeasureIndex: 2,
            confidence: 0.8
        ))

        XCTAssertTrue(PageTurnController.shouldTurnPage(
            document: document,
            currentPageIndex: 0,
            currentMeasureIndex: 3,
            confidence: 0.8
        ))
    }

    func testPageTurnDoesNotTriggerWithLowConfidence() {
        let document = makeDocument(pageMeasureCounts: [4, 4]).normalizedForStorage()

        XCTAssertFalse(PageTurnController.shouldTurnPage(
            document: document,
            currentPageIndex: 0,
            currentMeasureIndex: 3,
            confidence: 0.2
        ))

        XCTAssertFalse(PageTurnController.shouldAdvanceToNextScore(
            document: document,
            currentPageIndex: 1,
            currentMeasureIndex: 7,
            confidence: 0.2
        ))
    }

    func testPerformanceQueueAdvancesToNextScoreAndStopsAtEnd() {
        let first = makeDocument(title: "A", pageMeasureCounts: [2])
        let second = makeDocument(title: "B", pageMeasureCounts: [2])
        var queue = PerformanceQueue(documents: [first, second], startDocumentID: first.id)

        XCTAssertEqual(queue.currentDocument?.title, "A")
        XCTAssertTrue(queue.hasNextScore)

        let next = queue.advanceToNextScore()

        XCTAssertEqual(next?.title, "B")
        XCTAssertEqual(queue.currentDocument?.title, "B")
        XCTAssertFalse(queue.hasNextScore)
        XCTAssertNil(queue.advanceToNextScore())
    }

    func testPageTurnControllerAdvancesToNextScoreOnlyAtFinalPageFinalMeasure() {
        let document = makeDocument(pageMeasureCounts: [2, 2]).normalizedForStorage()

        XCTAssertFalse(PageTurnController.shouldAdvanceToNextScore(
            document: document,
            currentPageIndex: 0,
            currentMeasureIndex: 1,
            confidence: 0.9
        ))

        XCTAssertTrue(PageTurnController.shouldAdvanceToNextScore(
            document: document,
            currentPageIndex: 1,
            currentMeasureIndex: 3,
            confidence: 0.9
        ))
    }

    func testScoreFollowerAdvancesMeasuresByTimeSignature() {
        let document = makeDocument(pageMeasureCounts: [3]).normalizedForStorage()
        var follower = ScoreFollower()

        follower.configure(document: document, startPageIndex: 0)
        follower.start(clock: 0)

        var state = follower.update(
            clock: 0,
            tempo: TempoEstimate(bpm: 60, confidence: 0.8),
            onset: OnsetEvent(time: 0, strength: 0.8)
        )
        XCTAssertEqual(state.currentMeasureIndex, 0)

        for step in 1...16 {
            let clock = Double(step) * 0.25
            let isBeat = step % 4 == 0
            state = follower.update(
                clock: clock,
                tempo: isBeat ? TempoEstimate(bpm: 60, confidence: 0.8) : nil,
                onset: isBeat ? OnsetEvent(time: clock, strength: 0.8) : nil
            )
        }

        XCTAssertEqual(state.currentMeasureIndex, 1)
        XCTAssertEqual(state.beatInMeasure, 0, accuracy: 0.001)
        XCTAssertEqual(state.measureProgress, 0, accuracy: 0.001)
    }

    func testScoreFollowerReportsMeasureProgress() {
        let document = makeDocument(pageMeasureCounts: [3]).normalizedForStorage()
        var follower = ScoreFollower()

        follower.configure(document: document, startPageIndex: 0)
        follower.start(clock: 0)
        _ = follower.update(
            clock: 0,
            tempo: TempoEstimate(bpm: 60, confidence: 0.8),
            onset: OnsetEvent(time: 0, strength: 0.8)
        )

        let state = follower.update(clock: 0.5, tempo: nil, onset: nil)

        XCTAssertEqual(state.currentMeasureIndex, 0)
        XCTAssertGreaterThan(state.measureProgress, 0)
        XCTAssertLessThan(state.measureProgress, 1)
    }

    func testScoreFollowerHoldsPositionAfterPause() {
        let document = makeDocument(pageMeasureCounts: [3]).normalizedForStorage()
        var follower = ScoreFollower()

        follower.configure(document: document, startPageIndex: 0)
        follower.start(clock: 0)
        _ = follower.update(
            clock: 0,
            tempo: TempoEstimate(bpm: 120, confidence: 0.8),
            onset: OnsetEvent(time: 0, strength: 0.8)
        )
        let pausedState = follower.update(clock: 4.0, tempo: nil, onset: nil)

        XCTAssertEqual(pausedState.currentMeasureIndex, 0)
        XCTAssertLessThanOrEqual(pausedState.confidence, 0.25)
    }

    private func makeDocument(pageMeasureCounts: [Int]) -> ScoreDocument {
        makeDocument(title: "Test", pageMeasureCounts: pageMeasureCounts)
    }

    private func makeDocument(title: String, pageMeasureCounts: [Int]) -> ScoreDocument {
        let pages = pageMeasureCounts.enumerated().map { pageIndex, count in
            ScorePage(
                imageFileName: "page-\(pageIndex).jpg",
                order: pageIndex,
                measures: ScoreLibrary.equalMeasures(count: count)
            )
        }

        return ScoreDocument(
            title: title,
            defaultTimeSignature: .fourFour,
            pages: pages
        )
    }

    private func makeJPEGData() -> Data? {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20))
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            UIColor.black.setStroke()
            context.stroke(CGRect(x: 4, y: 4, width: 12, height: 12))
        }
        return image.jpegData(compressionQuality: 0.8)
    }

    private func makeSyntheticScoreImage() -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600))
        return renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))

            UIColor.black.setStroke()
            context.cgContext.setLineWidth(2)
            for baseY in [100.0, 330.0] {
                for line in 0..<5 {
                    let y = baseY + Double(line) * 8
                    context.cgContext.move(to: CGPoint(x: 50, y: y))
                    context.cgContext.addLine(to: CGPoint(x: 750, y: y))
                    context.cgContext.strokePath()
                }

                for x in [50.0, 225.0, 400.0, 575.0, 750.0] {
                    context.cgContext.move(to: CGPoint(x: x, y: baseY))
                    context.cgContext.addLine(to: CGPoint(x: x, y: baseY + 32))
                    context.cgContext.strokePath()
                }
            }
        }
    }
}
