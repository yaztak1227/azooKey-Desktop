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

@Test func atokBoundaryRecoveryKeepsExistingClauseAndOnlySplitsLearnedPhrase() {
    func candidate(_ entries: [(String, String)], learned: String? = nil) -> Candidate {
        let data = entries.map { word, ruby in
            DicdataElement(word: word, ruby: ruby, cid: CIDData.一般名詞.cid, mid: 501, value: 0,
                           metadata: word == learned ? .isLearned : [])
        }
        return Candidate(text: data.map(\.word).joined(), value: 0,
                         composingCount: .surfaceCount(data.map(\.ruby).joined().count), lastMid: 501, data: data)
    }
    let reading = "しんかんせんいいてんきでした"
    let original = candidate([("新幹線", "シンカンセン"), ("いい天気でした", "イイテンキデシタ")], learned: "いい天気でした")
    let crossingBoundary = candidate([("新", "シン"), ("幹線いい", "カンセンイイ"), ("天気でした", "テンキデシタ")])
    let extraSplit = candidate([("新", "シン"), ("幹線", "カンセン"), ("いい", "イイ"), ("天気でした", "テンキデシタ")])
    let unchanged = ATOKClauses.restoringBoundaries(of: original, reading: reading, alternatives: [crossingBoundary])
    #expect(unchanged.map(\.choice.text) == ["新幹線", "いい天気でした"])
    let restored = ATOKClauses.restoringBoundaries(of: original, reading: reading, alternatives: [crossingBoundary, extraSplit])
    #expect(restored.map(\.choice.text) == ["新幹線", "いい", "天気でした"])
    #expect(restored.map(\.reading) == ["しんかんせん", "いい", "てんきでした"])
}

@Test func atokBoundaryRecoveryDoesNotGuessUnmatchedKanji() {
    let learned = ATOKClauses.verbatim("大事海", reading: "だいじうみ")
    let data = [("台", "ダイ"), ("事", "ジ"), ("海", "ウミ")].map {
        DicdataElement(word: $0.0, ruby: $0.1, cid: CIDData.一般名詞.cid, mid: 501, value: 0)
    }
    let alternative = Candidate(text: "台事海", value: 0, composingCount: .surfaceCount(5), lastMid: 501, data: data)
    let parts = ATOKClauses.restoringBoundaries(of: learned, reading: "だいじうみ", alternatives: [alternative],
                                                isUnsegmentedText: true)
    #expect(parts.map(\.choice.text) == ["大事海"])
}

@MainActor
@Test func atokUndoRestoresFocusedChoiceAndOriginalKeys() throws {
    let style = InputStyle.mapped(id: .defaultRomanToKana)
    let manager = preview("watashihagakkouniikimasu", style: style)
    #expect(manager.moveClause(1))
    let saved = try #require(manager.atokCommit(in: .previewing))
    #expect(manager.commitMarkedText(inputState: .previewing, learn: false) == "私は学校に行きます")
    #expect(manager.restoreATOKCommit(saved, showChoices: false) == .previewing)
    #expect(manager.focusedClauseOffset == 2)
    #expect(marked(manager) == saved.text)
    let state = manager.postConvert(.ten, from: .previewing, inputStyle: style)
    #expect(marked(manager, state) == "私はgakkouni行きます")
    manager.cancelConversion()
    #expect(marked(manager, .composing) == "わたしはがっこうにいきます")
}

@MainActor
@Test func atokUndoRestoresActualHomonymAndCanChangeIt() throws {
    let manager = preview("こうえんにいきました")
    try select("公演に", in: manager)
    let saved = try #require(manager.atokCommit(in: .selecting))
    #expect(manager.commitMarkedText(inputState: .selecting, learn: false) == "公演に行きました")
    #expect(manager.restoreATOKCommit(saved, showChoices: false) == .previewing)
    #expect(marked(manager) == "公演に行きました")
    try select("公園に", in: manager)
    #expect(manager.commitMarkedText(inputState: .selecting, learn: false) == "公園に行きました")
}

@MainActor
@Test func atokUndoPlainReadingRemainsEditable() throws {
    let manager = preview("かな")
    manager.cancelConversion()
    let saved = try #require(manager.atokCommit(in: .composing))
    _ = manager.commitMarkedText(inputState: .composing, learn: false)
    #expect(manager.restoreATOKCommit(saved, showChoices: false) == .composing)
    manager.insertAtCursorPosition("です", inputStyle: .direct)
    #expect(marked(manager, .composing) == "かなです")
}

@Test func atokUndoRequiresExactUTF16AndCaret() {
    let target = NSRange(location: 2, length: 3)
    func matches(_ actual: String?, _ location: Int = 5, _ length: Int = 0) -> Bool {
        ATOKReconversion.canUndo("𠮷野", range: target, selection: NSRange(location: location, length: length), actual: actual)
    }
    #expect(matches("𠮷野"))
    #expect(!matches("𠮷野", 4))
    #expect(!matches("𠮷野", 5, 1))
    #expect(!matches("𠮷田"))
    #expect(!matches(nil))
}

@Test func atokReconversionRecognizesUnmarkedClientRanges() {
    #expect(!ATOKReconversion.hasMarkedText(in: NSRange(location: NSNotFound, length: NSNotFound)))
    #expect(!ATOKReconversion.hasMarkedText(in: NSRange(location: NSNotFound, length: 0)))
    #expect(!ATOKReconversion.hasMarkedText(in: NSRange(location: 3, length: 0)))
    #expect(ATOKReconversion.hasMarkedText(in: NSRange(location: 3, length: 2)))
}

#if os(macOS)
@Test func atokJapaneseReadingAndWordRange() {
    #expect(ATOKReconversion.reading(for: "替える") == "かえる")
    #expect(ATOKReconversion.reading(for: "公園に行きました") == "こうえんにいきました")
    #expect(ATOKReconversion.reading(for: "カエル") == "かえる")
    #expect(ATOKReconversion.reading(for: "学校\n休み") == nil)
    #expect(ATOKReconversion.reading(for: "abc") == nil)
    #expect(ATOKReconversion.reading(for: String(repeating: "あ", count: 257)) == nil)
    #expect(ATOKReconversion.wordRange(in: "🍎替える", cursor: 3) == NSRange(location: 2, length: 3))
    #expect(ATOKReconversion.wordRange(in: "🍎替える", cursor: 5) == NSRange(location: 2, length: 3))
}

@MainActor
@Test func atokReconversionOpensOnOriginalText() throws {
    let manager = preview("かな")
    #expect(!manager.reconvertATOK("替える"))
    manager.stopComposition()
    #expect(manager.reconvertATOK("替える"))
    #expect(marked(manager, .selecting) == "替える")
    guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
        Issue.record("再変換の候補が表示されません")
        return
    }
    let index = try #require(choices.firstIndex { $0.text == "買える" })
    #expect(index < (choices.firstIndex { !ATOKReconversion.isJapaneseText($0.text) } ?? choices.endIndex))
    for _ in 0..<index { manager.requestSelectingNextCandidate() }
    #expect(manager.commitMarkedText(inputState: .selecting, learn: false) == "買える")
    #expect(manager.reconvertATOK("公演に行きました"))
    #expect(marked(manager, .selecting) == "公演に行きました")
    #expect(manager.moveClause(1))
    #expect(manager.focusedClauseOffset == 3)
}

@Test func atokInternalParticlesAreAlignedAndRespectUserEntries() {
    for (text, reading, expected) in [("映画を見", "えいがをみ", ["映画を", "見"]),
                                     ("映画を見", "えいがをけん", ["映画を見"]),
                                     ("写真を撮って", "しゃしんをとって", ["写真を", "撮って"]),
                                     ("今日の天気", "きょうのてんき", ["今日の", "天気"]),
                                     ("男の子", "おとこのこ", ["男の子"]),
                                     ("間に合う", "まにあう", ["間に合う"])] {
        let candidate = ATOKClauses.verbatim(text, reading: reading)
        let parts = ATOKClauses.split(candidate, reading: reading)
        #expect(parts.map(\.choice.text) == expected)
        #expect(parts.map(\.reading).joined() == reading)
        let registered = Candidate(text: text, value: 0, composingCount: .surfaceCount(reading.count), lastMid: 501,
            data: [.init(word: text, ruby: reading.toKatakana(), cid: 1285, mid: 501, value: 0, metadata: .isFromUserDictionary)])
        #expect(ATOKClauses.split(registered, reading: reading).count == 1)
    }
}
#endif

@Test func atokSahenInflectionStaysWithNoun() {
    let candidate = Candidate(text: "改善します", value: 0, composingCount: .surfaceCount(7), lastMid: 501,
        data: [.init(word: "改善", ruby: "カイゼン", cid: 1283, mid: 501, value: 0),
               .init(word: "し", ruby: "シ", cid: 610, mid: 501, value: 0),
               .init(word: "ます", ruby: "マス", cid: 491, mid: 501, value: 0)])
    #expect(ATOKClauses.split(candidate, reading: "かいぜんします").count == 1)
}

@MainActor
@Test(arguments: ["・・", "･･･", "・・・・", "･･･・･"])
func atokMiddleDotsConvertAsOneClause(_ reading: String) throws {
    let manager = preview(reading)
    #expect(!manager.moveClause(1))
    let full = String(repeating: "・", count: reading.count)
    let half = String(repeating: "･", count: reading.count)
    try select(full, in: manager)
    #expect(marked(manager, .selecting) == full)
    try select(half, in: manager)
    #expect(marked(manager, .selecting) == half)
    #expect(manager.commitMarkedText(inputState: .selecting, learn: false) == half)
}

@MainActor
@Test func atokMiddleDotsDoNotConsumeAdjacentWords() throws {
    let manager = preview("まえ･･･あと・・")
    #expect(manager.moveClause(1))
    #expect(manager.previewCandidate?.text == "･･･")
    try select("・・・", in: manager)
    #expect(manager.moveClause(1))
    #expect(manager.moveClause(1))
    #expect(manager.previewCandidate?.text == "・・")
    try select("･･", in: manager)
    let result = marked(manager, .selecting)
    #expect(result.contains("・・・"))
    #expect(result.hasSuffix("･･"))
    #expect(manager.commitMarkedText(inputState: .selecting, learn: false) == result)
}

@MainActor
@Test func atokSlashKeysOfferWholeWidthsOnlyDuringConversion() throws {
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(),
                                  applicationDirectoryURL: FileManager.default.temporaryDirectory,
                                  containerURL: nil, context: .init(useZenzai: false))
    let style = InputStyle.mapped(id: .defaultRomanToKana)
    for _ in 0..<3 {
        manager.insertAtCursorPosition(pieces: [.key(intention: "・", input: "/", modifiers: [])],
                                       inputStyle: style, atokTripleDot: .halfDots)
    }
    #expect(manager.convertTarget == "･･･")
    manager.insertCompositionSeparator(inputStyle: style)
    manager.beginATOKClauses()
    manager.enterCandidateSelection(from: .previewing, inputStyle: style, atok: true)
    guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
        Issue.record("中点の候補がありません")
        return
    }
    #expect(candidates.map(\.text) == ["･･･", "・・・"])
    manager.requestSelectingNextCandidate()
    #expect(marked(manager, .selecting) == "・・・")
    let state = manager.postConvert(.ten, from: .selecting, inputStyle: style)
    #expect(marked(manager, state) == "･･･")
    let full = manager.postConvert(.nine, from: state, inputStyle: style)
    #expect(marked(manager, full) == "・・・")
    #expect(manager.commitMarkedText(inputState: full, learn: false) == "・・・")
}
