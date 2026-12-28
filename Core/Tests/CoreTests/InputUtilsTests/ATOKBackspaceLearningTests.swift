@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private func candidate(_ entries: [(text: String, reading: String)], learn: Bool = true) -> Candidate {
    let data = entries.map {
        DicdataElement(word: $0.text, ruby: $0.reading, cid: CIDData.一般名詞.cid, mid: MIDData.一般.mid, value: -8)
    }
    return Candidate(text: data.map(\.word).joined(), value: -8,
                     composingCount: .surfaceCount(data.map(\.ruby).joined().count), lastMid: MIDData.一般.mid,
                     data: data, isLearningTarget: learn)
}

@Test func atokBackspaceKeepsNameReadingWhenRemovingTrailingKana() {
    let expected = ATOKBackspaceLearning.Entry(reading: "キリツグ", text: "切嗣")
    #expect(ATOKBackspaceLearning.correction(of: candidate([("切嗣ぐ", "キリツグ")]), keeping: "切嗣") == expected)
    #expect(ATOKBackspaceLearning.correction(of: candidate([("切", "キリ"), ("嗣ぐ", "ツグ")]), keeping: "切嗣") == expected)
    #expect(ATOKBackspaceLearning.correction(of: candidate([("切嗣", "キリツグ"), ("ぐ", "グ")]), keeping: "切嗣") == expected)
    #expect(ATOKBackspaceLearning.correction(of: candidate([("切嗣ぐ", "キリツググ")]), keeping: "切嗣") == expected)
    #expect(ATOKBackspaceLearning.correction(of: candidate([("今日は", "キョウハ"), ("切嗣ぐ", "キリツグ")]),
                                            keeping: "今日は切嗣") == expected)
}

@Test func atokBackspaceRejectsUnrelatedOrUnlearnableEdits() {
    let original = candidate([("切嗣ぐ", "キリツグ")])
    for text in ["", "切", "嗣ぐ", "切次", "切嗣ぐ"] {
        #expect(ATOKBackspaceLearning.correction(of: original, keeping: text) == nil)
    }
    #expect(ATOKBackspaceLearning.correction(of: candidate([("切嗣ぐ", "キリツグ")], learn: false), keeping: "切嗣") == nil)
    #expect(ATOKBackspaceLearning.correction(of: candidate([("切嗣ぐ", "セツジ")]), keeping: "切嗣") == nil)
}

@Test func atokInteriorKanaDeletionPreservesTheOriginalReading() {
    let original = candidate([("切り抜き", "キリヌキ")])
    for text in ["切抜き", "切り抜", "切抜"] {
        #expect(ATOKBackspaceLearning.correction(of: original, keeping: text) == .init(reading: "キリヌキ", text: text))
    }
    #expect(ATOKBackspaceLearning.correction(of: candidate([("お切り抜き", "オキリヌキ")]), keeping: "切抜き") == nil)
    #expect(ATOKBackspaceLearning.correction(of: candidate([("写真", "シャシン"), ("を", "ヲ"), ("撮った", "トッタ")]),
                                            keeping: "写真撮った") == nil)
    #expect(ATOKBackspaceLearning.correction(of: original, keeping: "切き") == nil)
}

@Test func atokBackspaceConfirmsOnlyNativeTrailingDeletions() throws {
    func read(_ text: String) -> (NSRange) -> String? {
        { range in
            guard let indices = Range(range, in: text) else { return nil }
            return String(text[indices])
        }
    }
    let original = "🍀前切嗣ぐぐ後"
    let edit = try #require(ATOKBackspaceLearning.Edit(text: "切嗣ぐぐ", location: 3,
                                                       documentLength: original.utf16.count, read: read(original)))
    let once = try #require(edit.deleting(.backward, selection: NSRange(location: 7, length: 0)))
    let twice = try #require(once.deleting(.backward, selection: NSRange(location: 6, length: 0)))
    func matches(_ text: String, location: Int = 5, length: Int = 0) -> Bool {
        twice.matches(documentLength: text.utf16.count, selection: NSRange(location: location, length: length), read: read(text))
    }
    #expect(once.matches(documentLength: 7, selection: NSRange(location: 6, length: 0), read: read("🍀前切嗣ぐ後")))
    #expect(matches("🍀前切嗣後"))
    #expect(!matches(original))
    #expect(!matches("🍀前切嗣後", location: 4))
    #expect(!matches("🍀前切嗣後", location: 4, length: 1))
    #expect(!matches("🍀前切嗣先"))
    #expect(!matches("🍀右切嗣後"))
    #expect(!matches("🍀前切次後"))
    #expect(twice.deleting(.backward, selection: NSRange(location: 5, length: 0)) == nil)
}

@Test func atokBackspaceTracksMiddleAndTrailingDeletionsInEitherOrder() throws {
    func read(_ text: String) -> (NSRange) -> String? {
        { range in Range(range, in: text).map { String(text[$0]) } }
    }
    func caret(_ location: Int) -> NSRange { NSRange(location: location, length: 0) }
    let original = "🌱切り抜き後"
    let start = try #require(ATOKBackspaceLearning.Edit(text: "切り抜き", location: 2,
                                                       documentLength: original.utf16.count, read: read(original)))
    let center = try #require(start.deleting(.backward, selection: caret(4)))
    #expect(center.matches(documentLength: 6, selection: caret(3), read: read("🌱切抜き後")))
    #expect(!center.matches(documentLength: 6, selection: caret(4), read: read("🌱切抜き後")))
    let followedByTail = try #require(center.acceptingCaretMovement().deleting(.backward, selection: caret(5)))
    #expect(followedByTail.matches(documentLength: 5, selection: caret(4), read: read("🌱切抜後")))
    #expect(!followedByTail.matches(documentLength: 5, selection: caret(4), read: read("🌱切抜前")))

    let tail = try #require(start.deleting(.backward, selection: caret(6)))
    #expect(tail.matches(documentLength: 6, selection: caret(5), read: read("🌱切り抜後")))
    let followedByCenter = try #require(tail.acceptingCaretMovement().deleting(.forward, selection: caret(3)))
    #expect(followedByCenter.matches(documentLength: 5, selection: caret(3), read: read("🌱切抜後")))
    #expect(start.deleting(.backward, selection: caret(7)) == nil)
    #expect(start.deleting(.forward, selection: caret(2)) == nil)
    #expect(start.deleting(.forward, selection: NSRange(location: 3, length: 1)) == nil)
}

@MainActor
@Test func atokBackspaceLearnsAndPrefersTheCorrectionAfterRestart() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer {
        try? ATOKBackspaceLearning.resetPreferences(in: dir)
        try? FileManager.default.removeItem(at: dir)
    }
    let defaults = Config.userDefaults
    let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    var settings = previous
    settings[Config.KeyOperationStyle.key] = Config.KeyOperationStyle.Value.atok.rawValue
    settings[Config.Learning.key] = try JSONEncoder().encode(Config.Learning.Value.inputAndOutput)
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }

    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(), applicationDirectoryURL: dir,
                                  containerURL: nil, context: .init(useZenzai: false))
    let original = candidate([("切嗣ぐ", "キリツグ")])
    manager.insertAtCursorPosition("きりつぐ", inputStyle: .direct)
    let unlearned = try #require(manager.atokCommit(in: .selecting, submitting: original, learn: false))
    let commit = try #require(manager.atokCommit(in: .selecting, submitting: original))
    manager.stopComposition()
    #expect(!unlearned.canLearnBackspace)
    #expect(!manager.learnATOKBackspace(unlearned, keeping: "切嗣"))
    #expect(manager.learnATOKBackspace(commit, keeping: "切嗣"))
    manager.deactivate()

    #expect(try ATOKBackspaceLearning.storedPreferences(in: dir) == [.init(reading: "キリツグ", text: "切嗣")])
    let restoredConverter = KanaKanjiConverter.withDefaultDictionary()
    var input = ComposingText()
    input.insertAtCursorPosition("きりつぐ", inputStyle: .direct)
    let options = ConvertRequestOptions(requireJapanesePrediction: .disabled, requireEnglishPrediction: .disabled,
                                        keyboardLanguage: .ja_JP, learningType: .onlyOutput, memoryDirectoryURL: dir,
                                        sharedContainerURL: dir, textReplacer: .empty, specialCandidateProviders: [], metadata: nil)
    let dictionary = restoredConverter.requestCandidates(input, options: options).mainResults
    #expect(dictionary.contains { $0.text == "切嗣" && $0.data.contains { $0.metadata.contains(.isLearned) } })

    let restored = SegmentsManager(kanaKanjiConverter: restoredConverter, applicationDirectoryURL: dir,
                                   containerURL: nil, context: .init(useZenzai: false))
    restored.insertAtCursorPosition("きりつぐ", inputStyle: .direct)
    #expect(restored.previewCandidate?.text == "切嗣")
    restored.prefixCandidateCommited(original, leftSideContext: "")
    #expect(try ATOKBackspaceLearning.storedPreferences(in: dir).isEmpty)

    settings[Config.Learning.key] = try JSONEncoder().encode(Config.Learning.Value.nothing)
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    #expect(!manager.learnATOKBackspace(commit, keeping: "切嗣"))
    #expect(try ATOKBackspaceLearning.storedPreferences(in: dir).isEmpty)
}

@MainActor
@Test func resettingLearningClearsStoredAndCachedBackspacePreferences() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer {
        try? ATOKBackspaceLearning.resetPreferences(in: dir)
        try? FileManager.default.removeItem(at: dir)
    }
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(), applicationDirectoryURL: dir,
                                  containerURL: nil, context: .init(useZenzai: false))
    let entry = ATOKBackspaceLearning.Entry(reading: "キリツグ", text: "切嗣")
    try ATOKBackspaceLearning.prefer(entry, in: dir)
    #expect(try ATOKBackspaceLearning.preferences(in: dir) == [entry])
    #expect(try ATOKBackspaceLearning.storedPreferences(in: dir) == [entry])

    manager.resetLearningData()

    #expect(try ATOKBackspaceLearning.preferences(in: dir).isEmpty)
    #expect(try ATOKBackspaceLearning.storedPreferences(in: dir).isEmpty)
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("atok-backspace-preferences.json").path))
}

@MainActor
@Test func atokInteriorDeletionLearnsTheFinalSpellingForTheUnchangedReading() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer {
        try? ATOKBackspaceLearning.resetPreferences(in: directory)
        try? FileManager.default.removeItem(at: directory)
    }
    let defaults = Config.userDefaults
    let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    var settings = previous
    settings[Config.KeyOperationStyle.key] = Config.KeyOperationStyle.Value.atok.rawValue
    settings[Config.ATOKPreferLearnedSpelling.key] = true
    settings[Config.Learning.key] = try JSONEncoder().encode(Config.Learning.Value.inputAndOutput)
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(), applicationDirectoryURL: directory,
                                  containerURL: nil, context: .init(useZenzai: false))
    manager.insertAtCursorPosition("きりぬき", inputStyle: .direct)
    let commit = try #require(manager.atokCommit(in: .selecting, submitting: candidate([("切り抜き", "キリヌキ")])))
    manager.stopComposition()
    #expect(manager.learnATOKBackspace(commit, keeping: "切抜き"))
    #expect(manager.learnATOKBackspace(commit, keeping: "切抜"))
    #expect(try ATOKBackspaceLearning.storedPreferences(in: directory) == [.init(reading: "キリヌキ", text: "切抜")])
    manager.insertAtCursorPosition("きりぬき", inputStyle: .direct)
    #expect(manager.previewCandidate?.text == "切抜")
}
