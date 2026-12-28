@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@Test func japaneseNameSupplementsKeepExistingCandidatesAndBothNameRoles() {
    let word = DicdataElement(word: "愛", ruby: "アイ", cid: CIDData.一般名詞.cid,
                              mid: MIDData.一般.mid, value: -2, metadata: .isFromUserDictionary)
    let userCandidate = Candidate(text: "愛", value: -2, composingCount: .inputCount(2),
                                  lastMid: word.mid, data: [word])
    let candidates = JapaneseNameCandidates.appending(to: [userCandidate], reading: "あい", composingCount: .inputCount(2))
    #expect(candidates.first == userCandidate)
    #expect(candidates.filter { $0.text == "愛" }.count == 1)
    #expect(candidates.contains { $0.text == "藍" })

    let entries = JapaneseNameCandidates.entries(for: "アイ").filter { $0.word == "愛" }
    #expect(Set(entries.map(\.lcid)) == [CIDData.人名姓.cid, CIDData.人名名.cid])
    #expect(!JapaneseNameCandidates.entries(for: "さいと").contains { $0.word == "齋藤" })
}

@MainActor
@Test(arguments: [false, true], [
    ("さいとう", ["斉藤", "斎藤", "齊藤", "齋藤"]),
    ("たかはし", ["高橋", "髙橋"]),
    ("わたなべ", ["渡辺", "渡邊", "渡邉"]),
    ("たかなし", ["小鳥遊"]),
    ("ゆうき", ["優希", "祐樹", "勇輝"])
])
func japaneseNameCandidatesHaveNoBundledDetailsInEitherConversionMode(atok: Bool, sample: (String, [String])) throws {
    let (reading, expected) = sample
    let manager = nameConversionManager()
    startNameConversion(reading, manager: manager, atok: atok)
    let candidates = try nameSelectionCandidates(manager, atok: atok)
    let presentations = manager.makeCandidatePresentations(candidates)
    for text in expected {
        let matches = presentations.filter { $0.candidate.text == text }
        #expect(matches.count == 1)
        let context = try #require(matches.first).displayContext
        #expect(context.annotationText == nil)
        #expect(context.dictionaryComment == nil)
        #expect(context.details == nil)
        #expect(context.extraValues.isEmpty)
    }
    let selected = try #require(candidates.lastIndex { expected.contains($0.text) })
    let word = candidates[selected].text
    let hint = "手動辞書の注釈"
    let details = "[手動辞書の参照先](https://example.invalid/)"
    let comments = DictionaryComments([.init(reading: reading, word: word, hint: hint, details: details)])
    let imported = manager.makeCandidatePresentations(candidates, comments: comments)[selected].displayContext
    #expect(imported.dictionaryComment == hint)
    #expect(imported.details == details)

    manager.requestSelectingRow(selected)
    #expect(manager.commitMarkedText(inputState: .selecting, learn: false) == word)
    #expect(manager.isEmpty)
}

@MainActor
@Test(arguments: [false, true])
func namePartsCanBeSelectedFromContinuousInput(atok: Bool) throws {
    let surname = (reading: "たかはし", word: "髙橋")
    let givenName = (reading: "ゆうき", word: "優希")
    let reading = surname.reading + givenName.reading
    #expect(JapaneseNameCandidates.entries(for: reading).isEmpty)

    let manager = nameConversionManager()
    startNameConversion(reading, manager: manager, atok: atok)
    let candidates = try nameSelectionCandidates(manager, atok: atok)
    let surnameIndex = try #require(candidates.firstIndex { $0.text == surname.word })
    manager.requestSelectingRow(surnameIndex)

    let movedToNextClause = atok && manager.moveClause(1)
    if !movedToNextClause {
        let prefix = try #require(manager.firstClauseToCommit(in: .selecting))
        #expect(prefix.text == surname.word)
        manager.prefixCandidateCommited(prefix, leftSideContext: "")
        #expect(manager.convertTarget == givenName.reading)
    }

    let remainingCandidates = try nameSelectionCandidates(manager, atok: atok)
    let givenNameIndex = try #require(remainingCandidates.firstIndex { $0.text == givenName.word })
    manager.requestSelectingRow(givenNameIndex)
    let current = manager.commitMarkedText(inputState: .selecting, learn: false)
    let committed = movedToNextClause ? current : surname.word + current
    #expect(committed == surname.word + givenName.word)
}

@MainActor
@Test func japaneseNameSupplementsUseTheFocusedATOKReading() throws {
    let manager = nameConversionManager()
    startNameConversion("さいとう・・・", manager: manager, atok: true)
    let candidates = try nameSelectionCandidates(manager, atok: true)
    let surname = try #require(candidates.firstIndex { $0.text == "齊藤" })
    manager.requestSelectingRow(surname)
    #expect(manager.firstClauseToCommit(in: .selecting)?.text == "齊藤")
    #expect(manager.moveClause(1))
    #expect(manager.focusedClauseOffset == "齊藤".utf16.count)
    #expect(manager.commitMarkedText(inputState: .previewing, learn: false) == "齊藤・・・")
}

@MainActor
private func nameConversionManager() -> SegmentsManager {
    var context = SegmentsManager.Context(useZenzai: false)
    context.atokPredictionEnabled = false
    return SegmentsManager(kanaKanjiConverter: StandardDictionary.converter(),
                           applicationDirectoryURL: FileManager.default.temporaryDirectory,
                           containerURL: nil, context: context)
}

@MainActor
private func startNameConversion(_ reading: String, manager: SegmentsManager, atok: Bool) {
    manager.insertAtCursorPosition(reading, inputStyle: .direct)
    if atok {
        manager.insertCompositionSeparator(inputStyle: .direct)
        manager.beginATOKClauses()
        manager.requestSetCandidateWindowState(visible: false)
    }
}

@MainActor
private func nameSelectionCandidates(_ manager: SegmentsManager, atok: Bool) throws -> [Candidate] {
    manager.enterCandidateSelection(from: atok ? .previewing : .composing, inputStyle: .direct, atok: atok)
    let visible: [Candidate]? = if case let .selecting(candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) {
        candidates
    } else {
        nil
    }
    return try #require(visible)
}
