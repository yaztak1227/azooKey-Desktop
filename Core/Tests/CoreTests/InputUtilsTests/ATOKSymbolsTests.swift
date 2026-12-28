@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private func event(_ character: String, modifiers: KeyEventCore.ModifierFlag = []) -> KeyEventCore {
    .init(modifierFlags: modifiers, characters: character, charactersIgnoringModifiers: character.lowercased(), keyCode: 0)
}

private func pieces(_ character: String, context: ATOKSymbolContext, modifiers: KeyEventCore.ModifierFlag = [],
                    style: Config.KeyOperationStyle.Value = .atok, language: InputLanguage = .japanese) -> [InputPiece] {
    if case .input(let input) = UserAction.getUserAction(eventCore: event(character, modifiers: modifiers),
                                                         inputLanguage: language, keyOperationStyle: style, atokSymbols: context) {
        return input
    }
    return []
}

@Test func atokSymbolWidthUsesTheConfiguredPolicy() {
    let half = ATOKSymbolContext(width: .halfWidth, punctuation: .legacy)
    let full = ATOKSymbolContext(width: .fullWidth, punctuation: .legacy)
    let learned = ATOKSymbolContext(width: .learned, punctuation: .legacy, learnedWidths: ["!": false, "@": true])
    #expect("!?/:;@#()-".map { pieces(String($0), context: half).inputString() }.joined() == "!?/:;@#()-")
    #expect("!?/:;@#()-".map { pieces(String($0), context: full).inputString() }.joined() == "！？／：；＠＃（）－")
    #expect(pieces("!", context: learned).inputString() == "!")
    #expect(pieces("@", context: learned).inputString() == "＠")
    #expect(pieces("/", context: learned).inputString() == "・")
    #expect(pieces("!", context: half, style: .standard).inputString() == "！")
    #expect(pieces("@", context: full, language: .english).inputString() == "@")
}

@Test func atokPunctuationUsesTheReadingBeforeConsultingCommittedText() {
    func output(_ text: String, before reading: String, committed: String = "",
                punctuation: Config.ATOKPunctuation.Value = .contextual,
                option: Bool = false) -> String {
        let context = ATOKSymbolContext(width: .halfWidth, punctuation: punctuation, readingBeforeCursor: reading,
                                        committedBeforeCursor: committed)
        return pieces(text, context: context, modifiers: option ? [.option] : []).inputString()
    }
    #expect(output(",", before: "あ", committed: "ABC") == "、")
    #expect(output(",", before: "ABC", committed: "日本語") == ",")
    #expect(output(",", before: "", committed: "日本語ABC") == ",")
    #expect(output(".", before: "3") == ".")
    #expect(output(".", before: "日本語") == "。")
    #expect(output(".", before: "", committed: "ABC\n") == "。")
    #expect(output(",", before: "ABC", option: true) == "、")
    #expect(output(",", before: "日本語", option: true) == ",")
    #expect(output(".", before: "ABC", punctuation: .japanese) == "。")
    #expect(output(".", before: "かな", punctuation: .halfWidth) == ".")
}

@MainActor
@Test func atokArrowHandlesRawHyphenWithoutChangingLongVowels() {
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(),
                                  applicationDirectoryURL: FileManager.default.temporaryDirectory,
                                  containerURL: nil, context: .init(useZenzai: false))
    let style = InputStyle.mapped(id: .defaultRomanToKana)
    func type(_ text: String, arrow: Bool = true) {
        for character in text {
            let context = ATOKSymbolContext(width: .halfWidth, punctuation: .contextual,
                                             readingBeforeCursor: manager.atokTextBeforeCursor(in: .composing))
            manager.insertAtCursorPosition(pieces: pieces(String(character), context: context), inputStyle: style, atokArrow: arrow)
        }
    }
    type("-")
    #expect(manager.convertTarget == "-")
    type(">")
    #expect(manager.convertTarget == "→")
    manager.stopComposition()
    type("a->")
    #expect(manager.convertTarget == "あ→")
    let state = manager.postConvert(.ten, from: .composing, inputStyle: style)
    #expect(manager.getCurrentMarkedText(inputState: state).map(\.content).joined() == "a->")
    manager.stopComposition()
    type("ko-hi-")
    #expect(manager.convertTarget == "こーひー")
    manager.stopComposition()
    type("->", arrow: false)
    #expect(manager.convertTarget == "->")
    manager.stopComposition()
    manager.appendTemporaryEnglish("A")
    type("->")
    #expect(manager.convertTarget == "A->")
}

@MainActor
@Test func atokSymbolWidthLearnsOnlyFromExplicitLearningCommits() throws {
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
    func convert(_ function: UserAction.Function, learn: Bool = true, showChoices: Bool = false) -> String {
        manager.insertAtCursorPosition("@", inputStyle: .direct)
        let state = manager.postConvert(function, from: .composing, inputStyle: .direct, showChoices: showChoices)
        return manager.commitMarkedText(inputState: state, learn: learn)
    }
    #expect(convert(.nine) == "＠")
    #expect(manager.learnedATOKSymbolWidths == ["@": true])
    #expect(convert(.ten, learn: false) == "@")
    #expect(convert(.ten, showChoices: true) == "@")
    #expect(manager.learnedATOKSymbolWidths == ["@": true])
    #expect(convert(.ten) == "@")
    #expect(manager.learnedATOKSymbolWidths == ["@": false])
    settings[Config.Learning.key] = try JSONEncoder().encode(Config.Learning.Value.nothing)
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    #expect(convert(.nine) == "＠")
    #expect(manager.learnedATOKSymbolWidths.isEmpty)
    #expect(try ATOKSymbolWidthLearning.widths(in: dir) == ["@": false])
    manager.resetLearningData()
    #expect(try ATOKSymbolWidthLearning.widths(in: dir).isEmpty)
}

@MainActor
@Test func atokExplicitSpellingChoiceIsRememberedAndCanBeDisabled() throws {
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
    manager.insertAtCursorPosition("きりぬき", inputStyle: .direct)
    #expect(manager.previewCandidate?.text == "切り抜き")
    manager.enterCandidateSelection(from: .previewing, inputStyle: .direct, atok: true)
    guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
        Issue.record("変換候補が表示されません")
        return
    }
    let index = try #require(choices.firstIndex { $0.text == "切抜" })
    manager.requestSelectingRow(index)
    #expect(manager.commitMarkedText(inputState: .selecting) == "切抜")
    #expect(try ATOKBackspaceLearning.storedPreferences(in: dir) == [.init(reading: "キリヌキ", text: "切抜")])

    manager.insertAtCursorPosition("きりぬき", inputStyle: .direct)
    #expect(manager.previewCandidate?.text == "切抜")
    manager.stopComposition()
    settings[Config.ATOKPreferLearnedSpelling.key] = false
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    let fresh = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(), applicationDirectoryURL: dir,
                                containerURL: nil, context: .init(useZenzai: false))
    fresh.insertAtCursorPosition("きりぬき", inputStyle: .direct)
    #expect(fresh.previewCandidate?.text == "切り抜き")
    #expect(try ATOKBackspaceLearning.storedPreferences(in: dir) == [.init(reading: "キリヌキ", text: "切抜")])
}

@Test func atokSlashUsesTheImmediateCharacterAndKeepsShortcuts() {
    func slash(_ reading: String, committed: String = "") -> String {
        let context = ATOKSymbolContext(width: .halfWidth, punctuation: .legacy,
                                        readingBeforeCursor: reading, committedBeforeCursor: committed,
                                        overrides: ["/": .contextual])
        return pieces("/", context: context).inputString()
    }
    for text in ["", "日本語", "かな", "かな・・", "ABC ", "ABC\n"] {
        #expect(slash(text) == "・")
    }
    for text in ["A", "４", "ａ", "2026/12", "https:", "https:/", "abc/"] {
        #expect(slash(text) == "/")
    }
    #expect(slash("", committed: "A") == "/")
    #expect(slash("日", committed: "A") == "・")
    let context = ATOKSymbolContext(width: .halfWidth, punctuation: .legacy, overrides: ["/": .contextual, "?": .halfWidth])
    #expect(pieces("/", context: context, modifiers: .shift).inputString() == "?")
    #expect(pieces("/", context: context, modifiers: .option).inputString() == "／")
    #expect(pieces("/", context: context, modifiers: [.option, .shift]).inputString() == "…")
    #expect(pieces("/", context: context, language: .english).inputString() == "/")
}

@Test func atokSymbolOverridesAreIndependent() {
    var context = ATOKSymbolContext(width: .halfWidth, punctuation: .halfWidth, learnedWidths: ["!": true],
                                    overrides: ["/": .halfDot, ",": .japanese, ".": .fullWidth, "!": .learned, ":": .fullWidth])
    #expect("/,.!:;?".map { pieces(String($0), context: context).inputString() }.joined() == "･、．！：;?")
    context.overrides = ["/": .japanese]
    #expect(pieces("/", context: context).inputString() == "・")
    context.overrides = ["/": .fullWidth]
    #expect(pieces("/", context: context).inputString() == "／")
    context.overrides = [:]
    #expect(pieces("/", context: context).inputString() == "/")
}

@MainActor
@Test func atokTripleDotIsEditableAndKeepsRawSlashes() {
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(),
                                  applicationDirectoryURL: FileManager.default.temporaryDirectory,
                                  containerURL: nil, context: .init(useZenzai: false))
    let style = InputStyle.mapped(id: .defaultRomanToKana)
    func type(_ text: String, rule: Config.ATOKTripleDot.Value = .halfDots) {
        for character in text {
            let context = ATOKSymbolContext(width: .halfWidth, punctuation: .contextual,
                                            readingBeforeCursor: manager.atokTextBeforeCursor(in: .composing),
                                            overrides: ["/": .contextual])
            manager.insertAtCursorPosition(pieces: pieces(String(character), context: context), inputStyle: style, atokTripleDot: rule)
        }
    }
    type("a/")
    #expect(manager.convertTarget == "あ・")
    type("/")
    #expect(manager.convertTarget == "あ・・")
    type("/")
    #expect(manager.convertTarget == "あ･･･")
    manager.deleteBackwardFromCursorPosition()
    #expect(manager.convertTarget == "あ・・")
    type("/")
    #expect(manager.convertTarget == "あ･･･")
    manager.stopComposition()
    type("///")
    let state = manager.postConvert(.ten, from: .composing, inputStyle: style)
    #expect(manager.getCurrentMarkedText(inputState: state).map(\.content).joined() == "///")
    manager.stopComposition()
    type("///", rule: .ellipsis)
    #expect(manager.convertTarget == "…")
    manager.stopComposition()
    type("///", rule: .unchanged)
    #expect(manager.convertTarget == "・・・")
    manager.stopComposition()
    type("12/31")
    #expect(manager.convertTarget == "12/31")
    manager.stopComposition()
    manager.appendTemporaryEnglish("Api///")
    #expect(manager.convertTarget == "Api///")
}

#if AZOOKEY_ISOLATED_TESTS && os(macOS)
@MainActor
@Test func isolatedATOKSessionCanConvertAndCommitWithoutInputSourceSwitching() throws {
    #expect(Config.userDefaults === UserDefaults.standard)
    let directory = AppGroup.memoryDirectoryURL()
    #expect(directory.path.hasPrefix(FileManager.default.temporaryDirectory.path))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let defaults = Config.userDefaults
    let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
    var settings = previous
    settings[Config.KeyOperationStyle.key] = "atok"
    settings[Config.ATOKSymbolOverrides.key] = ["/": "contextual", "?": "halfWidth"]
    settings[Config.ATOKTripleDot.key] = "halfDots"
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(),
                                  applicationDirectoryURL: directory, containerURL: nil, context: .init(useZenzai: false))
    let style = InputStyle.mapped(id: .defaultRomanToKana)
    func type(_ text: String) {
        for ch in text {
            let ctx = ATOKSymbolContext(width: .halfWidth, punctuation: .contextual,
                                        readingBeforeCursor: manager.atokTextBeforeCursor(in: .composing),
                                        overrides: Config.ATOKSymbolOverrides().value)
            manager.insertAtCursorPosition(pieces: pieces(String(ch), context: ctx), inputStyle: style,
                                           atokTripleDot: Config.ATOKTripleDot().value)
        }
    }
    type("kanji")
    #expect(manager.convertTarget == "かんじ")
    let space = KeyEventCore(modifierFlags: [], characters: " ", charactersIgnoringModifiers: " ", keyCode: 49)
    let action = UserAction.getUserAction(eventCore: space, inputLanguage: .japanese, keyOperationStyle: .atok)
    let (command, _) = InputState.composing.event(eventCore: space, userAction: action, inputLanguage: .japanese,
                                                  liveConversionEnabled: false, enableDebugWindow: false,
                                                  enableSuggestion: false, keyOperationStyle: .atok)
    guard case .enterFirstCandidatePreviewMode = command else {
        Issue.record("Spaceで変換が開始されません")
        return
    }
    manager.insertCompositionSeparator(inputStyle: style, skipUpdate: false)
    manager.beginATOKClauses()
    let preview = manager.getCurrentMarkedText(inputState: .previewing).map(\.content).joined()
    #expect(preview.contains(where: ATOKReconversion.isKanji))
    manager.stopComposition()
    type("kana///")
    #expect(manager.commitMarkedText(inputState: .composing, learn: false) == "かな･･･")
}
#endif
