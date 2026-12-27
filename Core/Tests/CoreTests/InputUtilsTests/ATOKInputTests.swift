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
