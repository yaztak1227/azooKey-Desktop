import KanaKanjiConverterModuleWithDefaultDictionary

/// 変換中の各文節。読みは元のかな列、表記はユーザが最後に選んだ候補。
struct ATOKClauses {
    struct Part {
        let reading: String
        var choice: Candidate
        var spellings: [String] { [choice.text, reading.toHiragana(), reading.toKatakana()] }
    }

    var parts: [Part]
    var original: Candidate?
    var focus = 0
    var alternatives: [Candidate] = []

    var current: Part { parts[focus] }
    var start: Int { parts.prefix(focus).reduce(0) { $0 + $1.reading.count } }
    var prefix: String { parts.prefix(focus).map(\.choice.text).joined() }
    var suffix: String { parts.dropFirst(focus + 1).map(\.choice.text).joined() }

    /// 「私 / は学校 / に行きます」のような辞書の連結語を、助詞の直後で区切れるようにする。
    private static func separateParticles(_ data: [DicdataElement]) -> [DicdataElement] {
        let particles = ["から", "まで", "より", "では", "には", "とは", "は", "が", "を", "に", "へ", "で", "と", "も", "の"]
        var result: [DicdataElement] = []
        for item in data {
            guard !result.isEmpty, CIDData.isJoshi(cid: item.lcid), item.lcid != item.rcid,
                  let particle = particles.first(where: { item.word.hasPrefix($0) }),
                  item.word.count > particle.count, item.ruby.count > particle.count,
                  item.ruby.hasPrefix(particle.toKatakana()) else {
                result.append(item)
                continue
            }
            result.append(.init(word: particle, ruby: particle.toKatakana(), cid: item.lcid,
                                mid: MIDData.一般.mid, value: item.value()))
            var stem = item
            stem.word.removeFirst(particle.count)
            stem.ruby.removeFirst(particle.count)
            stem.lcid = CIDData.一般名詞.cid
            result.append(stem)
        }
        return result
    }

    /// 学習で隣の文節と結合された場合は、同じ読みの候補から境界だけを復元する。
    /// 前後から照合しても複数の表記が未解決なら、推測で区切らない。
    static func restoringBoundaries(of candidate: Candidate, reading: String, alternatives: [Candidate]) -> [Part] {
        let initial = split(candidate, reading: reading)
        guard candidate.data.map(\.ruby).joined().toKatakana() == reading.toKatakana(),
              candidate.data.map(\.word).joined() == candidate.text else { return initial }
        for alternative in alternatives.prefix(12) {
            var parts = split(alternative, reading: reading)
            guard parts.count > initial.count else { continue }
            var text = candidate.text[...]
            var range = parts.indices
            while let first = range.first, let last = range.last {
                let index: Int
                let word: String
                if first == last {
                    guard !text.isEmpty else { break }
                    (index, word) = (first, String(text))
                } else if let match = parts[first].spellings.first(where: { text.hasPrefix($0) }) {
                    (index, word) = (first, match)
                } else if let match = parts[last].spellings.first(where: { text.hasSuffix($0) }) {
                    (index, word) = (last, match)
                } else {
                    break
                }
                if parts[index].choice.text != word {
                    let ruby = parts[index].reading.toKatakana()
                    parts[index].choice = Candidate(text: word, value: candidate.value,
                        composingCount: .surfaceCount(ruby.count), lastMid: candidate.lastMid,
                        data: [.init(word: word, ruby: ruby, cid: CIDData.一般名詞.cid,
                                     mid: candidate.lastMid, value: candidate.value)])
                }
                if index == first {
                    text = text.dropFirst(word.count)
                    range = range.dropFirst()
                } else {
                    text = text.dropLast(word.count)
                    range = range.dropLast()
                }
            }
            if range.isEmpty && text.isEmpty { return parts }
        }
        return initial
    }

    /// テンプレート展開や読み補正で元の文字列と対応しない候補は分割しない。
    static func split(_ candidate: Candidate, reading: String) -> [Part] {
        let whole = [Part(reading: reading, choice: candidate)]
        guard candidate.data.map(\.word).joined() == candidate.text,
              candidate.data.map(\.ruby).joined().toKatakana() == reading.toKatakana() else { return whole }
        var data = separateParticles(candidate.data)[...]
        var remaining = reading[...]
        var parts: [Part] = []
        while !data.isEmpty {
            var clause = Candidate.makePrefixClauseCandidate(data: data)
            let count = clause.rubyCount
            guard count > 0, count <= remaining.count, !clause.text.isEmpty else { return whole }
            clause.isLearningTarget = candidate.isLearningTarget
            parts.append(Part(reading: String(remaining.prefix(count)), choice: clause))
            remaining = remaining.dropFirst(count)
            data = data.dropFirst(clause.data.count)
        }
        return parts.count > 1 && remaining.isEmpty ? parts : whole
    }

    func joined(selected: Candidate?, throughFocus: Bool, inputCount: Int) -> Candidate {
        let end = throughFocus ? focus + 1 : parts.count
        let choices = (0..<end).map { $0 == focus ? selected ?? current.choice : parts[$0].choice }
        let count: ComposingCount = end == parts.count ? .inputCount(inputCount)
            : .surfaceCount(start + current.reading.count)
        let text = choices.map(\.text).joined()
        if end == parts.count, var original, text == original.text {
            original.composingCount = count
            return original
        }
        return Candidate(text: text, value: 0, composingCount: count,
                         lastMid: choices.last?.lastMid ?? 0, data: choices.flatMap(\.data),
                         isLearningTarget: choices.allSatisfy(\.isLearningTarget))
    }
}
