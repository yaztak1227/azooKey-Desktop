@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
struct ConversionCandidateLoopTests {
    // Candidate lookup, selection, marked text and commit form one conversion loop.
    @Test func particleBoundHomonymsRemainSelectable() throws {
        let entries: [(reading: String, words: [String])] = [
            ("じょし", ["助詞"]),
            ("きしゃ", ["記者", "汽車"]),
            ("かみ", ["髪", "紙"]),
            ("はし", ["箸"]),
            ("こうかい", ["航海"]),
            ("かんじ", ["漢字"]),
            ("へんかん", ["変換"]),
            ("こうしょう", ["交渉"]),
            ("しき", ["式"])
        ]
        let particles = ["が", "は", "を", "の", "に", "で", "と", "も", "へ"]
        let converter = KanaKanjiConverter.withDefaultDictionary()
        var checked = 0

        for entry in entries {
            for particle in particles {
                for word in entry.words {
                    let reading = entry.reading + particle
                    let expected = word + particle
                    var context = SegmentsManager.Context(useZenzai: false)
                    context.atokPredictionEnabled = false
                    let manager = SegmentsManager(
                        kanaKanjiConverter: converter,
                        applicationDirectoryURL: FileManager.default.temporaryDirectory,
                        containerURL: nil,
                        context: context
                    )
                    manager.insertAtCursorPosition(reading, inputStyle: .direct)
                    manager.insertCompositionSeparator(inputStyle: .direct)
                    manager.beginATOKClauses()
                    manager.requestSetCandidateWindowState(visible: false)
                    #expect(!manager.moveClause(1), "Unexpected split: \(reading)")

                    manager.enterCandidateSelection(from: .previewing, inputStyle: .direct, atok: true)
                    guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
                        Issue.record("No conversion candidates: \(reading)")
                        continue
                    }
                    let matches = candidates.indices.filter { candidates[$0].text == expected }
                    guard matches.count == 1, let index = matches.first else {
                        Issue.record("Expected exactly one \(expected) candidate for \(reading); got \(matches.count)")
                        continue
                    }
                    #expect(index < CandidatePage.size, "\(expected) fell off the first page: rank \(index + 1)")
                    let candidate = candidates[index]
                    #expect(candidate.data.map(\.ruby).joined().toKatakana() == reading.toKatakana(),
                            "Candidate reading differs: \(expected) for \(reading)")

                    manager.requestSelectingRow(index)
                    let marked = manager.getCurrentMarkedText(inputState: .selecting)
                    #expect(marked.map(\.content).joined() == expected, "Selected text differs: \(reading)")
                    #expect(marked.filter { $0.focus == .focused }.map(\.content).joined() == expected,
                            "Focused text differs: \(reading)")
                    #expect(manager.commitMarkedText(inputState: .selecting, learn: false) == expected,
                            "Committed text differs: \(reading)")
                    #expect(manager.isEmpty)
                    checked += 1
                }
            }
        }
        #expect(checked == 99)
    }
}
