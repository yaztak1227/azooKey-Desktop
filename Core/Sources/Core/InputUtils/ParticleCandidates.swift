import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// 候補を開いたときだけ、辞書で確認できる助詞付きの別表記を補う。
enum ParticleCandidates {
    // 長い読みを先に試し、「の」「で」などの途中で切らない。
    private static let suffixes = [
        "から", "まで", "より", "ので", "のに", "では", "には", "とは", "でも", "とも",
        "だけ", "しか", "こそ", "など", "は", "が", "を", "に", "で", "の", "と", "も", "へ"
    ]

    static func enrich(
        _ visible: [Candidate], reading: String, composingCount: ComposingCount,
        exactCandidates: [Candidate]? = nil, dictionary: (String) -> [Candidate]
    ) -> [Candidate] {
        guard !visible.isEmpty else { return visible }
        let exact = (exactCandidates ?? dictionary(reading)).filter {
            !$0.text.isEmpty && ATOKClauses.isAligned($0, with: reading)
        }
        // Zenzai にない同音語は、助詞のない単語でも全読み一致の辞書から取り戻す。
        var whole = exact.filter { $0.text.contains(where: ATOKReconversion.isKanji) }
        var combined: [Candidate] = []
        var limit = 8

        if let suffix = suffixes.first(where: { reading.hasSuffix($0) && reading.count > $0.count }) {
            let stemReading = String(reading.dropLast(suffix.count))
            let particle = dictionary(suffix).first {
                $0.text == suffix && ATOKClauses.isAligned($0, with: suffix)
                    && !$0.data.isEmpty && $0.data.allSatisfy {
                        CIDData.isJoshi(cid: $0.lcid) || CIDData.isJoshi(cid: $0.rcid)
                    }
            }
            // 語幹だけの変換で複数語をつないだ候補にまで助詞を足さない。
            // 例として「へん」「かん」を組み合わせた「変間の」などを除く。
            let stems = dictionary(stemReading).filter { candidate in
                guard candidate.data.count == 1, let word = candidate.data.first,
                      word.word == candidate.text, candidate.text.contains(where: ATOKReconversion.isKanji),
                      ATOKClauses.isAligned(candidate, with: stemReading) else { return false }
                // 固定版辞書の名詞（サ変接続、一般名詞、固有名詞、数など）。
                return (1283...CIDData.数.cid).contains(word.rcid) || word.metadata.contains(.isFromUserDictionary)
            }
            // 全文候補に実際の助詞末尾か「語幹＋助詞」の表記がある場合だけ結合する。
            let attested = exact.contains { candidate in
                candidate.text.count > suffix.count && candidate.text.hasSuffix(suffix)
                    && (hasParticleTail(candidate, suffix: suffix)
                        || stems.contains(where: { $0.text + suffix == candidate.text }))
            }
            if let particle, attested {
                whole = exact.filter { candidate in
                    guard let stem = candidate.data.first,
                          stem.word + suffix == candidate.text, stem.word.contains(where: ATOKReconversion.isKanji)
                    else { return false }
                    return hasParticleTail(candidate, suffix: suffix)
                }
                combined = stems.prefix(12).map { stem in
                    Candidate(text: stem.text + suffix, value: stem.value + particle.value,
                              composingCount: composingCount, lastMid: particle.lastMid,
                              data: stem.data + particle.data,
                              isLearningTarget: stem.isLearningTarget && particle.isLearningTarget)
                }
                limit = 12
            }
        }

        let hiragana = reading.toHiragana()
        let katakana = reading.toKatakana()
        let kanaIndex = visible.firstIndex { $0.text == hiragana || $0.text == katakana } ?? 3
        let learnedEnd = visible.lastIndex { candidate in
            candidate.data.contains {
                $0.metadata.contains(.isFromUserDictionary) || $0.metadata.contains(.isLearned)
            }
        }.map { $0 + 1 } ?? 0
        let protectedCount = min(visible.count, max(learnedEnd, max(1, min(3, kanaIndex))))
        let protected = Set(visible.prefix(protectedCount).map(\.text))
        var promoted: [Candidate] = []
        var seen = protected
        for var candidate in whole + combined {
            guard seen.insert(candidate.text).inserted else { continue }
            // 既存の候補が持つ手動辞書・学習のメタデータを残す。
            candidate = visible.dropFirst(protectedCount).first { $0.text == candidate.text } ?? candidate
            candidate.composingCount = composingCount
            promoted.append(candidate)
            if promoted.count == limit { break }
        }
        guard !promoted.isEmpty else { return visible }
        let texts = Set(promoted.map(\.text))
        return Array(visible.prefix(protectedCount)) + promoted
            + visible.dropFirst(protectedCount).filter { !texts.contains($0.text) }
    }

    private static func hasParticleTail(_ candidate: Candidate, suffix: String) -> Bool {
        for start in candidate.data.indices {
            let tail = candidate.data[start...]
            guard tail.map(\.word).joined() == suffix,
                  tail.map(\.ruby).joined().toKatakana() == suffix.toKatakana() else { continue }
            return tail.allSatisfy { CIDData.isJoshi(cid: $0.lcid) || CIDData.isJoshi(cid: $0.rcid) }
        }
        return false
    }
}
