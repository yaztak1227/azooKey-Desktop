@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private func makeCandidate(_ parts: [(String, String)]) -> Candidate {
    Candidate(text: parts.map(\.0).joined(), value: 0, composingCount: .surfaceCount(1), lastMid: 0,
              data: parts.map {
                  DicdataElement(word: $0.0, ruby: $0.1, cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -5)
              })
}

@Test func commentsMatchReadingAndSpellingWithoutChangingText() throws {
    let data = Data("読み\t単語\t品詞\tコメント\tdetails\nあす\t明日\t名詞\t 明日の説明 \t**本文**\n".utf8)
    let file = try DictionaryFile(data: data, encoding: .auto, csv: false)
    let rows = try file.rows(.init(first: file.records[0].fields))
    let comments = DictionaryComments(rows.map(\.entry) + [
        .init(reading: "アス", word: "明日", hint: "別の辞書"),
        .init(reading: "きょう", word: "今日", hint: "  ")
    ])
    let candidate = makeCandidate([("明日", "アス")])
    #expect(comments.context(for: candidate)?.dictionaryComment == "明日の説明")
    #expect(comments.context(for: makeCandidate([("明日", "アシタ")]))?.dictionaryComment == nil)
    #expect(comments.context(for: makeCandidate([("あす", "アス")]))?.dictionaryComment == nil)
    #expect(comments.context(for: makeCandidate([("今日", "キョウ")]))?.dictionaryComment == nil)
    #expect(comments.context(for: makeCandidate([("明日", "アス"), ("は", "ハ")]))?.dictionaryComment == "明日　明日の説明")
    #expect(comments.context(for: candidate)?.details == "**本文**")
    #expect(candidate.text == "明日")
}

@MainActor
@Test func updatingKotonohaReplacesCommentInCompiledCandidates() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(), applicationDirectoryURL: url,
                                  containerURL: nil, context: .init(useZenzai: false))
    for hint in ["旧コメント", "更新後の説明"] {
        let word = ImportedWord(reading: "こーしー", word: "Cauchy", hint: hint, details: "## 詳細\n**\(hint)**")
        _ = try CompiledUserDictionaryStore.update(memoryDirectoryURL: url, change: .replaceKotonoha([word]))
        let index = try CompiledUserDictionaryStore.comments(memoryDirectoryURL: url)
        manager.reloadUserDictionary()
        manager.insertAtCursorPosition("こーしー", inputStyle: .direct)
        manager.enterCandidateSelection(from: .composing, inputStyle: .direct)
        guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
            Issue.record("No candidates")
            return
        }
        let row = try #require(choices.firstIndex { $0.text == "Cauchy" })
        let items = manager.makeCandidatePresentations(choices, comments: index)
        #expect(items[row].displayContext.dictionaryComment == hint)
        #expect(items[row].displayContext.details == word.details)
        manager.requestSelectingRow(row)
        #expect(manager.commitMarkedText(inputState: .selecting, learn: false) == "Cauchy")
    }
}

@Test func markdownCanBeReadFromLinkAndMultilineCSV() throws {
    let json = #"""
    [
      {"reading":"あお","word":"青","hint":"**注釈**"},
      {"reading":"あお","word":"青","details":"## 色\n- 青"},
      {"reading":"あお","word":"青","details":{"md":"## 色\n- 青"}},
      {"reading":"あお","word":"青","details":{"markdown":"## 色\n- 青"}}
    ]
    """#
    let words = try JSONDecoder().decode([ImportedWord].self, from: Data(json.utf8))
    let candidate = makeCandidate([("青", "アオ")])
    let old = DictionaryComments([words[0]]).context(for: candidate)
    #expect(old?.details == nil)
    #expect(old?.dictionaryComment == "**注釈**")
    for word in words.dropFirst() {
        #expect(DictionaryComments([word]).context(for: candidate)?.details == "## 色\n- 青")
    }
    let csv = Data("読み,単語,Markdown\nあお,青,\"## 色\n- 青\"\n".utf8)
    let file = try DictionaryFile(data: csv, encoding: .auto, csv: true)
    let rows = try file.rows(.init(first: file.records[0].fields))
    #expect(rows.first?.entry == words[1])
    var stored = ImportedDictionary()
    _ = try stored.apply(.append([words[1]]), existing: [], supported: Set("アオ"))
    let data = try JSONEncoder().encode(stored)
    #expect(try JSONDecoder().decode(ImportedDictionary.self, from: data).files == [words[1]])
}
