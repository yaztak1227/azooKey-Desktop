import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// 変換中の各文節。読みは元のかな列、表記はユーザが最後に選んだ候補。
struct ATOKClauses {
    struct Part {
        let reading: String
        var choice: Candidate
        var spellingVariant: ATOKBackspaceLearning.Entry?
        var isMiddleDotRun: Bool {
            reading.count >= 2 && reading.allSatisfy { $0 == "・" || $0 == "･" }
        }

        func middleDots(fullWidth: Bool) -> String {
            String(repeating: fullWidth ? "・" : "･", count: reading.count)
        }
        var spellings: [String] { [choice.text, reading.toHiragana(), reading.toKatakana()] }
    }

    var parts: [Part]
    var original: Candidate?
    var focus = 0
    var alternatives: [Candidate] = []
    var isReconversion = false
    /// A choice belongs to its exact reading range within this conversion session.
    private var manuallyChosenByRange: [ReadingRange: Candidate] = [:]
    private var initialChoiceByRange: [ReadingRange: Candidate] = [:]

    private struct ReadingRange: Hashable {
        let start: Int
        let reading: String
    }

    init(parts: [Part], original: Candidate? = nil, isReconversion: Bool = false) {
        self.parts = parts
        self.original = original
        self.isReconversion = isReconversion
        rememberInitialChoices()
    }

    mutating func rememberInitialChoices() {
        var offset = 0
        for part in parts {
            let range = ReadingRange(start: offset, reading: part.reading)
            if initialChoiceByRange[range] == nil { initialChoiceByRange[range] = part.choice }
            offset += part.reading.count
        }
    }

    mutating func rememberManualChoice(_ choice: Candidate) {
        manuallyChosenByRange[ReadingRange(start: start, reading: current.reading)] = choice
    }

    func rememberedChoice(start: Int, reading: String) -> Candidate? {
        let range = ReadingRange(start: start, reading: reading)
        return manuallyChosenByRange[range] ?? initialChoiceByRange[range]
    }

    var current: Part { parts[focus] }
    var start: Int { parts.prefix(focus).reduce(0) { $0 + $1.reading.count } }
    var prefix: String { parts.prefix(focus).map(\.choice.text).joined() }
    var suffix: String { parts.dropFirst(focus + 1).map(\.choice.text).joined() }

    /// 連続する中点には辞書の一文字単位の区切りを適用しない。
    static func separatingMiddleDots(in reading: String, splitText: (String) -> [Part]) -> [Part]? {
        guard reading.contains("・") || reading.contains("･") else { return nil }
        let runs = reading.ranges(of: /[・･]{2,}/)
        guard !runs.isEmpty else { return nil }
        var parts: [Part] = []
        var start = reading.startIndex
        for range in runs {
            if start < range.lowerBound {
                parts += splitText(String(reading[start..<range.lowerBound]))
            }
            let dots = String(reading[range])
            parts.append(Part(reading: dots, choice: verbatim(dots, reading: dots)))
            start = range.upperBound
        }
        if start < reading.endIndex { parts += splitText(String(reading[start...])) }
        return parts
    }

    static func verbatim(_ text: String, reading: String) -> Candidate {
        Candidate(text: text, value: 0, composingCount: .surfaceCount(reading.count),
                  lastMid: MIDData.一般.mid, data: [
                    .init(word: text, ruby: reading.toKatakana(), cid: CIDData.一般名詞.cid,
                          mid: MIDData.一般.mid, value: 0)
                  ], isLearningTarget: false)
    }

    static func isAligned(_ candidate: Candidate, with reading: String) -> Bool {
        candidate.data.map(\.word).joined() == candidate.text
            && candidate.data.map(\.ruby).joined().toKatakana() == reading.toKatakana()
    }

    /// 「私 / は学校 / に行きます」のような辞書の連結語を、助詞の直後で区切れるようにする。
    private static func separateParticles(_ data: [DicdataElement]) -> [DicdataElement] {
        let particles = ["から", "まで", "より", "では", "には", "とは", "は", "が", "を", "に", "へ", "で", "と", "も", "の"]
        var result: [DicdataElement] = []
        for item in data {
            guard !result.isEmpty, !item.metadata.contains(.isFromUserDictionary),
                  CIDData.isJoshi(cid: item.lcid), item.lcid != item.rcid,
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

    /// 「映画を見」のように助詞が語の内部に隠れた連結語を切り出す。
    /// 「男の子」等は形態素の途中で区切らず、前後の読みと照合する。
    private static func separateInternalParticles(_ item: DicdataElement) -> [DicdataElement] {
        #if os(macOS)
        guard !item.metadata.contains(.isFromUserDictionary), item.word.count >= 3,
              item.word.utf16.count <= ATOKReconversion.limit else { return [item] }
        let word = item.word
        for index in word.indices.dropFirst().dropLast() where "をのがはにでとへも".contains(word[index]) {
            let after = word.index(after: index)
            guard ATOKReconversion.isKanji(word[word.index(before: index)]),
                  ATOKReconversion.isKanji(word[after]) else { continue }
            let offset = index.utf16Offset(in: word)
            guard ATOKReconversion.wordRange(in: word, cursor: offset) == NSRange(location: offset, length: 1)
            else { continue }
            let left = String(word[..<after])
            let right = String(word[after...])
            guard let prefix = ATOKReconversion.reading(for: left)?.toKatakana(),
                  let suffix = ATOKReconversion.reading(for: right)?.toKatakana(),
                  prefix + suffix == item.ruby.toKatakana(),
                  prefix.hasSuffix(String(word[index]).toKatakana()) else { continue }
            var head = item
            head.word = left
            head.ruby = prefix
            head.rcid = CIDData.係助詞ハ.cid
            var tail = item
            tail.word = right
            tail.ruby = suffix
            tail.lcid = CIDData.一般名詞.cid
            return [head] + separateInternalParticles(tail)
        }
        #endif
        return [item]
    }

    /// サ変接続名詞に続く「する」の活用を、独立した文節にしない。
    private static func continuesSahen(_ previous: Candidate?, _ clause: Candidate) -> Bool {
        guard previous?.data.last?.rcid == 1283, let next = clause.data.first,
              (599...610).contains(next.lcid) else { return false }
        return ["し", "すれ", "する", "しろ", "せ", "さ"].contains(next.word)
    }

    /// 学習や再変換で単一の語として扱われた箇所に、表記と読みが揃う辞書の境界を補う。
    static func restoringBoundaries(of candidate: Candidate, reading: String, alternatives: [Candidate],
                                    isUnsegmentedText: Bool = false) -> [Part] {
        let initial = split(candidate, reading: reading)
        guard isAligned(candidate, with: reading) else { return initial }
        let references = alternatives.prefix(12)
        for alternative in references.filter({ $0.text == candidate.text }) + references.filter({ $0.text != candidate.text }) {
            let parts = split(alternative, reading: reading)
            guard parts.count > initial.count else { continue }
            var text = candidate.text[...]
            var matched: [Part] = []
            for part in parts {
                guard let word = part.spellings.first(where: { !$0.isEmpty && text.hasPrefix($0) }) else { break }
                let choice = word == part.choice.text ? part.choice : verbatim(word, reading: part.reading)
                matched.append(Part(reading: part.reading, choice: choice))
                text = text.dropFirst(word.count)
            }
            guard text.isEmpty, matched.count == parts.count else { continue }
            if let restored = preservingBoundaries(in: initial, with: matched, isUnsegmentedText: isUnsegmentedText),
               restored.count > initial.count {
                return restored
            }
        }
        return initial
    }

    private static func preservingBoundaries(in initial: [Part], with matched: [Part],
                                             isUnsegmentedText: Bool) -> [Part]? {
        var references = matched[...]
        var restored: [Part] = []
        for part in initial {
            var remaining = part.reading.count
            var end = references.startIndex
            while end < references.endIndex && remaining > 0 {
                remaining -= references[end].reading.count
                end += 1
            }
            let aligned = references[..<end]
            guard remaining == 0, aligned.map(\.choice.text).joined() == part.choice.text else { return nil }
            let canSplit = !part.choice.data.contains(where: { $0.metadata.contains(.isFromUserDictionary) })
                && (isUnsegmentedText || part.choice.data.contains(where: { $0.metadata.contains(.isLearned) }))
            if aligned.count > 1 && canSplit {
                for reference in aligned {
                    var choice = reference.choice
                    choice.isLearningTarget = choice.isLearningTarget && part.choice.isLearningTarget
                    restored.append(Part(reading: reference.reading, choice: choice))
                }
            } else {
                restored.append(part)
            }
            references = references[end...]
        }
        return restored
    }

    /// テンプレート展開や読み補正で元の文字列と対応しない候補は分割しない。
    static func split(_ candidate: Candidate, reading: String) -> [Part] {
        let whole = [Part(reading: reading, choice: candidate)]
        guard isAligned(candidate, with: reading) else { return whole }
        var data = separateParticles(candidate.data).flatMap(separateInternalParticles)[...]
        var remaining = reading[...]
        var parts: [Part] = []
        while !data.isEmpty {
            var clause = Candidate.makePrefixClauseCandidate(data: data)
            let count = clause.rubyCount
            guard count > 0, count <= remaining.count, !clause.text.isEmpty else { return whole }
            clause.isLearningTarget = candidate.isLearningTarget
            let ruby = String(remaining.prefix(count))
            if continuesSahen(parts.last?.choice, clause) {
                let previous = parts.removeLast()
                let merged = previous.reading + ruby
                let choice = Candidate(text: previous.choice.text + clause.text, value: candidate.value,
                    composingCount: .surfaceCount(merged.count), lastMid: clause.lastMid,
                    data: previous.choice.data + clause.data, isLearningTarget: candidate.isLearningTarget)
                parts.append(Part(reading: merged, choice: choice))
            } else {
                parts.append(Part(reading: ruby, choice: clause))
            }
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
