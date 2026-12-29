import AppKit
import Core
import KanaKanjiConverterModuleWithDefaultDictionary
import XCTest

@testable import azooKeyMac

@MainActor
final class CandidateSelectionFeedbackTests: XCTestCase {
    private final class DelegateSpy: CandidatesViewControllerDelegate {
        var selectedRows: [Int] = []
        var clickedRows: [Int] = []

        func candidateSubmitted() {}

        func candidateSelectionChanged(_ row: Int) {
            selectedRows.append(row)
        }

        func candidateClicked(_ row: Int) {
            clickedRows.append(row)
        }
    }

    private final class CandidateWindowStub: NSWindow {
        var reportsVisible = false

        override var isVisible: Bool { reportsVisible }
    }

    func testDetailMarkdownIsStyledWithoutActiveLinks() throws {
        let rich = DictionaryMarkdown.render("""
        # 見出し
        - **重要** と *強調*
        > 引用
        ~~~
        **そのまま**
        ~~~
        [参照](https://example.com)
        """)
        XCTAssertEqual(rich.string, "見出し\n•  重要 と 強調\n│ 引用\n**そのまま**\n参照")
        func font(_ word: String) throws -> NSFont {
            let location = (rich.string as NSString).range(of: word).location
            guard location != NSNotFound else { throw CocoaError(.formatting) }
            return try XCTUnwrap(rich.attribute(.font, at: location, effectiveRange: nil) as? NSFont)
        }
        XCTAssertGreaterThan(try font("見出し").pointSize, try font(" と ").pointSize)
        XCTAssertNotEqual(try font("重要"), try font(" と "))
        XCTAssertTrue(try font("そのまま").isFixedPitch)
        XCTAssertNil(rich.attribute(.link, at: rich.length - 1, effectiveRange: nil))
    }

    func testImportedMarkdownBesideRealConversionCandidates() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(), applicationDirectoryURL: url,
                                      containerURL: nil, context: .init(useZenzai: false))
        let markdown = """
        ## コーシー
        **フランスの数学者**　1789–1857

        - 解析学の基礎を築いた
        - 複素関数論の研究で知られる

        > 関連語　コーシー列、積分定理
        """
        let word = ImportedWord(reading: "こーしー", word: "Cauchy", hint: "数学者", details: markdown)
        _ = try CompiledUserDictionaryStore.update(memoryDirectoryURL: url, change: .replaceKotonoha([word]))
        let comments = try CompiledUserDictionaryStore.comments(memoryDirectoryURL: url)
        manager.reloadUserDictionary()
        manager.insertAtCursorPosition(word.reading, inputStyle: .direct)
        manager.enterCandidateSelection(from: .composing, inputStyle: .direct)
        guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
            return XCTFail("変換候補がありません")
        }
        let row = try XCTUnwrap(candidates.firstIndex { $0.text == word.word })
        manager.requestSelectingRow(row)
        let controller = CandidatesViewController()
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.borderless]
        defer { controller.hide(); window.orderOut(nil) }
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        controller.showCandidateIndex = true
        controller.updateCandidatePresentations(manager.makeCandidatePresentations(candidates, comments: comments),
                                                selectionIndex: row,
                                                cursorLocation: CGPoint(x: screen.minX + 90, y: screen.midY))
        window.orderFront(nil)
        controller.refreshDetailsPane()
        let pane = try XCTUnwrap(controller.detailsPane)
        XCTAssertTrue(pane.isVisible)
        let field = try XCTUnwrap(pane.scrollView.documentView as? NSTextField)
        XCTAssertEqual(field.stringValue, DictionaryMarkdown.render(markdown).string)
        XCTAssertEqual(controller.candidates[controller.currentSelectedRow].displayContext.dictionaryComment, word.hint)
        XCTAssertEqual(manager.commitMarkedText(inputState: .selecting, learn: false), word.word)
    }

    func testSidePanePlacementOnNarrowAndSecondaryScreens() {
        let screen = CGRect(x: -900, y: 20, width: 900, height: 600)
        for x in [-900, -570, -200] {
            let anchor = CGRect(x: x, y: 30, width: 200, height: 64)
            let panel = DictionaryDetailsPane.placement(beside: anchor, screen: screen, height: 320)
            XCTAssertTrue(screen.contains(panel))
            XCTAssertFalse(panel.intersects(anchor))
            XCTAssertEqual(panel.minY, screen.minY)
            if x == -200 {
                XCTAssertLessThan(panel.maxX, anchor.minX)
            } else {
                XCTAssertGreaterThan(panel.minX, anchor.maxX)
            }
        }
    }

    func testDetailsOnlyScrollAndReset() throws {
        let controller = CandidatesViewController()
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.borderless]
        defer { controller.hide(); window.orderOut(nil) }
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let candidate = Candidate(text: "青空", value: 0, composingCount: .surfaceCount(1), lastMid: 0, data: [])
        let items = ["## 空の色\n- **読み**　あおぞら\n" + String(repeating: "- 明細\n", count: 40), "## 次の候補", nil].map {
            CandidatePresentation(candidate: candidate, displayContext: .init(details: $0))
        }
        func select(_ index: Int, at x: CGFloat) {
            controller.updateCandidatePresentations(items, selectionIndex: index,
                                                    cursorLocation: CGPoint(x: x, y: screen.midY))
            window.orderFront(nil)
            controller.refreshDetailsPane()
        }
        select(0, at: screen.minX + 20)
        let pane = try XCTUnwrap(controller.detailsPane)
        let cell = CandidateTableCellView(frame: .zero)
        controller.configureCellView(cell, forRow: 0)
        XCTAssertEqual(cell.candidateAnnotationTextField.stringValue, "詳細")
        XCTAssertTrue(pane.isVisible)
        XCTAssertFalse(pane.canBecomeKey)
        XCTAssertTrue(pane.parent === window)
        XCTAssertGreaterThan(pane.frame.minX, window.frame.maxX)
        XCTAssertEqual(pane.frame.maxY, window.frame.maxY)
        let listSize = window.frame.size
        XCTAssertEqual(listSize.height, 3 * controller.tableView.rowHeight)
        let scroll = pane.scrollView
        XCTAssertEqual(scroll.contentView.bounds.minY, 0)
        controller.scrollComment(pages: 1)
        XCTAssertGreaterThan(scroll.contentView.bounds.minY, 0)
        controller.scrollComment(pages: -1)
        XCTAssertEqual(scroll.contentView.bounds.minY, 0)
        controller.scrollComment(pages: 1)
        select(1, at: screen.maxX - 10)
        XCTAssertLessThan(pane.frame.maxX, window.frame.minX)
        XCTAssertTrue(screen.contains(pane.frame))
        XCTAssertEqual((scroll.documentView as? NSTextField)?.stringValue, "次の候補")
        XCTAssertEqual(scroll.contentView.bounds.minY, 0)
        controller.toggleComment(close: true)
        controller.refreshDetailsPane()
        XCTAssertFalse(pane.isVisible)
        controller.toggleComment(close: false)
        controller.refreshDetailsPane()
        XCTAssertTrue(pane.isVisible)
        select(2, at: screen.maxX - 10)
        XCTAssertFalse(pane.isVisible)
        XCTAssertNil(pane.parent)
        XCTAssertEqual(window.frame.size, listSize)
        select(0, at: screen.minX + 20)
        controller.hide()
        XCTAssertFalse(pane.isVisible)
    }

    func testCommentFollowsSelectionAndClearsReusedCells() {
        let controller = CandidatesViewController()
        _ = controller.view
        let long = String(repeating: "辞書の詳しい説明です。", count: 12)
        let items = [long, "短い注釈", nil].map { comment in
            CandidatePresentation(candidate: Candidate(text: "候補", value: 0, composingCount: .surfaceCount(1),
                                                       lastMid: 0, data: []), displayContext: .init(dictionaryComment: comment, details: comment == long ? "## 紹介\n" + long : nil))
        }
        let cell = CandidateTableCellView(frame: .zero)
        func select(_ row: Int) {
            controller.updateCandidatePresentations(items, selectionIndex: row, cursorLocation: .zero)
            controller.configureCellView(cell, forRow: row)
        }
        select(0)
        XCTAssertEqual(controller.visibleDetails, "## 紹介\n" + long)
        XCTAssertTrue(cell.candidateAnnotationTextField.stringValue.hasSuffix("…"))
        XCTAssertEqual(cell.toolTip, long)
        controller.toggleComment(close: true)
        XCTAssertNil(controller.visibleDetails)
        controller.toggleComment(close: false)
        XCTAssertNotNil(controller.visibleDetails)
        select(1)
        XCTAssertNil(controller.visibleDetails)
        XCTAssertEqual(cell.candidateAnnotationTextField.stringValue, "短い注釈")
        controller.toggleComment(close: false)
        XCTAssertNil(controller.visibleDetails)
        select(2)
        XCTAssertNil(cell.toolTip)
        XCTAssertTrue(cell.candidateAnnotationTextField.isHidden)
        controller.hide()
        select(0)
        XCTAssertEqual(controller.visibleDetails, "## 紹介\n" + long)
    }

    func testRenderingPageUsesOnlyItsCandidatesAndNumbers() {
        let controller = CandidatesViewController()
        controller.showCandidateIndex = true
        controller.allowsPageScroll = true
        _ = controller.view
        let items = (1...22).map {
            CandidatePresentation(candidate: Candidate(text: "候補\($0)", value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: []))
        }
        let cell = CandidateTableCellView(frame: .zero)

        controller.updateCandidatePresentations(items, selectionIndex: 9, cursorLocation: .zero)
        XCTAssertEqual(controller.tableView.numberOfRows, 10)
        XCTAssertEqual(controller.tableView.selectedRow, 9)
        XCTAssertFalse(controller.footerTextField.isHidden)
        XCTAssertEqual(controller.footerTextField.stringValue, "1 / 3 ページ  ·  全 22 件")
        controller.configureCellView(cell, forRow: 9)
        XCTAssertEqual(cell.candidateTextField.stringValue, "0. 候補10")

        controller.updateCandidatePresentations(items, selectionIndex: 10, cursorLocation: .zero)
        XCTAssertEqual(controller.tableView.numberOfRows, 10)
        XCTAssertEqual(controller.tableView.selectedRow, 0)
        controller.configureCellView(cell, forRow: 0)
        XCTAssertEqual(cell.candidateTextField.stringValue, "1. 候補11")

        controller.updateCandidatePresentations(items, selectionIndex: 21, cursorLocation: .zero)
        XCTAssertEqual(controller.tableView.numberOfRows, 2)
        XCTAssertEqual(controller.tableView.selectedRow, 1)
        XCTAssertEqual(controller.footerTextField.stringValue, "3 / 3 ページ  ·  全 22 件")
        XCTAssertEqual(controller.candidates.map { $0.candidate.text }, ["候補21", "候補22"])
        controller.configureCellView(cell, forRow: 0)
        XCTAssertEqual(cell.candidateTextField.stringValue, "1. 候補21")
        controller.configureCellView(cell, forRow: 1)
        XCTAssertEqual(cell.candidateTextField.stringValue, "2. 候補22")

        controller.allowsPageScroll = false
        controller.updateCandidatePresentations(Array(items.prefix(1)), selectionIndex: 0, cursorLocation: .zero)
        XCTAssertTrue(controller.footerTextField.isHidden)
        XCTAssertEqual(controller.footerHeightConstraint.constant, 0)
    }

    func testClickOnSecondPageReportsAbsoluteRow() throws {
        let controller = CandidatesViewController()
        let delegate = DelegateSpy()
        controller.delegate = delegate
        controller.showCandidateIndex = true
        let window = CandidateWindowStub(contentRect: NSRect(x: 0, y: 0, width: 220, height: 100),
                                         styleMask: .borderless, backing: .buffered, defer: true)
        window.contentViewController = controller
        controller.updateCandidatePresentations(
            (1...12).map {
                CandidatePresentation(candidate: Candidate(text: "候補\($0)", value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: []))
            },
            selectionIndex: 10,
            cursorLocation: .zero
        )
        controller.view.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(controller.tableView)
        let rowBounds = table.rect(ofRow: 1)
        let location = table.convert(NSPoint(x: rowBounds.midX, y: rowBounds.midY), to: nil)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [],
                                                    timestamp: 1, windowNumber: 0, context: nil,
                                                    eventNumber: 0, clickCount: 1, pressure: 1))

        table.mouseDown(with: click)
        XCTAssertEqual(delegate.clickedRows, [])
        // Exercise the visibility check without ordering or focusing an NSWindow.
        window.reportsVisible = true
        table.mouseDown(with: click)
        window.reportsVisible = false
        XCTAssertEqual(delegate.clickedRows, [11])
        XCTAssertFalse(window.isKeyWindow)
    }

    func testTrackpadChangesPageOncePerGestureAndIgnoresMomentum() throws {
        let table = CandidateTableView(frame: .zero)
        var directions: [Int] = []
        table.onPageScroll = { directions.append($0) }

        func scroll(_ delta: Int32, phase: CGScrollPhase? = nil,
                    momentum: CGMomentumScrollPhase = .none, at time: UInt64) throws {
            let raw = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                            wheel1: delta, wheel2: 0, wheel3: 0))
            raw.timestamp = time
            raw.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
            raw.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue))
            let event = try XCTUnwrap(NSEvent(cgEvent: raw))
            if momentum != .none { XCTAssertFalse(event.momentumPhase.isEmpty) }
            table.scrollWheel(with: event)
        }

        try scroll(-120, phase: .began, at: 1_000_000_000)
        XCTAssertEqual(directions, [1])
        try scroll(-120, phase: .changed, at: 2_000_000_000)
        try scroll(0, phase: .ended, at: 3_000_000_000)
        try scroll(-120, momentum: .begin, at: 4_000_000_000)
        XCTAssertEqual(directions, [1])
        try scroll(120, phase: .began, at: 5_000_000_000)
        XCTAssertEqual(directions, [1, -1])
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

    func testUserDrivenSelectionNotifiesDelegateWithAbsoluteRow() {
        let controller = CandidatesViewController()
        let delegate = DelegateSpy()
        controller.delegate = delegate
        _ = controller.view
        controller.updateCandidatePresentations(
            (1...12).map {
                CandidatePresentation(candidate: Candidate(text: "候補\($0)", value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: []))
            },
            selectionIndex: 10,
            cursorLocation: .zero
        )

        controller.selectNextCandidate()

        XCTAssertEqual(controller.currentSelectedRow, 1)
        XCTAssertEqual(delegate.selectedRows, [11])
    }
}
