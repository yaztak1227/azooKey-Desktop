import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@Test(arguments: [InputState.previewing, .selecting], [false, true])
func atokBackspaceCancelsConversion(_ state: InputState, _ liveConversionEnabled: Bool) {
    let event = KeyEventCore(modifierFlags: [], characters: nil, charactersIgnoringModifiers: nil, keyCode: 51)
    let (action, callback) = state.event(
        eventCore: event,
        userAction: .backspace,
        inputLanguage: .japanese,
        liveConversionEnabled: liveConversionEnabled,
        enableDebugWindow: false,
        enableSuggestion: false,
        keyOperationStyle: .atok
    )
    guard case .cancelConversion = action else {
        Issue.record("Expected conversion cancellation, got \(action)")
        return
    }
    guard case .transition(.composing) = callback else {
        Issue.record("Expected composing state, got \(callback)")
        return
    }
}

@Test(arguments: [InputState.previewing, .selecting])
func standardBackspaceStillDeletesReading(_ state: InputState) {
    let event = KeyEventCore(modifierFlags: [], characters: nil, charactersIgnoringModifiers: nil, keyCode: 51)
    let (action, _) = state.event(
        eventCore: event,
        userAction: .backspace,
        inputLanguage: .japanese,
        liveConversionEnabled: false,
        enableDebugWindow: false,
        enableSuggestion: false,
        keyOperationStyle: .standard
    )
    guard case .removeLastMarkedText = action else {
        Issue.record("Expected normal deletion, got \(action)")
        return
    }
}

@MainActor
@Test func cancelConversionRestoresReadingAfterCandidateSelection() {
    let manager = SegmentsManager(
        kanaKanjiConverter: .withDefaultDictionary(),
        applicationDirectoryURL: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
        containerURL: nil,
        context: .init(useZenzai: false)
    )
    manager.insertAtCursorPosition("kan", inputStyle: .mapped(id: .defaultRomanToKana))
    let reading = manager.convertTarget
    manager.enterCandidateSelection(from: .composing, inputStyle: .mapped(id: .defaultRomanToKana))
    manager.requestSelectingNextCandidate()
    manager.cancelConversion()

    #expect(manager.convertTarget == reading)
    #expect(manager.getCurrentMarkedText(inputState: .composing).map(\.content).joined() == reading)
    guard case .hidden = manager.getCurrentCandidateWindow(inputState: .composing) else {
        Issue.record("Candidate window should be hidden after cancellation")
        return
    }
}

@MainActor
@Test func cancelConversionRestoresReadingAfterSegmentEdit() {
    let manager = SegmentsManager(
        kanaKanjiConverter: .withDefaultDictionary(),
        applicationDirectoryURL: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
        containerURL: nil,
        context: .init(useZenzai: false)
    )
    manager.insertAtCursorPosition("とうきょう", inputStyle: .direct)
    let reading = manager.convertTarget
    manager.editSegment(count: -1)
    manager.cancelConversion()

    #expect(manager.convertTarget == reading)
    #expect(manager.getCurrentMarkedText(inputState: .composing).map(\.content).joined() == reading)
}
