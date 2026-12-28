@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
private func exercise(_ body: (SegmentsManager, URL) throws -> Void) throws {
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
    settings[Config.Learning.key] = try JSONEncoder().encode(Config.Learning.Value.inputAndOutput)
    settings[Config.ATOKPreferLearnedSpelling.key] = true
    settings[Config.ATOKDigitWidth.key] = Config.ATOKAlphanumericWidth.learned.rawValue
    settings[Config.ATOKSpaceWidth.key] = Config.ATOKSpaceWidth.Value.learned.rawValue
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
    try body(SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(), applicationDirectoryURL: directory,
                             containerURL: nil, context: .init(useZenzai: false)), directory)
}

private func candidate(_ text: String, ruby: String) -> Candidate {
    Candidate(text: text, value: 0, composingCount: .surfaceCount(ruby.count), lastMid: MIDData.一般.mid,
              data: [.init(word: text, ruby: ruby, cid: CIDData.一般名詞.cid, mid: MIDData.一般.mid, value: 0)])
}

@Test func atokBoundarySeparatesMixedAlphanumericAndNumericOnlyRules() {
    let correction = ATOKCorrectionLearning.spacingCorrection
    #expect(correction("Swift5入門", "Swift5 入門") == .boundary(.latinToJapanese, true))
    #expect(correction("かなSwift５", "かな Swift５") == .boundary(.japaneseToLatin, true))
    #expect(correction("バージョン2", "バージョン 2") == .boundary(.japaneseToNumber, true))
    #expect(correction("2026 年度", "2026年度") == .boundary(.numberToJapanese, false))
    #expect(ATOKCorrectionLearning.applyingSpacing(to: "Swift5入門", separated: true, fullWidth: false) == "Swift5 入門")
    #expect(ATOKCorrectionLearning.applyingSpacing(to: "バージョン2", separated: true, fullWidth: true) == "バージョン　2")
    #expect(ATOKCorrectionLearning.applyingSpacing(to: "2026 年度", separated: false, fullWidth: false) == "2026年度")
    #expect(correction("ABC入門", "ABC 入門") == .boundary(.latinToJapanese, true))
}

@Test func atokBoundaryRejectsCountersAddressesAndCodeSyntax() {
    for text in ["3個", "第3章", "A3枚", "東京都A1", "12丁目", "東京都1丁目", "v2.0版", "func()入門",
                 "user@example.com案内", "API_2入門", "機能 ABC DEF"] {
        #expect(ATOKCorrectionLearning.spacing(text) == nil)
    }
    #expect(ATOKCorrectionLearning.numberCorrection(from: "3個", to: "３個") == .number(.itemCount, .fullWidth))
}

@Test func atokReadingCorrectionsExcludeDictionaryNamesAndUserTerms() {
    var name = candidate("ヤマダタロウ", ruby: "ヤマダタロウ")
    name.data[0].rcid = CIDData.人名一般.cid
    #expect(ATOKCorrectionLearning.isNameLike(name))
    var userTerm = candidate("ユーザーテイギ", ruby: "ユーザーテイギ")
    userTerm.data[0].metadata.insert(.isFromUserDictionary)
    #expect(ATOKCorrectionLearning.isNameLike(userTerm))
    #expect(!ATOKCorrectionLearning.isNameLike(candidate("シミュレーション", ruby: "シミュレーション")))
}

@MainActor
private func select(_ text: String, in manager: SegmentsManager) throws {
    guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
        Issue.record("候補選択を開始できません")
        return
    }
    let index = try #require(candidates.firstIndex { $0.text == text })
    manager.requestSelectingRow(index)
}

@MainActor
@Test func atokEditAfterCommitRestoresOkuriganaAndKeepsTheReading() throws {
    try exercise { manager, directory in
        manager.insertAtCursorPosition("きりぬき", inputStyle: .direct)
        let commit = try #require(manager.atokCommit(in: .selecting, submitting: candidate("切抜", ruby: "キリヌキ")))
        manager.stopComposition()
        let range = NSRange(location: 2, length: 0)
        let old = "前切抜後"
        let edit = try #require(ATOKBackspaceLearning.Edit(text: "切抜", location: 1, documentLength: old.utf16.count,
                                                           read: { Range($0, in: old).map { String(old[$0]) } }))
        let corrected = "前切り抜後"
        let inserted = try #require(edit.inserting("り", selection: range))
        #expect(inserted.matches(documentLength: corrected.utf16.count, selection: NSRange(location: 3, length: 0),
                                 read: { Range($0, in: corrected).map { String(corrected[$0]) } }))
        #expect(manager.learnATOKBackspace(commit, keeping: inserted.text))
        #expect(manager.learnATOKBackspace(commit, keeping: "切り抜き"))
        #expect(!manager.learnATOKBackspace(commit, keeping: "切抜を"))
        #expect(try ATOKBackspaceLearning.storedPreferences(in: directory) == [.init(reading: "キリヌキ", text: "切り抜き")])
        manager.insertAtCursorPosition("きりぬき", inputStyle: .direct)
        #expect(manager.previewCandidate?.text == "切り抜き")
    }
}

@MainActor
@Test func atokUndoDoesNotLearnAbandonedCommitAndLearnsReselection() throws {
    try exercise { manager, directory in
        manager.insertAtCursorPosition("へんかん", inputStyle: .direct)
        manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
        try select("変換", in: manager)
        let old = try #require(manager.atokCommit(in: .selecting))
        #expect(manager.commitMarkedText(inputState: .selecting, deferATOKLearning: true) == "変換")
        _ = manager.restoreATOKCommit(old, showChoices: true)
        try select("返還", in: manager)
        #expect(manager.commitMarkedText(inputState: .selecting, deferATOKLearning: true) == "返還")
        #expect(try ATOKBackspaceLearning.storedPreferences(in: directory).isEmpty)
        manager.flushPendingATOKLearning()
        #expect(try ATOKBackspaceLearning.storedPreferences(in: directory) == [.init(reading: "ヘンカン", text: "返還")])
        manager.deactivate()
        let memory = try Data(contentsOf: directory.appendingPathComponent("memory0.loudstxt3"))
        #expect(memory.range(of: Data("返還".utf8)) != nil)
        #expect(memory.range(of: Data("変換".utf8)) == nil)
        manager.insertAtCursorPosition("へんかん", inputStyle: .direct)
        #expect(manager.previewCandidate?.text == "返還")
    }
}

#if os(macOS)
private final class RightContext: SegmentManagerDelegate {
    var text: String
    init(_ text: String) { self.text = text }
    func getLeftSideContext(maxCount: Int) -> String? { nil }
    func getRightSideContext(maxCount: Int) -> String? { String(text.prefix(maxCount)) }
}

@MainActor
@Test func atokSelectedWordReconversionUsesBoundedContextAfterRepeatedCorrections() throws {
    try exercise { manager, directory in
        let following = RightContext("を修理する")
        manager.delegate = following
        #expect(manager.reconvertATOK("機会"))
        try select("機械", in: manager)
        #expect(manager.commitMarkedText(inputState: .selecting, learn: false) == "機械")
        #expect(try ATOKCorrectionLearning.storedObservations(in: directory).isEmpty)
        for _ in 0..<2 {
            #expect(manager.reconvertATOK("機会"))
            try select("機械", in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == "機械")
        }
        let scope = try #require(ATOKCorrectionLearning.Context.classify(following.text))
        #expect(scope != ATOKCorrectionLearning.Context.classify("を待つ"))
        #expect(scope != ATOKCorrectionLearning.Context.classify("を操作する"))
        #expect(try ATOKCorrectionLearning.storedObservations(in: directory)
            == [.init(rule: .contextual("キカイ", scope, "機械"), confirmations: 2)])
        #expect(try ATOKBackspaceLearning.storedPreferences(in: directory).isEmpty)
        manager.insertAtCursorPosition("きかい", inputStyle: .direct)
        #expect(manager.previewCandidate?.text == "機械")
    }
}

@MainActor
@Test func atokNumericReconversionStoresTheCounterFormatWithoutTheValue() throws {
    try exercise { manager, directory in
        for value in ["3枚", "4枚"] {
            #expect(manager.reconvertATOK(value))
            let format = try #require(ATOKCorrectionLearning.NumberForm.parse(value))
            let corrected = try #require(format.render(.kanji))
            try select(corrected, in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == corrected)
        }
        #expect(try ATOKCorrectionLearning.storedObservations(in: directory)
            == [.init(rule: .number(.flatItems, .kanji), confirmations: 2)])
        #expect(ATOKCorrectionLearning.numberCorrection(from: "002枚", to: "二枚") == nil)
        #expect(ATOKCorrectionLearning.numberCorrection(from: "2個", to: "３個") == nil)
        #expect(manager.reconvertATOK("5枚"))
        guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else { return }
        #expect(choices.prefix(2).map(\.text) == ["5枚", "五枚"])
    }
}

@MainActor
@Test func atokBoundaryReconversionLearnsOnlyBoundaryDirection() throws {
    try exercise { manager, directory in
        for (before, after) in [("Swift入門", "Swift 入門"), ("Java概要", "Java 概要")] {
            #expect(manager.reconvertATOK(before))
            try select(after, in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == after)
        }
        #expect(try ATOKCorrectionLearning.storedObservations(in: directory)
            == [.init(rule: .boundary(.latinToJapanese, true), confirmations: 2)])
        #expect(ATOKCorrectionLearning.spacingCorrection(from: "  Swift入門", to: "Swift入門") == nil)
        #expect(ATOKCorrectionLearning.spacingCorrection(from: "func Swift入門", to: "func Swift 入門") == nil)
        #expect(manager.reconvertATOK("Python基礎"))
        guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else { return }
        #expect(choices.prefix(2).map(\.text) == ["Python基礎", "Python 基礎"])
    }
}

@MainActor
@Test func atokNumericBoundaryReconversionPersistsBothDirectionsSeparately() throws {
    try exercise { manager, directory in
        for (before, after) in [("バージョン2", "バージョン 2"), ("バージョン3", "バージョン 3"),
                                ("2026年度", "2026 年度"), ("2027年度", "2027 年度")] {
            #expect(manager.reconvertATOK(before))
            try select(after, in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == after)
        }
        #expect(try ATOKCorrectionLearning.storedObservations(in: directory) == [
            .init(rule: .boundary(.numberToJapanese, true), confirmations: 2),
            .init(rule: .boundary(.japaneseToNumber, true), confirmations: 2)
        ])
        #expect(manager.reconvertATOK("レベル4"))
        guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
            Issue.record("再変換の候補が表示されません")
            return
        }
        #expect(choices.prefix(2).map(\.text) == ["レベル4", "レベル 4"])
    }
}

@MainActor
@Test func atokNounAndVerbReconversionKeepDifferentPreferencesForTheSameReading() throws {
    try exercise { manager, directory in
        let following = RightContext("で手続きする")
        manager.delegate = following
        for _ in 0..<2 {
            #expect(manager.reconvertATOK("受け付け"))
            try select("受付", in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == "受付")
        }
        following.text = "て"
        for _ in 0..<2 {
            #expect(manager.reconvertATOK("受付"))
            try select("受け付け", in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == "受け付け")
        }
        #expect(try ATOKCorrectionLearning.storedObservations(in: directory) == [
            .init(rule: .contextual("ウケツケ", .verbal, "受け付け"), confirmations: 2),
            .init(rule: .contextual("ウケツケ", .nominal("で"), "受付"), confirmations: 2)
        ])
        manager.insertAtCursorPosition("うけつけ", inputStyle: .direct)
        #expect(manager.previewCandidate?.text == "受け付け")
        manager.stopComposition()
        following.text = "で確認"
        manager.insertAtCursorPosition("うけつけ", inputStyle: .direct)
        #expect(manager.previewCandidate?.text == "受付")
    }
}

@MainActor
@Test func atokFixedWidthsSuppressAutomaticFormatting() throws {
    try exercise { manager, directory in
        let defaults = Config.userDefaults
        var settings = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        settings[Config.ATOKDigitWidth.key] = Config.ATOKAlphanumericWidth.halfWidth.rawValue
        settings[Config.ATOKSpaceWidth.key] = Config.ATOKSpaceWidth.Value.halfWidth.rawValue
        defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
        @MainActor func choices(for original: String) -> [String] {
            #expect(manager.reconvertATOK(original))
            defer { manager.stopComposition() }
            guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else { return [] }
            return candidates.map(\.text)
        }
        let unlearnedNumber = choices(for: "3個")
        let unlearnedSpacing = choices(for: "Swift入門")
        #expect(unlearnedNumber.first == "3個")
        #expect(unlearnedNumber.contains("三個"))
        #expect(unlearnedSpacing.first == "Swift入門")
        for _ in 0..<2 {
            try ATOKCorrectionLearning.record(.number(.itemCount, .fullWidth), in: directory)
            try ATOKCorrectionLearning.record(.boundary(.latinToJapanese, true), in: directory)
        }
        #expect(choices(for: "3個") == unlearnedNumber)
        #expect(choices(for: "Swift入門") == unlearnedSpacing)
    }
}
#endif

@MainActor
@Test func atokHonorificOpeningRecordsTheExplicitChoiceAndShowsItAgain() throws {
    try exercise { manager, directory in
        manager.insertAtCursorPosition("おれい", inputStyle: .direct)
        let commit = try #require(manager.atokCommit(in: .selecting, submitting: candidate("御礼", ruby: "オレイ")))
        manager.stopComposition()
        _ = manager.restoreATOKCommit(commit, showChoices: true)
        try select("お礼", in: manager)
        #expect(manager.commitMarkedText(inputState: .selecting) == "お礼")
        #expect(try ATOKBackspaceLearning.storedPreferences(in: directory) == [.init(reading: "オレイ", text: "お礼")])
        manager.insertAtCursorPosition("おれい", inputStyle: .direct)
        #expect(manager.previewCandidate?.text == "お礼")
    }
}

@MainActor
@Test func atokSpecialFormsAreLearnedForTheFocusedReading() throws {
    try exercise { manager, directory in
        for (before, after, ruby) in [("御礼", "お礼", "オレイ"), ("ユーザインタフェース", "ユーザ・インタフェース", "ユーザインタフェース")] {
            manager.insertAtCursorPosition(ruby.toHiragana(), inputStyle: .direct)
            let commit = try #require(manager.atokCommit(in: .selecting, submitting: candidate(before, ruby: ruby)))
            manager.stopComposition()
            #expect(manager.learnATOKBackspace(commit, keeping: after))
            manager.insertAtCursorPosition(ruby.toHiragana(), inputStyle: .direct)
            #expect(manager.previewCandidate?.text == after)
            manager.stopComposition()
        }
        #expect(ATOKBackspaceLearning.specialSpelling(from: "礼", to: "お礼", reading: "オレイ") == nil)
        #expect(try ATOKBackspaceLearning.storedPreferences(in: directory).count == 2)
    }
}

@MainActor
@Test func atokRepeatedReadingCorrectionsAppearAsAnAdditionalCandidate() throws {
    try exercise { manager, directory in
        for _ in 0..<2 {
            manager.insertAtCursorPosition("しゅみれーしょん", inputStyle: .direct)
            manager.insertCompositionSeparator(inputStyle: .direct)
            manager.cancelConversion()
            manager.moveReadingCursor(.min)
            manager.moveReadingCursor(1)
            manager.deleteForward()
            manager.deleteForward()
            manager.insertAtCursorPosition("みゅ", inputStyle: .direct)
            manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
            try select("シミュレーション", in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == "シミュレーション")
        }
        #expect(try ATOKCorrectionLearning.storedObservations(in: directory)
            == [.init(rule: .reading("シュミレーション", "シミュレーション"), confirmations: 2)])
        manager.insertAtCursorPosition("しゅみれーしょん", inputStyle: .direct)
        manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
        try select("シミュレーション", in: manager)
        #expect(ATOKCorrectionLearning.readingCorrection(from: "はるとすずき", to: "なつとさとう") == nil)
    }
}
