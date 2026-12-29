import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// 同梱する技術用語表から、モデルが落とした全文候補を補う。
enum TechnicalTermCandidates {
    private struct Entry {
        let reading: String
        let word: String
    }

    // TSV は一度だけ読み、変換ごとは読みの長さに比例する回数の辞書参照に抑える。
    private static func load(_ resource: String) -> [String: [Entry]] {
        guard let url = Bundle.module.url(forResource: resource, withExtension: "tsv",
                                          subdirectory: "TechnicalTerms"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var result: [String: [Entry]] = [:]
        for line in source.split(whereSeparator: \.isNewline).dropFirst() {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count == 2 else { continue }
            let reading = String(columns[0]).toHiragana()
            let word = String(columns[1])
            guard !reading.isEmpty, !word.isEmpty,
                  !result[reading, default: []].contains(where: { $0.word == word }) else { continue }
            result[reading, default: []].append(.init(reading: reading, word: word))
        }
        return result
    }

    private static let compounds = load("compounds")
    private static let entries = load("control_terms").merging(compounds, uniquingKeysWith: +)

    static var compoundReadings: [String] { Array(compounds.keys) }

    /// 複合語の表記を一意に選べる場合だけ自動分割に利用する。
    static func unambiguousCompound(for reading: String) -> String? {
        guard let found = compounds[reading], found.count == 1 else { return nil }
        return found[0].word
    }

    private static let readingLengths = Set(entries.keys.map(\.count)).sorted(by: >)

    static func enriched(
        _ candidates: [Candidate], reading: String, composingCount: ComposingCount,
        learnedPrefixes: [AutoLearnedUserDictionary.Entry],
        remainderCandidates: (String) -> [Candidate]
    ) -> [Candidate] {
        guard !reading.isEmpty else { return candidates }
        let normalized = reading.toHiragana()
        let count = normalized.count
        let keys = readingLengths.compactMap { length -> String? in
            guard length <= count else { return nil }
            let key = String(normalized.prefix(length))
            return entries[key] == nil ? nil : key
        }
        guard !keys.isEmpty || !learnedPrefixes.isEmpty else { return candidates }

        var added: [Candidate] = []
        func append(_ heads: [Candidate], length: Int) {
            let remainder = String(normalized.dropFirst(length))
            if remainder.isEmpty { added += heads; return }
            // 後続の辞書候補が助詞から始まる場合のみ、用語＋文の候補を作る。
            guard let first = remainder.first, "はがをにでのともへかよし".contains(first) else { return }
            let following = remainderCandidates(remainder).filter {
                ATOKClauses.isAligned($0, with: remainder)
                    && $0.data.first.map { CIDData.isJoshi(cid: $0.lcid) } == true
            }
            for head in heads {
                for tail in following.prefix(3) {
                    added.append(Candidate(text: head.text + tail.text, value: head.value + tail.value,
                                           composingCount: composingCount, lastMid: tail.lastMid,
                                           data: head.data + tail.data,
                                           isLearningTarget: head.isLearningTarget && tail.isLearningTarget))
                }
            }
        }
        for entry in learnedPrefixes.prefix(3) {
            append([entry.candidate(composingCount: composingCount)], length: entry.reading.count)
        }
        for key in keys.prefix(3) {
            guard let terms = entries[key] else { continue }
            append(terms.prefix(3).map { term($0, composingCount: composingCount) }, length: key.count)
        }
        guard !added.isEmpty else { return candidates }

        // 表記が同じでも「魔術｜ループを」などに分かれた解析は一語に置き換える。
        // 先頭の学習候補と手動登録語はそのまま保護する。
        let fixedCount = candidates.prefix {
            $0.data.contains { $0.metadata.contains(.isLearned) || $0.metadata.contains(.isFromUserDictionary) }
        }.count
        var result = Array(candidates.prefix(fixedCount))
        var seen = Set(result.map(\.text))
        for candidate in added.prefix(12) {
            guard seen.insert(candidate.text).inserted else { continue }
            let original = candidates.first {
                $0.text == candidate.text && $0.data.first?.word == candidate.data.first?.word
                    && $0.data.first?.ruby == candidate.data.first?.ruby
            }
            result.append(original ?? candidate)
        }
        result += candidates.dropFirst(fixedCount).filter { seen.insert($0.text).inserted }
        return result
    }

    private static func term(_ entry: Entry, composingCount: ComposingCount) -> Candidate {
        let ruby = entry.reading.toKatakana()
        let item = DicdataElement(word: entry.word, ruby: ruby, cid: CIDData.一般名詞.cid,
                                  mid: MIDData.一般.mid, value: 0)
        return Candidate(text: entry.word, value: 0, composingCount: composingCount,
                         lastMid: MIDData.一般.mid, data: [item])
    }
}
