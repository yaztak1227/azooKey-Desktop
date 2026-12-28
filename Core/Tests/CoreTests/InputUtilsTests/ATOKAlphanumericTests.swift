@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
@Test func atokAlphanumericWidthsAreIndependentOfPunctuationAndRomaji() throws {
    let defaults = Config.userDefaults
    let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    var settings = previous
    settings[Config.KeyOperationStyle.key] = Config.KeyOperationStyle.Value.atok.rawValue
    settings[Config.ATOKLetterWidth.key] = Config.ATOKAlphanumericWidth.fullWidth.rawValue
    settings[Config.ATOKDigitWidth.key] = Config.ATOKAlphanumericWidth.halfWidth.rawValue
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(),
                                  applicationDirectoryURL: FileManager.default.temporaryDirectory,
                                  containerURL: nil, context: .init(useZenzai: false))
    let style = InputStyle.mapped(id: .defaultRomanToKana)
    manager.insertAtCursorPosition(pieces: [.character("a")], inputStyle: style, atokDigits: true)
    manager.appendTemporaryEnglish("Ab3.14@ ")
    #expect(manager.convertTarget == "あＡｂ3.14@ ")
    manager.deleteBackwardFromCursorPosition()
    #expect(manager.convertTarget == "あＡｂ3.14@")
    let state = manager.postConvert(.ten, from: .composing, inputStyle: style, showChoices: true)
    #expect(manager.getCurrentMarkedText(inputState: state).map(\.content).joined() == "あａｂ3.14@")
    manager.requestSelectingNextCandidate()
    #expect(manager.getCurrentMarkedText(inputState: .selecting).map(\.content).joined() == "あＡＢ3.14@")
    manager.stopComposition()

    settings[Config.ATOKLetterWidth.key] = Config.ATOKAlphanumericWidth.halfWidth.rawValue
    settings[Config.ATOKDigitWidth.key] = Config.ATOKAlphanumericWidth.fullWidth.rawValue
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    manager.appendTemporaryEnglish("Ab3.14@")
    #expect(manager.convertTarget == "Ab３.１４@")
    manager.deleteBackwardFromCursorPosition()
    manager.deleteBackwardFromCursorPosition()
    #expect(manager.convertTarget == "Ab３.１")
    manager.stopComposition()
    manager.insertAtCursorPosition(pieces: "3.14".map(InputPiece.character), inputStyle: style, atokDigits: true)
    #expect(manager.convertTarget == "３.１４")
    #expect(manager.commitMarkedText(inputState: .composing, learn: false) == "３.１４")
    manager.insertAtCursorPosition(pieces: "123".map(InputPiece.character), inputStyle: style, atokDigits: false)
    #expect(manager.convertTarget == "123")
}

@MainActor
@Test func atokAlphanumericDefaultsToLearningAndLearnsEachKindFromExplicitConfirmations() throws {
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
    settings[Config.ATOKLetterWidth.key] = ""
    settings[Config.ATOKDigitWidth.key] = ""
    settings[Config.Learning.key] = try JSONEncoder().encode(Config.Learning.Value.inputAndOutput)
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
    #expect(Config.ATOKLetterWidth().value == .learned)
    #expect(Config.ATOKDigitWidth().value == .learned)
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(), applicationDirectoryURL: directory,
                                  containerURL: nil, context: .init(useZenzai: false))

    func widthCommit(_ text: String, _ function: UserAction.Function, learn: Bool = true, showChoices: Bool = false) -> String {
        manager.appendTemporaryEnglish(text)
        let state = manager.postConvert(function, from: .composing, inputStyle: .direct, showChoices: showChoices)
        return manager.commitMarkedText(inputState: state, learn: learn)
    }

    manager.appendTemporaryEnglish("A1")
    #expect(manager.convertTarget == "A1")
    manager.stopComposition()
    #expect(widthCommit("A", .nine) == "ａ")
    #expect(widthCommit("1", .nine, learn: false) == "１")
    #expect(widthCommit("1", .ten) == "1")
    #expect(widthCommit("A2", .ten, showChoices: true) == "ａ2")
    #expect(manager.learnedATOKSymbolWidths == ["latinLetters": true, "decimalDigits": false])
    manager.appendTemporaryEnglish("A1")
    #expect(manager.convertTarget == "Ａ1")
    manager.stopComposition()
    #expect(widthCommit("42", .nine) == "４２")
    let data = try Data(contentsOf: directory.appendingPathComponent("atok-symbol-widths.json"))
    #expect(try JSONDecoder().decode([String: Bool].self, from: data) == ["latinLetters": true, "decimalDigits": true])

    settings[Config.Learning.key] = try JSONEncoder().encode(Config.Learning.Value.onlyOutput)
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    #expect(widthCommit("B3", .ten) == "b3")
    #expect(manager.learnedATOKSymbolWidths == ["latinLetters": true, "decimalDigits": true])
    settings[Config.Learning.key] = try JSONEncoder().encode(Config.Learning.Value.nothing)
    defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    manager.appendTemporaryEnglish("B3")
    #expect(manager.convertTarget == "B3")
    manager.stopComposition()
    manager.resetLearningData()
    #expect(try ATOKSymbolWidthLearning.widths(in: directory).isEmpty)
}

@Test func atokFullWidthSettingsPreserveNumberedCandidateSelection() {
    let event = KeyEventCore(modifierFlags: [], characters: "1", charactersIgnoringModifiers: "1", keyCode: 18)
    let results = InputState.selecting.event(eventCore: event, userAction: .number(.one), inputLanguage: .japanese,
                                            liveConversionEnabled: false, enableDebugWindow: false,
                                            enableSuggestion: false, keyOperationStyle: .atok)
    guard case .selectNumberCandidate(1) = results.0 else {
        Issue.record("数字キーで候補を選択できません")
        return
    }
}
