import XCTest
@testable import PianoAutoPage

final class PianoAutoPageTests: XCTestCase {
    func testNormalizedDocumentAssignsLinearMeasureIndexes() {
        var document = makeDocument(pageMeasureCounts: [3, 2]).normalizedForStorage()
        document.pages[0].measures.reverse()

        let normalized = document.normalizedForStorage()
        let indexes = normalized.sortedPages.flatMap { $0.measures.map(\.index) }

        XCTAssertEqual(indexes, [0, 1, 2, 3, 4])
        XCTAssertEqual(normalized.firstMeasureIndex(onPage: 1), 3)
        XCTAssertEqual(normalized.lastMeasureIndex(onPage: 1), 4)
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
        let pages = pageMeasureCounts.enumerated().map { pageIndex, count in
            ScorePage(
                imageFileName: "page-\(pageIndex).jpg",
                order: pageIndex,
                measures: ScoreLibrary.equalMeasures(count: count)
            )
        }

        return ScoreDocument(
            title: "Test",
            defaultTimeSignature: .fourFour,
            pages: pages
        )
    }
}
