@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
private func preview(_ reading: String, style: InputStyle = .direct) -> SegmentsManager {
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(),
                                  applicationDirectoryURL: FileManager.default.temporaryDirectory,
                                  containerURL: nil, context: .init(useZenzai: false))
    manager.insertAtCursorPosition(reading, inputStyle: style)
    manager.insertCompositionSeparator(inputStyle: style)
    manager.beginATOKClauses()
    manager.requestSetCandidateWindowState(visible: false)
    return manager
}

private func marked(_ manager: SegmentsManager, _ state: InputState = .previewing) -> String {
    manager.getCurrentMarkedText(inputState: state).map(\.content).joined()
}

@MainActor
private func select(_ text: String, in manager: SegmentsManager) throws {
    manager.enterCandidateSelection(from: .previewing, inputStyle: .direct, atok: true)
    guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
        Issue.record("候補が表示されません")
        return
    }
    let index = try #require(candidates.firstIndex { $0.text == text })
    manager.requestSelectingRow(index)
}

@MainActor
@Test func atokMiddleChoiceSurvivesMovingAndCommitsWholeSentence() throws {
    let manager = preview("ことしはじめてのこうかいはせいこうだった")
    let before = marked(manager)
    #expect(!manager.moveClause(-1))
    #expect(manager.moveClause(1))
    #expect(manager.moveClause(1))
    #expect(marked(manager) == before)
    try select("航海は", in: manager)
    let expected = "今年初めての航海は成功だった"
    #expect(marked(manager, .selecting) == expected)
    #expect(manager.moveClause(1))
    #expect(!manager.moveClause(1))
    #expect(manager.moveClause(-1))
    #expect(manager.previewCandidate?.text == "航海は")
    #expect(manager.moveClause(.min))
    #expect(manager.focusedClauseOffset == 0)
    #expect(manager.moveClause(.max))
    #expect(marked(manager) == expected)
    #expect(manager.moveClause(-1))
    try select("航海は", in: manager)
    let parts = manager.getCurrentMarkedText(inputState: .selecting)
    #expect(parts.map(\.focus) == [.unfocused, .focused, .unfocused])
    #expect(parts.selectionRange.location == "今年初めての航海は".utf16.count)
    #expect(manager.commitMarkedText(inputState: .selecting, learn: false) == expected)
    #expect(manager.isEmpty)
    #expect(manager.focusedClauseOffset == 0)
}

@MainActor
@Test func atokPartialCommitRetainsLaterSelections() throws {
    let manager = preview("きょうはいいてんきです")
    #expect(manager.moveClause(.max))
    try select("転機です", in: manager)
    #expect(manager.moveClause(-1))
    try select("良い", in: manager)
    let prefix = try #require(manager.firstClauseToCommit(in: .selecting))
    #expect(prefix.text == "今日は良い")
    manager.prefixCandidateCommited(prefix, leftSideContext: "")
    #expect(manager.convertTarget == "てんきです")
    #expect(marked(manager) == "転機です")
    #expect(manager.commitMarkedText(inputState: .previewing, learn: false) == "転機です")
    #expect(manager.isEmpty)
}

@MainActor
@Test func atokBoundaryEditConvertsRemainingTextAndRestoresReading() throws {
    let reading = "きょうはきものをとどけた"
    let manager = preview(reading)
    manager.editSegment(count: -1, atok: true)
    let parts = manager.getCurrentMarkedText(inputState: .selecting).map(\.content)
    #expect(parts.first == "")
    #expect(parts.last?.hasSuffix("届けた") == true)
    #expect(manager.convertTarget == reading)
    #expect(manager.moveClause(1))
    manager.editSegment(count: -1, atok: true)
    #expect(manager.focusedClauseOffset > 0)
    manager.cancelConversion()
    #expect(marked(manager, .composing) == reading)
    #expect(manager.focusedClauseOffset == 0)
    #expect(!manager.moveClause(1))
}

@MainActor
@Test func atokFocusedF10UsesOriginalKeysAndKeepsNeighbors() {
    let style = InputStyle.mapped(id: .defaultRomanToKana)
    let manager = preview("watashihagakkouniikimasu", style: style)
    #expect(manager.moveClause(1))
    let state = manager.postConvert(.ten, from: .previewing, inputStyle: style)
    #expect(marked(manager, state) == "私はgakkouni行きます")
    #expect(manager.moveClause(1))
    #expect(manager.commitMarkedText(inputState: .previewing, learn: false) == "私はgakkouni行きます")
}

@Test func atokLearnedPhraseUsesMatchingAlternativeBoundaries() {
    let entries = [("今日は", "キョウハ"), ("良い", "イイ"), ("天気です", "テンキデス")]
    let data = entries.map { DicdataElement(word: $0.0, ruby: $0.1, cid: CIDData.一般名詞.cid, mid: 501, value: 0) }
    let other = Candidate(text: "今日は良い天気です", value: 0, composingCount: .surfaceCount(11), lastMid: 501, data: data)
    let learned = Candidate(text: "今日はいい天気です", value: 0, composingCount: .surfaceCount(11), lastMid: 501, data: [
        .init(word: "今日はいい天気です", ruby: "キョウハイイテンキデス", cid: CIDData.一般名詞.cid, mid: 501, value: 0, metadata: .isLearned)
    ])
    let parts = ATOKClauses.restoringBoundaries(of: learned, reading: "きょうはいいてんきです", alternatives: [other])
    #expect(parts.map(\.choice.text) == ["今日は", "いい", "天気です"])
    #expect(parts.map(\.reading).joined() == "きょうはいいてんきです")
    #expect(ATOKClauses.restoringBoundaries(of: learned, reading: "べつ", alternatives: [other]).count == 1)
}
