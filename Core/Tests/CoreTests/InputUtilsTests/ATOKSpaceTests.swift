@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private func routeSpace(_ state: InputState = .none, width: Config.ATOKSpaceWidth.Value, shifted: Bool = false,
                        legacyFullWidth: Bool = true, before: String = "", learned: Bool? = nil,
                        language: InputLanguage = .japanese, style: Config.KeyOperationStyle.Value = .atok,
                        englishBlank: Bool? = nil) -> ClientAction {
    let event = KeyEventCore(modifierFlags: shifted ? [.shift] : [], characters: " ",
                             charactersIgnoringModifiers: " ", keyCode: 49)
    let context = ATOKInputContext(shiftEnglishEnabled: englishBlank != nil, typingEnglish: englishBlank != nil,
                                   spaceInsertsBlank: englishBlank ?? false,
                                   idleSpace: .init(width: width, committedBeforeCursor: before, learnedFullWidth: learned))
    return state.event(eventCore: event, userAction: .space(prefersFullWidthWhenInput: legacyFullWidth),
                       inputLanguage: language, liveConversionEnabled: false, enableDebugWindow: false,
                       enableSuggestion: false, keyOperationStyle: style, atok: context).0
}

private func inserted(_ action: ClientAction) -> String? {
    if case .insertWithoutMarkedText(let string) = action { return string }
    return nil
}

@Test func atokSpaceWidthHasFixedLegacyAndContextualModes() {
    #expect(inserted(routeSpace(width: .halfWidth)) == " ")
    #expect(inserted(routeSpace(width: .halfWidth, shifted: true)) == "　")
    #expect(inserted(routeSpace(width: .fullWidth, legacyFullWidth: false)) == "　")
    #expect(inserted(routeSpace(width: .fullWidth, shifted: true)) == " ")
    #expect(inserted(routeSpace(width: .legacy, legacyFullWidth: false)) == " ")
    #expect(inserted(routeSpace(width: .legacy, shifted: true, legacyFullWidth: true)) == "　")
    #expect(inserted(routeSpace(width: .contextual, before: "英語ABC")) == " ")
    #expect(inserted(routeSpace(width: .contextual, before: "１２")) == " ")
    #expect(inserted(routeSpace(width: .contextual, before: "ABC日本語")) == "　")
    #expect(inserted(routeSpace(width: .contextual, shifted: true, before: "かな")) == " ")
    #expect(inserted(routeSpace(width: .contextual, legacyFullWidth: false, before: "かな\n")) == " ")
    #expect(inserted(routeSpace(width: .contextual, legacyFullWidth: true)) == "　")
}

@Test func atokSpaceLearnsOnlyAnExplicitWidthChoice() {
    #expect(inserted(routeSpace(width: .learned, learned: false)) == " ")
    #expect(inserted(routeSpace(width: .learned, learned: true)) == "　")
    #expect(inserted(routeSpace(width: .learned, legacyFullWidth: false)) == " ")
    guard case .insertAndLearnATOKSpace(fullWidth: true) = routeSpace(width: .learned, shifted: true, learned: false),
          case .insertAndLearnATOKSpace(fullWidth: false) = routeSpace(width: .learned, shifted: true, learned: true),
          case .insertAndLearnATOKSpace(fullWidth: true) = routeSpace(width: .learned, shifted: true) else {
        Issue.record("学習モードでShift＋Spaceが明示的な幅の選択になりません")
        return
    }
}

@Test func atokSpaceWidthLeavesCandidateNavigationAndEnglishSpaceIntact() {
    #expect(inserted(routeSpace(width: .fullWidth, language: .english)) == " ")
    #expect(inserted(routeSpace(width: .fullWidth, legacyFullWidth: false, style: .standard)) == " ")
    guard case .enterFirstCandidatePreviewMode = routeSpace(.composing, width: .fullWidth),
          case .enterCandidateSelectionMode = routeSpace(.previewing, width: .fullWidth),
          case .enterPreviousCandidateMode = routeSpace(.previewing, width: .learned, shifted: true),
          case .selectNextCandidate = routeSpace(.selecting, width: .fullWidth),
          case .selectPrevCandidate = routeSpace(.selecting, width: .learned, shifted: true),
          case .appendTemporaryEnglish(" ") = routeSpace(.composing, width: .fullWidth, englishBlank: true),
          case .postConvert(.ten, showChoices: true) = routeSpace(.composing, width: .fullWidth, englishBlank: false) else {
        Issue.record("スペース幅の設定が候補操作または一時英語入力に影響しています")
        return
    }
    let tab = KeyEventCore(modifierFlags: [], characters: "\t", charactersIgnoringModifiers: "\t", keyCode: 48)
    let result = InputState.composing.event(
        eventCore: tab, userAction: .tab, inputLanguage: .japanese,
        liveConversionEnabled: false, enableDebugWindow: false, enableSuggestion: false, keyOperationStyle: .atok,
        atok: .init(hasPredictions: true, idleSpace: .init(width: .fullWidth))
    )
    guard case .selectPrediction(last: false, commit: false) = result.0 else {
        Issue.record("スペース幅の設定がTabによる省入力候補の選択に影響しています")
        return
    }
}

@MainActor
@Test func learnedATOKSpacePersistsAndRespectsHistorySettingsAndReset() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer {
        try? ATOKBackspaceLearning.resetPreferences(in: directory)
        try? FileManager.default.removeItem(at: directory)
    }
    let defaults = Config.userDefaults
    let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
    func setLearning(_ value: Config.Learning.Value) throws {
        var settings = previous
        settings[Config.Learning.key] = try JSONEncoder().encode(value)
        defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    }

    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(), applicationDirectoryURL: directory,
                                  containerURL: nil, context: .init(useZenzai: false))
    try setLearning(.inputAndOutput)
    manager.learnATOKSpaceWidth(fullWidth: true)
    #expect(manager.learnedATOKSymbolWidths[" "] == true)
    manager.learnATOKSpaceWidth(fullWidth: false)
    let data = try Data(contentsOf: directory.appendingPathComponent("atok-symbol-widths.json"))
    #expect(try JSONDecoder().decode([String: Bool].self, from: data) == [" ": false])

    try setLearning(.onlyOutput)
    manager.learnATOKSpaceWidth(fullWidth: true)
    #expect(manager.learnedATOKSymbolWidths[" "] == false)
    try setLearning(.nothing)
    manager.learnATOKSpaceWidth(fullWidth: true)
    #expect(manager.learnedATOKSymbolWidths[" "] == nil)
    try setLearning(.inputAndOutput)
    #expect(manager.learnedATOKSymbolWidths[" "] == false)
    manager.resetLearningData()
    #expect(manager.learnedATOKSymbolWidths[" "] == nil)
    #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("atok-symbol-widths.json").path))
}
