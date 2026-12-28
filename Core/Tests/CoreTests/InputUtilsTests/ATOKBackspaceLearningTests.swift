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
    let once = try #require(edit.deletingLastCharacter())
    let twice = try #require(once.deletingLastCharacter())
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
    #expect(twice.deletingLastCharacter()?.deletingLastCharacter() == nil)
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
