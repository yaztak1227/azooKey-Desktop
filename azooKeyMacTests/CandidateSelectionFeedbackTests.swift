import Core
import KanaKanjiConverterModuleWithDefaultDictionary
import XCTest

@testable import azooKeyMac

@MainActor
final class CandidateSelectionFeedbackTests: XCTestCase {
    private final class DelegateSpy: CandidatesViewControllerDelegate {
        var selectedRows: [Int] = []

        func candidateSubmitted() {}

        func candidateSelectionChanged(_ row: Int) {
            selectedRows.append(row)
        }
    }

    func testPageNavigationMovesTenCandidatesAndUpdatesNumberShortcuts() {
        let controller = CandidatesViewController()
        _ = controller.view
        controller.updateCandidatePresentations(
            (1...21).map {
                CandidatePresentation(candidate: Candidate(text: "候補\($0)", value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: []))
            },
            selectionIndex: 2,
            cursorLocation: .zero
        )

        XCTAssertEqual(controller.selectCandidatePage(1), 12)
        XCTAssertEqual(controller.getSelectedCandidate()?.text, "候補13")
        XCTAssertEqual(controller.getNumberCandidate(num: 1), 10)
        XCTAssertEqual(controller.getNumberCandidate(num: 9), 18)
        XCTAssertEqual(controller.getNumberCandidate(num: 0), 19)

        XCTAssertEqual(controller.selectCandidatePage(-1), 2)
        XCTAssertEqual(controller.getSelectedCandidate()?.text, "候補3")
        XCTAssertEqual(controller.getNumberCandidate(num: 1), 0)
    }

    func testPageNavigationStopsAtTheFirstAndLastCandidates() {
        let controller = CandidatesViewController()
        _ = controller.view
        controller.updateCandidatePresentations(
            (1...12).map {
                CandidatePresentation(candidate: Candidate(text: "候補\($0)", value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: []))
            },
            selectionIndex: 0,
            cursorLocation: .zero
        )

        XCTAssertEqual(controller.selectCandidatePage(-1), 0)
        XCTAssertEqual(controller.getSelectedCandidate()?.text, "候補1")
        XCTAssertEqual(controller.selectCandidatePage(1), 10)
        XCTAssertEqual(controller.selectCandidatePage(1), 10)
        controller.selectNextCandidate()
        XCTAssertEqual(controller.getSelectedCandidate()?.text, "候補12")
        XCTAssertEqual(controller.getNumberCandidate(num: 1), 10)
        XCTAssertNil(controller.getNumberCandidate(num: 9))
        XCTAssertNil(controller.getNumberCandidate(num: 0))
    }

    func testMovingPastLastVisibleCandidateShowsNextNumberedPage() {
        let controller = CandidatesViewController()
        controller.showCandidateIndex = true
        _ = controller.view
        controller.updateCandidatePresentations(
            (1...21).map {
                CandidatePresentation(candidate: Candidate(text: "候補\($0)", value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: []))
            },
            selectionIndex: 9,
            cursorLocation: .zero
        )
        let lastCell = CandidateTableCellView(frame: .zero)
        controller.configureCellView(lastCell, forRow: 9)
        XCTAssertTrue(lastCell.candidateTextField.stringValue.hasPrefix("0. "))

        controller.selectNextCandidate()
        XCTAssertEqual(controller.currentSelectedRow, 10)
        XCTAssertEqual(controller.getNumberCandidate(num: 1), 10)
        XCTAssertEqual(controller.getNumberCandidate(num: 0), 19)
        let firstCell = CandidateTableCellView(frame: .zero)
        controller.configureCellView(firstCell, forRow: 10)
        XCTAssertTrue(firstCell.candidateTextField.stringValue.hasPrefix("1. "))
    }

    func testRenderingSelectionDoesNotNotifySelectionDelegate() {
        let controller = CandidatesViewController()
        let delegate = DelegateSpy()
        controller.delegate = delegate
        _ = controller.view

        controller.updateCandidatePresentations(
            [
                CandidatePresentation(candidate: Candidate(text: "候補1", value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: [])),
                CandidatePresentation(candidate: Candidate(text: "候補2", value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: []))
            ],
            selectionIndex: 1,
            cursorLocation: .zero
        )

        XCTAssertEqual(controller.currentSelectedRow, 1)
        XCTAssertEqual(delegate.selectedRows, [], "描画による選択更新をユーザー操作として通知してはいけない")
    }

    func testUserDrivenSelectionNotifiesSelectionDelegateOnce() {
        let controller = CandidatesViewController()
        let delegate = DelegateSpy()
        controller.delegate = delegate
        _ = controller.view
        controller.updateCandidatePresentations(
            [
                CandidatePresentation(candidate: Candidate(text: "候補1", value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: [])),
                CandidatePresentation(candidate: Candidate(text: "候補2", value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: []))
            ],
            selectionIndex: 0,
            cursorLocation: .zero
        )

        controller.selectNextCandidate()

        XCTAssertEqual(controller.currentSelectedRow, 1)
        XCTAssertEqual(delegate.selectedRows, [1])
    }
}
