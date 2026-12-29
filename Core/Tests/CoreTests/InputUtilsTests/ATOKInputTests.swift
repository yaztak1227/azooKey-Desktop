import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
private func makeManager() -> SegmentsManager {
    SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(),
                    applicationDirectoryURL: FileManager.default.temporaryDirectory,
                    containerURL: nil, context: .init(useZenzai: false))
}

private func route(_ state: InputState, _ key: UInt16, _ text: String?,
                   _ flags: KeyEventCore.ModifierFlag = [], context: ATOKInputContext = .init(shiftEnglishEnabled: true),
                   style: Config.KeyOperationStyle.Value = .atok) -> (ClientAction, ClientActionCallback) {
    let event = KeyEventCore(modifierFlags: flags, characters: text, charactersIgnoringModifiers: text?.lowercased(), keyCode: key)
    return state.event(eventCore: event,
                       userAction: UserAction.getUserAction(eventCore: event, inputLanguage: .japanese, keyOperationStyle: style),
                       inputLanguage: .japanese, liveConversionEnabled: false, enableDebugWindow: false,
                       enableSuggestion: false, keyOperationStyle: style, atok: context)
}

@Test func shiftTapExcludesUppercaseAndShortcuts() {
    var tracker = ShiftTapTracker()
    func changed(keyCode: UInt16, modifiers: KeyEventCore.ModifierFlag) -> Bool {
        tracker.flagsChanged(keyCode: keyCode, modifiers: modifiers)
    }
    #expect(!changed(keyCode: 56, modifiers: [.shift]))
    tracker.keyDown()
    #expect(!changed(keyCode: 56, modifiers: []))
    #expect(!changed(keyCode: 56, modifiers: [.shift]))
    #expect(!changed(keyCode: 55, modifiers: [.shift, .command]))
    #expect(!changed(keyCode: 56, modifiers: [.command]))
    #expect(!changed(keyCode: 60, modifiers: [.shift]))
    #expect(changed(keyCode: 60, modifiers: []))
}

@MainActor
@Test func mixedEnglishRemainsEditableUntilReturn() {
    let manager = makeManager()
    manager.insertAtCursorPosition("ここ", inputStyle: .direct)
    for (key, text, shift) in [(0, "A", true), (35, "p", false), (35, "p", false), (37, "l", false),
                               (14, "e", false), (18, "1", false), (47, ".", false), (18, "!", true)] {
        let context = ATOKInputContext(shiftEnglishEnabled: true, typingEnglish: manager.isTypingEnglish)
        guard case (.appendTemporaryEnglish(let piece), .transition(.composing)) =
                route(.composing, UInt16(key), text, shift ? [.shift] : [], context: context) else {
            Issue.record("English text was committed or lost")
            return
        }
        manager.appendTemporaryEnglish(piece)
    }
    #expect(manager.getCurrentMarkedText(inputState: .composing).map(\.content).joined() == "ここApple1.!")
    manager.deleteBackwardFromCursorPosition()
    #expect(manager.convertTarget == "ここApple1.")
    manager.endTemporaryEnglish()
    manager.insertAtCursorPosition("desu", inputStyle: .mapped(id: .defaultRomanToKana))
    #expect(manager.convertTarget == "ここApple1.です")
    #expect(!manager.isTypingEnglish)
    manager.stopComposition()
    manager.appendTemporaryEnglish("B")
    manager.deleteBackwardFromCursorPosition()
    #expect(!manager.isTypingEnglish)
    #expect(manager.isEmpty)
}

@Test(arguments: [Config.KeyOperationStyle.Value.standard, .atok])
func pageShortcutsKeepNumberPadAndCharacterStylesSeparate(_ style: Config.KeyOperationStyle.Value) {
    for (number, code) in [UInt16(82), 83, 84, 85, 86, 87, 88, 89, 91, 92].enumerated() {
        guard case (.selectNumberCandidate(let selected), _) = route(.selecting, code, String(number), style: style),
              case (.appendPieceToMarkedText, _) = route(.composing, code, String(number), style: style) else {
            Issue.record("Unexpected keypad action for \(number)")
            continue
        }
        #expect(selected == number)
    }
    guard case (.showCharacterStyleCandidates, .fallthrough) = route(.selecting, 49, " ", [.control, .shift], style: style),
          case (.selectCandidatePage(-1), _) = route(.selecting, 116, nil, style: style),
          case (.selectCandidatePage(1), _) = route(.selecting, 121, nil, style: style),
          case (.fallthrough, _) = route(.selecting, 83, "1", [.command], style: style) else {
        Issue.record("Page navigation or character style shortcut was intercepted")
        return
    }
}

@Test func shiftSpaceAndCommandsDoNotStartEnglish() {
    guard case (.selectPrevCandidate, _) = route(.selecting, 49, " ", [.shift]),
          case (.selectCandidatePage(-1), _) = route(.selecting, 49, " ", [.option, .shift]),
          case (.fallthrough, _) = route(.composing, 0, "A", [.shift, .command]),
          case (.appendPieceToMarkedText, _) = route(.composing, 18, "!", [.shift]),
          case (.appendPieceToMarkedText, _) = route(.composing, 0, "A", [.shift], context: .init()) else {
        Issue.record("Shift shortcuts should keep their own key assignments")
        return
    }
}

@MainActor
@Test func englishSpaceOffersCaseChoicesAndCanInsertBlank() {
    var context = ATOKInputContext(shiftEnglishEnabled: true, typingEnglish: true)
    guard case (.postConvert(.ten, showChoices: true), _) = route(.composing, 49, " ", context: context) else {
        Issue.record("Expected case choices")
        return
    }
    context.spaceInsertsBlank = true
    guard case (.appendTemporaryEnglish(" "), _) = route(.composing, 49, " ", context: context),
          case (.postConvert(.ten, showChoices: true), _) = route(.composing, 49, " ", [.option], context: context) else {
        Issue.record("Option+Space should still show case choices")
        return
    }
    let manager = makeManager()
    manager.appendTemporaryEnglish("iPhone")
    let state = manager.postConvert(.ten, from: .composing, inputStyle: .direct, showChoices: true)
    guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: state) else {
        Issue.record("Missing case choices")
        return
    }
    #expect(choices.map(\.text) == ["iphone", "IPHONE", "Iphone", "iPhone"])
    manager.cancelConversion()
    #expect(manager.convertTarget == "iPhone")
    #expect(manager.isTypingEnglish)
    #expect(manager.commitMarkedText(inputState: .composing) == "iPhone")
    #expect(!manager.isTypingEnglish)
}

@Test(arguments: [InputState.composing, .previewing, .selecting])
func functionKeysNeverCommitATOKConversion(_ state: InputState) {
    for key in [UInt16(97), 98, 100, 101, 109] {
        guard case (.postConvert, .fallthrough) = route(state, key, nil) else {
            Issue.record("Function key should leave text marked")
            return
        }
    }
    guard case (.submitHalfWidthRomanCandidate, _) = route(state, 109, nil, style: .standard),
          case (.postConvert(.ten, showChoices: false), _) = route(state, 33, "@", [.control]) else {
        Issue.record("Incorrect style-specific F10 mapping")
        return
    }
}

@MainActor
@Test func postConversionCyclesWithoutChangingTheReading() {
    let manager = makeManager()
    let style = InputStyle.mapped(id: .defaultRomanToKana)
    manager.insertAtCursorPosition("tomato", inputStyle: style)
    manager.insertCompositionSeparator(inputStyle: style)
    var state = InputState.previewing
    let steps: [(UserAction.Function, String)] = [
        (.seven, "トマト"), (.seven, "トマと"), (.eight, "ﾄﾏﾄ"), (.six, "とまと"),
        (.nine, "ｔｏｍａｔｏ"), (.ten, "tomato"), (.ten, "TOMATO"), (.ten, "Tomato"), (.ten, "tomato")
    ]
    for (key, expected) in steps {
        state = manager.postConvert(key, from: state, inputStyle: style)
        #expect(manager.getCurrentMarkedText(inputState: state).map(\.content).joined() == expected)
        #expect(manager.convertTarget == "とまと")
    }
    manager.cancelConversion()
    #expect(manager.convertTarget == "とまと")
    state = manager.postConvert(.ten, from: .composing, inputStyle: style)
    #expect(manager.commitMarkedText(inputState: state) == "tomato")
    #expect(manager.isEmpty)
}

@MainActor
@Test func focusedSegmentUsesOnlyItsOwnRomanInput() {
    let manager = makeManager()
    let style = InputStyle.mapped(id: .defaultRomanToKana)
    manager.insertAtCursorPosition("tomatowo", inputStyle: style)
    manager.editSegment(count: -1)
    _ = manager.getCurrentMarkedText(inputState: .selecting)
    var state = manager.postConvert(.ten, from: .selecting, inputStyle: style)
    #expect(manager.getCurrentMarkedText(inputState: state).map(\.content).joined() == "tomatoを")
    state = manager.postConvert(.ten, from: state, inputStyle: style)
    #expect(manager.getCurrentMarkedText(inputState: state).map(\.content).joined() == "TOMATOを")
    manager.cancelConversion()
    #expect(manager.convertTarget == "とまとを")
}

@Test func atokReadingAndConversionHaveDifferentArrowActions() {
    guard case (.moveReadingCursor(-1), _) = route(.composing, 123, nil),
          case (.moveReadingCursor(.max), _) = route(.composing, 124, nil, [.control]),
          case (.deleteForward, _) = route(.composing, 5, "g", [.control]),
          case (.editSegment(-1), _) = route(.previewing, 123, nil),
          case (.submitFirstClause, _) = route(.previewing, 125, nil),
          case (.submitFirstClause, _) = route(.selecting, 125, nil),
          case (.selectNextCandidate, _) = route(.selecting, 125, nil, [.control]),
          case (.selectNextCandidate, _) = route(.selecting, 125, nil, style: .standard),
          case (.submitFirstClause, _) = route(.selecting, 45, "n", [.control]),
          case (.showDictionaryComment(false), _) = route(.selecting, 13, "w", [.control]),
          case (.scrollDictionaryComment(1), _) = route(.selecting, 121, nil, [.control, .shift]),
          case (.showDictionaryComment(true), _) = route(.previewing, 119, nil, [.shift]),
          case (.commitWithoutLearning, _) = route(.selecting, 36, "\r", [.option]),
          case (.fallthrough, _) = route(.none, 13, "w", [.control]) else {
        Issue.record("ATOK key routing differs from the current input state")
        return
    }
}

@MainActor
@Test func editMiddleAndCancelRestoresCursor() {
    let manager = makeManager()
    manager.insertAtCursorPosition("あいえお", inputStyle: .direct)
    manager.moveReadingCursor(-2)
    manager.insertAtCursorPosition("u", inputStyle: .mapped(id: .defaultRomanToKana))
    #expect(manager.convertTarget == "あいうえお")
    manager.insertCompositionSeparator(inputStyle: .mapped(id: .defaultRomanToKana))
    manager.cancelConversion()
    #expect(manager.getCurrentMarkedText(inputState: .composing).selectionRange.location == 3)
    manager.deleteBackwardFromCursorPosition()
    #expect(manager.convertTarget == "あいえお")
    manager.deleteForward()
    #expect(manager.convertTarget == "あいお")
    manager.appendTemporaryEnglish("Apple")
    #expect(manager.convertTarget == "あいAppleお")
    let state = manager.postConvert(.ten, from: .composing, inputStyle: .direct)
    #expect(manager.getCurrentMarkedText(inputState: state).map(\.content).joined() == "あいappleお")
    manager.cancelConversion()
    manager.moveReadingCursor(.min)
    manager.deleteBackwardFromCursorPosition()
    #expect(manager.convertTarget == "あいAppleお")
    manager.moveReadingCursor(.max)
    manager.deleteForward()
    #expect(manager.convertTarget == "あいAppleお")
}

@Test func atokPredictionKeysAreScopedToTheVisibleList() {
    let shown = ATOKInputContext(hasPredictions: true)
    let selected = ATOKInputContext(selectingPrediction: true)
    guard case (.fallthrough, _) = route(.none, 48, "\t", context: shown),
          case (.selectPrediction(false, false), .transition(.selecting)) = route(.composing, 48, "\t", context: shown),
          case (.selectPrediction(true, false), _) = route(.composing, 48, "\t", [.shift], context: shown),
          case (.selectPrediction(false, false), _) = route(.composing, 125, nil, context: shown),
          case (.selectPrediction(false, true), .transition(.none)) = route(.composing, 36, "\r", [.shift], context: shown),
          case (.selectPrediction(false, true), _) = route(.composing, 36, "\r", [.control], context: shown),
          case (.selectNextCandidate, _) = route(.selecting, 48, "\t", context: selected),
          case (.selectPrevCandidate, _) = route(.selecting, 48, "\t", [.shift], context: selected),
          case (.selectNextCandidate, _) = route(.selecting, 125, nil, context: selected),
          case (.submitSelectedCandidate, _) = route(.selecting, 36, "\r", context: selected),
          case (.cancelConversion, _) = route(.selecting, 51, nil, context: selected),
          case (.cancelConversion, _) = route(.selecting, 53, nil, context: selected),
          case (.acceptPredictionCandidate, _) = route(.composing, 48, "\t", context: shown, style: .standard) else {
        Issue.record("省入力候補と通常変換でキーが競合しています")
        return
    }
}

@MainActor
@Test func atokDownKeepsRemainingReading() throws {
    let manager = makeManager()
    manager.insertAtCursorPosition("きょうはいいてんきです", inputStyle: .direct)
    manager.insertCompositionSeparator(inputStyle: .direct)
    let first = try #require(manager.firstClauseToCommit(in: .previewing))
    #expect(manager.previewCandidate?.text.hasPrefix(first.text) == true)
    manager.prefixCandidateCommited(first, leftSideContext: "")
    #expect(!manager.isEmpty)
    #expect(manager.convertTarget.hasSuffix("です"))
}

@Test(arguments: [InputState.previewing, .selecting])
func atokClauseKeysAndFullCommit(_ state: InputState) {
    guard case (.moveClause(-1), _) = route(state, 123, nil, [.shift]),
          case (.moveClause(1), _) = route(state, 124, nil, [.shift]),
          case (.moveClause(.min), _) = route(state, 123, nil, [.control]),
          case (.moveClause(.max), _) = route(state, 124, nil, [.option]),
          case (.commitMarkedText, .transition(.none)) = route(state, 36, "\r"),
          case (.commitMarkedText, .transition(.none)) = route(state, 76, "\r"),
          case (.commitMarkedText, .transition(.none)) = route(state, 46, "m", [.control]),
          case (.commitWithoutLearning, _) = route(state, 36, "\r", [.option]),
          case (.submitFirstClause, _) = route(state, 125, nil),
          case (.submitSelectedCandidate, _) = route(.selecting, 36, "\r", style: .standard) else {
        Issue.record("文節移動または全文確定のキー割り当てが異なります")
        return
    }
}

@Test func atokUndoAndReconversionKeysAreScopedToIdle() {
    guard case .undoCommit = route(.none, 51, nil, [.control]).0,
          case .reconvert = route(.none, 16, "Y", [.control, .shift]).0,
          case .forgetMemory = route(.selecting, 51, nil, [.control]).0 else {
        Issue.record("確定後の操作と候補一覧の学習解除が競合しています")
        return
    }
    if case .undoCommit = route(.none, 51, nil, [.control], style: .standard).0 { Issue.record("標準設定") }
    if case .reconvert = route(.composing, 16, "Y", [.control, .shift]).0 { Issue.record("未確定中") }
}
