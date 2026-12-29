import Cocoa
import Core
import KanaKanjiConverterModule

protocol CandidatesViewControllerDelegate: AnyObject {
    func candidateSubmitted()
    func candidateSelectionChanged(_ row: Int)
    func candidateClicked(_ row: Int)
    func candidatePageRequested(_ delta: Int)
}

extension CandidatesViewControllerDelegate {
    func candidateClicked(_ row: Int) {}
    func candidatePageRequested(_ delta: Int) {}
}

class CandidatesViewController: BaseCandidateViewController {
    weak var delegate: (any CandidatesViewControllerDelegate)?
    private(set) var page = CandidatePage(count: 0, selection: 0)
    var showCandidateIndex = false
    var allowsPageScroll = false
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

    override func loadView() {
        super.loadView()
        self.footerTextField.isHidden = true
        if let table = self.tableView as? CandidateTableView {
            table.onRowClick = { [weak self] row in
                guard let self, self.showCandidateIndex, self.candidates.indices.contains(row),
                      self.view.window?.isVisible == true else { return }
                self.delegate?.candidateClicked(self.page.range.lowerBound + row)
            }
            table.onPageScroll = { [weak self] delta in
                guard let self, self.allowsPageScroll, self.page.pageCount > 1,
                      self.view.window?.isVisible == true else { return }
                self.delegate?.candidatePageRequested(delta)
            }
        }
    }

    override func updateCandidatePresentations(_ candidates: [CandidatePresentation], selectionIndex: Int?, cursorLocation: CGPoint) {
        self.page = CandidatePage(count: candidates.count, selection: selectionIndex ?? 0)
        let pageCandidates = Array(candidates[page.range])
        let localSelection = selectionIndex.flatMap { page.range.contains($0) ? $0 - page.range.lowerBound : nil }
        self.footerHeightConstraint.constant = allowsPageScroll ? 24 : 0
        self.footerTextField.isHidden = !allowsPageScroll
        self.footerTextField.stringValue = "\(page.pageNumber) / \(page.pageCount) ページ  ·  全 \(candidates.count) 件"
        super.updateCandidatePresentations(
            pageCandidates,
            selectionIndex: localSelection,
            cursorLocation: cursorLocation
        )
    }

    override internal func updateSelectionCallback(_ row: Int, notifySelectionChange: Bool) {
        if notifySelectionChange {
            delegate?.candidateSelectionChanged(page.range.lowerBound + row)
        }
    }

    override internal func configureCellView(_ cell: CandidateTableCellView, forRow row: Int) {
        let candidate = self.candidates[row].candidate
        let annotationText = self.annotation(self.candidates[row])
        cell.toolTip = self.candidates[row].displayContext.dictionaryComment
        let displayIndex = row + 1
        let shortcut = displayIndex == 10 ? 0 : displayIndex
        let displayText: String

        if self.showCandidateIndex {
            displayText = "\(shortcut). " + candidate.text
        } else {
            displayText = candidate.text
        }

        // 数字部分と候補部分を別々に設定
        let attributedString = NSMutableAttributedString(string: displayText)
        let numberRange = (displayText as NSString).range(of: "\(shortcut).")

        if self.showCandidateIndex && numberRange.location != NSNotFound {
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

    func hide() {
        self.detailsHidden = false
        self.detailsPane?.dismiss()
        self.currentSelectedRow = -1
        self.page = CandidatePage(count: 0, selection: 0)
    }

    override var numberOfVisibleRows: Int {
        self.tableView.numberOfRows
    }

    override func getWindowWidth(maxContentWidth: CGFloat) -> CGFloat {
        let notes = candidates.compactMap { annotation($0) }
        let extra = notes.isEmpty ? 0 : getMaxTextWidth(candidates: notes, font: .systemFont(ofSize: 12)) + 16
        return max(190, maxContentWidth + (showCandidateIndex ? 48 : 24) + extra)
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
