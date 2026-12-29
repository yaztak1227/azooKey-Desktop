@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
private func boundaryManager(_ reading: String, atok: Bool) -> SegmentsManager {
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(),
                                  applicationDirectoryURL: FileManager.default.temporaryDirectory,
                                  containerURL: nil, context: .init(useZenzai: false))
    manager.insertAtCursorPosition(reading, inputStyle: .direct)
    manager.insertCompositionSeparator(inputStyle: .direct)
    if atok { manager.beginATOKClauses() }
    manager.enterCandidateSelection(from: .previewing, inputStyle: .direct, atok: atok)
    return manager
}

@MainActor
@Test(arguments: [false, true])
func firstBoundaryEditUsesDisplayedCandidateReading(atok: Bool) {
    let manager = boundaryManager("たかはしゆうき", atok: atok)
    manager.editSegment(count: -1, atok: atok)
    guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting),
          let first = candidates.first else {
        Issue.record("境界編集後の候補がありません")
        return
    }
    #expect(first.data.map(\.ruby).joined().count == 3)
    manager.editSegment(count: 1, atok: atok)
    if atok,
       case .selecting(let restored, _) = manager.getCurrentCandidateWindow(inputState: .selecting) {
        #expect(restored.first?.data.map(\.ruby).joined().count == 4)
    }
    #expect(manager.getCurrentMarkedText(inputState: .selecting).map(\.content).joined().hasPrefix("高橋"))
}

@MainActor
@Test func romanStyleOnlyConsumesTheSelectedSurname() throws {
    let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(),
                                  applicationDirectoryURL: FileManager.default.temporaryDirectory,
                                  containerURL: nil, context: .init(useZenzai: false))
    let style = InputStyle.mapped(id: .defaultRomanToKana)
    manager.insertAtCursorPosition("takahashiyuuki", inputStyle: style)
    manager.enterCandidateSelection(from: .composing, inputStyle: style)
    #expect(manager.selectedCandidate?.data.map(\.ruby).joined() == "タカハシ")
    manager.requestSelectingAdditionalCandidates()
    let latin = try #require(manager.firstClauseToCommit(in: .selecting))
    #expect(latin.text == "takahashi")
    manager.prefixCandidateCommited(latin, leftSideContext: "")
    #expect(manager.convertTarget == "ゆうき")
}

@MainActor
@Test func standardEditedRangeDoesNotConsumeUnconvertedKana() throws {
    let manager = boundaryManager("しゅうせいする", atok: false)
    #expect(manager.selectedCandidate?.text == "修正する")
    manager.editSegment(count: -1)
    guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
        Issue.record("編集中の候補がありません")
        return
    }
    #expect(!choices.isEmpty)
    #expect(choices.allSatisfy { $0.data.map(\.ruby).joined() == "シュウセイス" })
    manager.requestSelectingRow(choices.count - 1)
    let chosen = try #require(manager.firstClauseToCommit(in: .selecting))
    manager.prefixCandidateCommited(chosen, leftSideContext: "")
    #expect(manager.convertTarget == "る")
}

@MainActor
@Test func atokRestoresExplicitLaterChoiceAfterBoundaryReturns() throws {
    let manager = boundaryManager("かみをきる", atok: true)
    #expect(manager.moveClause(1))
    manager.enterCandidateSelection(from: .previewing, inputStyle: .direct, atok: true)
    guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
        Issue.record("後続候補がありません")
        return
    }
    let index = try #require(candidates.firstIndex { $0.text == "着る" })
    manager.requestSelectingRow(index)
    #expect(manager.moveClause(-1))
    manager.editSegment(count: -1, atok: true)
    manager.editSegment(count: 1, atok: true)
    #expect(manager.moveClause(1))
    #expect(manager.previewCandidate?.text == "着る")
}

@MainActor
@Test(arguments: ["かみをきる", "あめがふる", "きょうのてんき"])
func atokRestoresInitialChoicesWhenBoundaryReturns(reading: String) {
    let manager = boundaryManager(reading, atok: true)
    let original = manager.getCurrentMarkedText(inputState: .selecting).map(\.content).joined()
    manager.editSegment(count: -1, atok: true)
    manager.editSegment(count: 1, atok: true)
    #expect(manager.getCurrentMarkedText(inputState: .selecting).map(\.content).joined() == original)
}

@MainActor
@Test(arguments: [("へんかんの", "変換の"), ("こうしょうは", "交渉は"),
                  ("しゅうせいする", "修正する")])
func atokKeepsWholePreviewSelectable(reading: String, expected: String) {
    let manager = boundaryManager(reading, atok: true)
    guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
        Issue.record("全文候補が表示されません")
        return
    }
    #expect(candidates.contains { $0.text == expected })
}

@MainActor
@Test(arguments: ["はしを", "かみを"])
func atokShortNounWithParticleAvoidsLoneParticle(reading: String) {
    let manager = boundaryManager(reading, atok: true)
    guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
        Issue.record("短い名詞の候補が表示されません")
        return
    }
    #expect(candidates.first?.text != String(reading.prefix(1)))
}
