import Cocoa
import Core
import KanaKanjiConverterModule

protocol CandidatesViewControllerDelegate: AnyObject {
    func candidateSubmitted()
    func candidateSelectionChanged(_ row: Int)
}

class CandidatesViewController: BaseCandidateViewController {
    private static let pageSize = 10
    weak var delegate: (any CandidatesViewControllerDelegate)?
    private var showedRows: ClosedRange = 0...9
    var showCandidateIndex = false
    private var detailsHidden = false
    private(set) var detailsPane: DictionaryDetailsPane?

    var visibleDetails: String? {
        guard !detailsHidden, candidates.indices.contains(currentSelectedRow) else { return nil }
        return candidates[currentSelectedRow].displayContext.details
    }

    func toggleComment(close: Bool) {
        guard candidates.indices.contains(currentSelectedRow),
              candidates[currentSelectedRow].displayContext.details != nil else { return }
        detailsHidden = close || !detailsHidden
    }

    override func maximumWindowWidth(on screen: NSScreen) -> CGFloat {
        let width = screen.visibleFrame.width
        // 長い候補でも、左右のどちらかに詳細を置ける幅を確保する。
        return visibleDetails == nil ? width : max(width / 2, width - 460)
    }

    func refreshDetailsPane() {
        guard let markdown = visibleDetails, let window = view.window, window.isVisible,
              let screen = ScreenLookup.screen(containing: CGPoint(x: window.frame.midX, y: window.frame.midY),
                                               fallbackWindow: window) else {
            detailsPane?.dismiss()
            return
        }
        if detailsPane == nil { detailsPane = DictionaryDetailsPane() }
        detailsPane?.show(markdown: markdown, word: candidates[currentSelectedRow].candidate.text,
                          beside: window, screen: screen.visibleFrame)
    }

    func scrollComment(pages: Int) {
        detailsPane?.scroll(pages: pages)
    }

    private func annotation(_ item: CandidatePresentation) -> String? {
        if let label = item.displayContext.annotationText { return label }
        guard let text = item.displayContext.dictionaryComment else { return item.displayContext.details == nil ? nil : "詳細" }
        let prefix = text.prefix(while: { !$0.isNewline }).prefix(12)
        return String(prefix) + (prefix.count < text.count ? "…" : "")
    }

    override func updateCandidatePresentations(_ candidates: [CandidatePresentation], selectionIndex: Int?, cursorLocation: CGPoint) {
        self.showedRows = selectionIndex == nil ? 0...9 : self.showedRows
        super.updateCandidatePresentations(
            candidates,
            selectionIndex: selectionIndex,
            cursorLocation: cursorLocation
        )
    }

    override internal func updateSelectionCallback(_ row: Int, notifySelectionChange: Bool) {
        if notifySelectionChange {
            delegate?.candidateSelectionChanged(row)
        }

        if !self.showedRows.contains(row) {
            let firstRow = (row / Self.pageSize) * Self.pageSize
            self.showedRows = firstRow...(firstRow + Self.pageSize - 1)
            self.tableView.scrollRowToVisible(min(self.showedRows.upperBound, self.candidates.count - 1))
            self.tableView.scrollRowToVisible(firstRow)
        }
    }

    override internal func configureCellView(_ cell: CandidateTableCellView, forRow row: Int) {
        let candidate = self.candidates[row].candidate
        let annotationText = self.annotation(self.candidates[row])
        cell.toolTip = self.candidates[row].displayContext.dictionaryComment
        let isWithinShowedRows = self.showedRows.contains(row)
        let displayIndex = row - self.showedRows.lowerBound + 1 // showedRowsの下限からの相対的な位置
        let shortcut = displayIndex == 10 ? 0 : displayIndex
        let displayText: String

        if isWithinShowedRows && self.showCandidateIndex {
            displayText = "\(shortcut). " + candidate.text
        } else {
            displayText = candidate.text // showedRowsの範囲外では番号を付けない
        }

        // 数字部分と候補部分を別々に設定
        let attributedString = NSMutableAttributedString(string: displayText)
        let numberRange = (displayText as NSString).range(of: "\(shortcut).")

        if isWithinShowedRows && self.showCandidateIndex && numberRange.location != NSNotFound {
            attributedString.addAttributes([
                .font: NSFont.monospacedSystemFont(ofSize: 8, weight: .regular),
                .foregroundColor: currentSelectedRow == row ? NSColor.white : NSColor.gray,
                .baselineOffset: 2
            ], range: numberRange)
        }

        cell.candidateTextField.attributedStringValue = attributedString

        if let annotationText {
            let annotationString = NSAttributedString(
                string: annotationText,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12),
                    .foregroundColor: currentSelectedRow == row ? NSColor.white : NSColor.systemGray
                ]
            )
            cell.showCandidateAnnotationTextField(true)
            cell.candidateAnnotationTextField.attributedStringValue = annotationString
        } else {
            cell.showCandidateAnnotationTextField(false)
            cell.candidateAnnotationTextField.stringValue = ""
        }
    }

    func selectCandidatePage(_ count: Int) -> Int? {
        guard !self.candidates.isEmpty else {
            return nil
        }
        let lastPage = ((self.candidates.count - 1) / Self.pageSize) * Self.pageSize
        let firstRow = min(max(0, self.showedRows.lowerBound + count * Self.pageSize), lastPage)
        let position = max(0, self.currentSelectedRow - self.showedRows.lowerBound)
        let row = min(firstRow + position, self.candidates.count - 1)
        guard row != self.currentSelectedRow else {
            return row
        }
        self.showedRows = firstRow...(firstRow + Self.pageSize - 1)
        self.tableView.scrollRowToVisible(min(self.showedRows.upperBound, self.candidates.count - 1))
        self.tableView.scrollRowToVisible(self.showedRows.lowerBound)
        self.updateSelection(to: row, notifySelectionChange: false)
        return row
    }

    func getNumberCandidate(num: Int) -> Int? {
        guard (0...9).contains(num) else { return nil }
        let row = self.showedRows.lowerBound + (num == 0 ? 9 : num - 1)
        return self.candidates.indices.contains(row) ? row : nil
    }

    func hide() {
        self.detailsHidden = false
        self.detailsPane?.dismiss()
        self.currentSelectedRow = -1
        self.showedRows = 0...9
    }

    override var numberOfVisibleRows: Int {
        min(Self.pageSize, self.tableView.numberOfRows)
    }

    override func getWindowWidth(maxContentWidth: CGFloat) -> CGFloat {
        let notes = candidates.compactMap { annotation($0) }
        let extra = notes.isEmpty ? 0 : getMaxTextWidth(candidates: notes, font: .systemFont(ofSize: 12)) + 16
        return maxContentWidth + (showCandidateIndex ? 48 : 24) + extra
    }
}

class PredictionCandidatesViewController: BaseCandidateViewController {
    private let prefixTabStop: CGFloat = 24
    private let prefixSymbolName = "arrow.forward.to.line.compact"
    private let prefixFontSize: CGFloat = 12

    override var numberOfVisibleRows: Int {
        min(3, self.tableView.numberOfRows)
    }

    override internal func configureCellView(_ cell: CandidateTableCellView, forRow row: Int) {
        let candidateText = candidates[row].candidate.text
        let attributedString = NSMutableAttributedString()

        let isSelected = currentSelectedRow == row
        let candidateColor = isSelected ? NSColor.white : NSColor.labelColor

        if let symbol = NSImage(systemSymbolName: prefixSymbolName, accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: prefixFontSize, weight: .regular)
            let configured = symbol.withSymbolConfiguration(config) ?? symbol
            let attachment = NSTextAttachment()
            attachment.image = configured
            attachment.bounds = NSRect(x: 0, y: -2, width: prefixFontSize + 2, height: prefixFontSize + 2)
            attributedString.append(NSAttributedString(attachment: attachment))
        }
        attributedString.append(NSAttributedString(string: "\t"))
        let candidateAttributed = NSAttributedString(
            string: candidateText,
            attributes: [
                .font: NSFont.systemFont(ofSize: 18),
                .foregroundColor: candidateColor
            ]
        )
        attributedString.append(candidateAttributed)

        let fullRange = NSRange(location: 0, length: attributedString.length)

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.tabStops = [
            NSTextTab(textAlignment: .left, location: prefixTabStop, options: [:])
        ]
        paragraphStyle.defaultTabInterval = prefixTabStop
        attributedString.addAttribute(.paragraphStyle, value: paragraphStyle, range: fullRange)

        cell.candidateTextField.attributedStringValue = attributedString
    }

    override func getWindowWidth(maxContentWidth: CGFloat) -> CGFloat {
        maxContentWidth + prefixTabStop + 20
    }
}
