@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
struct ClauseRoundTripLoopTests {
    private let readings = """
    わたしはがっこうにいきます には かんじ まじゅつしき こっけん
    きりぬき てんき せいこう ぶんせつくぎり かんじへんかん
    かんじけんさく にほんごにゅうりょく ぶんしょうをかく きょうはいしゃにいく きょうはいいてんきです
    きのうはあめだった きょうのてんき あすのてんきははれ あめがふる はしをわたる
    かみをきる こうかいする かいぎにでる でんしゃにのる にわにはにわにわとりがいる
    ここではきものをぬぐ わたしのなまえは たかはしゆうき やまだたろう すずきいちろう
    さいとうたくみ おおたにしょうへい とうきょうと とうきょうとにすむ とうきょうとっきょきょかきょく
    しんかんせん しんおおさかえき きょうとだいがく かぶしきがいしゃ こうこうせい
    だいがくせい しゅうせいする じょうほうしょり かんきょうせってい にゅうりょくほうほう
    へんかんこうほ べんきょうする ひらがなとかんじ よろしくおねがいします ありがとうございます
    おはようございます おつかれさまです ありがとう・・・またね あい かん
    しょう にほんご しき にほんごのへんかん ぶんせつをくぎる
    こうほをえらぶ けんさくこうほ
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    private func manager() -> SegmentsManager {
        SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(),
                        applicationDirectoryURL: FileManager.default.temporaryDirectory,
                        containerURL: nil, context: .init(useZenzai: false))
    }

    private func marked(_ manager: SegmentsManager, state: InputState = .selecting) -> String {
        manager.getCurrentMarkedText(inputState: state).map(\.content).joined()
    }

    private func firstChoice(_ manager: SegmentsManager) -> Candidate? {
        guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting)
        else { return nil }
        return candidates.first
    }

    @Test func boundaryShrinksAndReturnsAcrossBothModes() {
        let manager = manager()
        #expect(readings.count == 62)
        for atok in [false, true] {
            for reading in readings {
                manager.insertAtCursorPosition(reading, inputStyle: .direct)
                if atok {
                    manager.insertCompositionSeparator(inputStyle: .direct)
                    manager.beginATOKClauses()
                    manager.requestSetCandidateWindowState(visible: false)
                }
                manager.enterCandidateSelection(from: atok ? .previewing : .composing,
                                                inputStyle: .direct, atok: atok)
                guard let original = firstChoice(manager) else {
                    Issue.record("初期候補がありません: \(reading), ATOK=\(atok)")
                    _ = manager.commitMarkedText(inputState: .selecting, learn: false)
                    continue
                }
                let originalText = marked(manager)
                let originalRuby = original.data.map(\.ruby).joined().toKatakana()
                let aligned = reading.toKatakana().hasPrefix(originalRuby)
                let originalLength = originalRuby.count
                #expect(!original.text.isEmpty, "\(reading), ATOK=\(atok)")
                manager.editSegment(count: -1, atok: atok)
                guard let shorter = firstChoice(manager) else {
                    Issue.record("縮小後の候補がありません: \(reading), ATOK=\(atok)")
                    _ = manager.commitMarkedText(inputState: .selecting, learn: false)
                    continue
                }
                let shorterRuby = shorter.data.map(\.ruby).joined().toKatakana()
                if aligned && originalLength > 1 {
                    #expect(shorterRuby == String(reading.toKatakana().prefix(originalLength - 1)),
                            "\(reading), ATOK=\(atok)")
                }
                #expect(marked(manager).contains(shorter.text), "\(reading), ATOK=\(atok)")
                manager.editSegment(count: 1, atok: atok)
                guard let restored = firstChoice(manager) else {
                    Issue.record("再拡大後の候補がありません: \(reading), ATOK=\(atok)")
                    _ = manager.commitMarkedText(inputState: .selecting, learn: false)
                    continue
                }
                let restoredRuby = restored.data.map(\.ruby).joined().toKatakana()
                if aligned && originalLength > 1 {
                    #expect(restoredRuby == originalRuby, "\(reading), ATOK=\(atok)")
                }
                #expect(marked(manager).contains(restored.text), "\(reading), ATOK=\(atok)")
                if aligned && originalLength > 1 || atok {
                    #expect(marked(manager) == originalText, "\(reading), ATOK=\(atok)")
                }
                _ = manager.commitMarkedText(inputState: .selecting, learn: false)
            }
        }
    }

    @Test func laterManualChoiceReturnsWithItsOriginalReadingRange() {
        let cases = [("かみをきる", "着る"), ("きょうはいいてんきです", "良い"),
                     ("はしをわたる", "渡る"), ("あめがふる", "降る"),
                     ("きょうはいしゃにいく", "歯医者に"), ("きょうのてんき", "転機"),
                     ("せんせいにしつもんする", "質問する"), ("ぶんしょうをかく", "書く"),
                     ("かんじをかく", "書く"), ("とうきょうとにすむ", "住む"),
                     ("にほんごをべんきょうする", "勉強する")]
        let manager = manager()
        #expect(cases.count == 11)
        for (reading, wanted) in cases {
            manager.insertAtCursorPosition(reading, inputStyle: .direct)
            manager.insertCompositionSeparator(inputStyle: .direct)
            manager.beginATOKClauses()
            manager.requestSetCandidateWindowState(visible: false)
            if reading == "あめがふる" {
                // The initial phrase is now one choice. Recreate the old
                // boundary explicitly before checking the user's second choice.
                #expect(manager.previewCandidate?.text == "雨が降る")
                #expect(!manager.moveClause(1))
                manager.editSegment(count: -1, atok: true)
                manager.editSegment(count: -1, atok: true)
                #expect(manager.previewCandidate?.data.map(\.ruby).joined() == "アメガ")
            }
            guard manager.moveClause(1) else {
                Issue.record("後続文節がありません: \(reading)")
                _ = manager.commitMarkedText(inputState: .previewing, learn: false)
                continue
            }
            manager.enterCandidateSelection(from: .previewing, inputStyle: .direct, atok: true)
            guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting),
                  candidates.count > 1 else {
                Issue.record("後続の選択肢がありません: \(reading)")
                _ = manager.commitMarkedText(inputState: .selecting, learn: false)
                continue
            }
            let index = candidates.firstIndex { $0.text == wanted && $0.text != candidates[0].text }
                ?? candidates.indices.dropFirst().first {
                    candidates[$0].text != candidates[0].text
                        && candidates[$0].text != candidates[$0].data.map(\.ruby).joined()
                } ?? 1
            manager.requestSelectingRow(index)
            let selected = marked(manager)
            #expect(manager.moveClause(-1), "\(reading)")
            manager.editSegment(count: -1, atok: true)
            manager.editSegment(count: 1, atok: true)
            #expect(marked(manager) == selected, "\(reading), \(candidates[index].text)")
            _ = manager.commitMarkedText(inputState: .selecting, learn: false)
        }
    }
}
