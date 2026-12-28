import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
#if os(macOS)
import CryptoKit
import NaturalLanguage
#endif

enum ATOKCorrectionLearning {
    enum Context: Codable, Equatable {
        case nominal(String)
        case following(String, Data)
        case verbal

        static func classify(_ following: String) -> Self? {
            let text = following.trimmingCharacters(in: .whitespaces).toHiragana()
            if ["ました", "ます", "ない", "れば", "る", "て", "た"].contains(where: { ending in
                guard text.hasPrefix(ending) else { return false }
                guard let next = text.dropFirst(ending.count).first else { return true }
                return ATOKReconversion.isKanji(next) || next.isWhitespace || "、。".contains(next)
            }) { return .verbal }
            guard let particle = ["から", "まで", "で", "に", "を", "が", "へ", "の", "と"].first(where: { text.hasPrefix($0) }) else { return nil }
            guard ["を", "が"].contains(particle) else { return .nominal(particle) }
            let tail = String(text.dropFirst(particle.count))
            #if os(macOS)
            guard let range = ATOKReconversion.wordRange(in: tail, cursor: 0),
                  let indices = Range(range, in: tail), range.location == 0 else { return nil }
            let token = String(tail[indices])
            guard (2...6).contains(token.count), token.allSatisfy({ ATOKReconversion.isKanji($0) || ATOKReconversion.isKana($0) }) else { return nil }
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = tail
            let tag = tagger.tag(at: tail.startIndex, unit: .word, scheme: .nameType).0
            guard tag != .personalName, tag != .organizationName, tag != .placeName else { return nil }
            return .following(particle, Data(SHA256.hash(data: Data(token.toKatakana().utf8)).prefix(12)))
            #else
            return nil
            #endif
        }

        static func forClause(_ text: String, following: String) -> Self? {
            if let followingScope = classify(following) { return followingScope }
            guard text.contains(where: ATOKReconversion.isKanji) else { return nil }
            if let particle = ["まで", "から", "で", "に", "の"].first(where: { text.hasSuffix($0) }) {
                return .nominal(particle)
            }
            if ["なかった", "ます", "ない", "れば", "る", "て", "た"].contains(where: { text.hasSuffix($0) }) {
                return .verbal
            }
            return nil
        }
    }

    enum Boundary: String, Codable {
        case latinToJapanese, japaneseToLatin
        case numberToJapanese, japaneseToNumber
    }
    enum NumberUse: String, Codable, CaseIterable {
        case chapter = "章", itemCount = "個", flatItems = "枚", people = "人", longItems = "本", machines = "台", times = "回", animals = "匹", books = "冊"
    }
    enum NumberStyle: String, Codable { case halfWidth, fullWidth, kanji }

    enum Rule: Codable, Equatable {
        case contextual(String, Context, String)
        case boundary(Boundary, Bool)
        case number(NumberUse, NumberStyle)
        case reading(String, String)

        func conflicts(with other: Self) -> Bool {
            switch (self, other) {
            case let (.contextual(a, contextA, _), .contextual(b, contextB, _)): a == b && contextA == contextB
            case let (.boundary(a, _), .boundary(b, _)): a == b
            case let (.number(a, _), .number(b, _)): a == b
            case let (.reading(a, _), .reading(b, _)): a == b
            default: false
            }
        }
    }

    struct Observation: Codable, Equatable {
        let rule: Rule
        var confirmations: Int
    }

    private struct SpacingMatch {
        let boundary: Boundary
        let separated: Bool
        let prefixLength: Int
    }

    /// 保存するのは文字種の境界だけ。短い英数部分と日本語部分の間を対象とする。
    static func spacing(_ text: String) -> (Boundary, Bool)? {
        spacingMatch(text).map { ($0.boundary, $0.separated) }
    }

    private static func spacingMatch(_ text: String) -> SpacingMatch? {
        guard (2...32).contains(text.count), let first = text.first else { return nil }
        let alphanumeric: (Character) -> Bool = { ATOKAlphanumeric.kind(of: $0) != nil }
        let japanese: (Character) -> Bool = { ATOKReconversion.isKanji($0) || ATOKReconversion.isKana($0) }
        let startsWithAlphanumeric = alphanumeric(first)
        guard startsWithAlphanumeric || japanese(first) else { return nil }
        let prefix = text.prefix(while: startsWithAlphanumeric ? alphanumeric : japanese)
        let remainder = text.dropFirst(prefix.count)
        let separated = remainder.first == " " || remainder.first == "　"
        let suffix = separated ? remainder.dropFirst() : remainder
        guard !suffix.isEmpty, suffix.allSatisfy(startsWithAlphanumeric ? japanese : alphanumeric) else { return nil }

        let asciiText = startsWithAlphanumeric ? prefix : suffix
        let japaneseText = startsWithAlphanumeric ? suffix : prefix
        let containsDigit = asciiText.contains { ATOKAlphanumeric.kind(of: $0) == .digit }
        let containsLetter = asciiText.contains { ATOKAlphanumeric.kind(of: $0) == .letter }
        if containsDigit && !containsLetter {
            // 数字だけの境界は用途が明確なものに限り、住所や助数詞の書式から切り離す。
            let terms: Set<String> = startsWithAlphanumeric
                ? ["年度", "年度版", "年代", "世紀"]
                : ["バージョン", "レベル", "ステージ", "フェーズ", "パート", "シリーズ", "クラス"]
            guard terms.contains(String(japaneseText)) else { return nil }
            let boundary: Boundary = startsWithAlphanumeric ? .numberToJapanese : .japaneseToNumber
            return .init(boundary: boundary, separated: separated, prefixLength: prefix.count)
        }
        if containsDigit {
            let addressMarkers = ["丁目", "番地", "番", "号", "棟", "室", "階", "都", "道", "府", "県", "市", "区", "町", "村"]
            guard !addressMarkers.contains(where: { startsWithAlphanumeric ? japaneseText.hasPrefix($0) : japaneseText.hasSuffix($0) }),
                  !NumberUse.allCases.contains(where: { japaneseText == $0.rawValue }) else { return nil }
        }
        let boundary: Boundary = startsWithAlphanumeric ? .latinToJapanese : .japaneseToLatin
        return .init(boundary: boundary, separated: separated, prefixLength: prefix.count)
    }

    static func spacingCorrection(from before: String, to after: String) -> Rule? {
        guard let (direction, separated) = spacing(before), let (newDirection, newSeparated) = spacing(after),
              direction == newDirection, separated != newSeparated,
              before.filter({ !$0.isWhitespace }) == after.filter({ !$0.isWhitespace }) else { return nil }
        return .boundary(direction, newSeparated)
    }

    static func applyingSpacing(to text: String, separated: Bool, fullWidth: Bool) -> String? {
        guard let match = spacingMatch(text), match.separated != separated else { return nil }
        let plain = text.filter { !$0.isWhitespace }
        guard separated else { return plain }
        return String(plain.prefix(match.prefixLength)) + (fullWidth ? "　" : " ") + plain.dropFirst(match.prefixLength)
    }

    struct NumberForm {
        let use: NumberUse
        let style: NumberStyle
        let value: Int

        static func parse(_ text: String) -> Self? {
            let use: NumberUse
            let digits: String
            if text.hasPrefix("第"), text.hasSuffix("章") {
                use = .chapter
                digits = String(text.dropFirst().dropLast())
            } else if let suffix = NumberUse.allCases.first(where: { $0 != .chapter && text.hasSuffix($0.rawValue) }) {
                use = suffix
                digits = String(text.dropLast())
            } else { return nil }
            guard (1...7).contains(digits.count) else { return nil }
            let half = String(digits.map { ATOKAlphanumeric.render($0, fullWidth: false) })
            if let number = Int(half), (1...9999).contains(number), String(number) == half,
               digits == half || digits == String(half.map { ATOKAlphanumeric.render($0, fullWidth: true) }) {
                return .init(use: use, style: digits == half ? .halfWidth : .fullWidth, value: number)
            }
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "ja_JP")
            formatter.numberStyle = .spellOut
            guard let number = formatter.number(from: digits), (1...9999).contains(number.intValue),
                  formatter.string(from: number) == digits else { return nil }
            return .init(use: use, style: .kanji, value: number.intValue)
        }

        func render(_ style: NumberStyle) -> String? {
            let digits: String
            switch style {
            case .halfWidth: digits = String(value)
            case .fullWidth: digits = String(String(value).map { ATOKAlphanumeric.render($0, fullWidth: true) })
            case .kanji:
                let formatter = NumberFormatter()
                formatter.locale = Locale(identifier: "ja_JP")
                formatter.numberStyle = .spellOut
                guard let formatted = formatter.string(from: NSNumber(value: value)) else { return nil }
                digits = formatted
            }
            return (use == .chapter ? "第" : "") + digits + use.rawValue
        }
    }

    static func numberCorrection(from before: String, to after: String) -> Rule? {
        guard let old = NumberForm.parse(before), let new = NumberForm.parse(after),
              old.use == new.use, old.value == new.value, old.style != new.style else { return nil }
        return .number(new.use, new.style)
    }

    static func readingCorrection(from before: String, to after: String) -> Rule? {
        let before = before.toKatakana()
        let after = after.toKatakana()
        guard (5...24).contains(before.count), before.count == after.count, before != after,
              before.allSatisfy(ATOKReconversion.isKana), after.allSatisfy(ATOKReconversion.isKana) else { return nil }
        let changes = zip(before, after).enumerated().filter { $0.element.0 != $0.element.1 }
        guard changes.count == 2, let first = changes.first, let last = changes.last,
              last.offset == first.offset + 1, first.element.0 == last.element.1, first.element.1 == last.element.0 else { return nil }
        return .reading(before, after)
    }

    /// 一般のカタカナ語にも使われる「固有名詞」の分類だけに頼らず、人名などの種別と固有表現タグを確認する。
    static func isNameLike(_ candidate: Candidate) -> Bool {
        let nameCIDs = [CIDData.人名姓.cid, CIDData.人名名.cid, CIDData.人名一般.cid,
                        CIDData.固有名詞組織.cid, CIDData.地名一般.cid]
        if candidate.data.contains(where: {
            nameCIDs.contains($0.lcid) || nameCIDs.contains($0.rcid) || $0.metadata.contains(.isFromUserDictionary)
        }) {
            return true
        }
        #if os(macOS)
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = candidate.text
        let range = candidate.text.startIndex..<candidate.text.endIndex
        tagger.setLanguage(.japanese, range: range)
        var found = false
        tagger.enumerateTags(in: range, unit: .word, scheme: .nameType, options: [.joinNames, .omitWhitespace, .omitPunctuation]) { tag, _ in
            found = tag == .personalName || tag == .organizationName || tag == .placeName
            return !found
        }
        return found
        #else
        return false
        #endif
    }

    @MainActor private static var cache: [URL: [Observation]] = [:]

    @MainActor
    static func observations(in directory: URL) throws -> [Observation] {
        if let cached = cache[directory] { return cached }
        let observed = try storedObservations(in: directory)
        cache[directory] = observed
        return observed
    }

    static func storedObservations(in directory: URL) throws -> [Observation] {
        do {
            return try JSONDecoder().decode([Observation].self, from: Data(contentsOf: url(in: directory)))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    @MainActor
    static func record(_ rule: Rule, in directory: URL) throws {
        let previous = try observations(in: directory)
        let count = previous.first { $0.rule == rule }?.confirmations ?? 0
        let confirmations = min(count + 1, 2)
        let updated = [Observation(rule: rule, confirmations: confirmations)]
            + Array(previous.lazy.filter { $0.rule != rule && (confirmations < 2 || !rule.conflicts(with: $0.rule)) }.prefix(63))
        try store(updated, in: directory)
    }

    @MainActor
    static func forget(in directory: URL, matching: (Rule) -> Bool) throws {
        let old = try observations(in: directory)
        let remaining = old.filter { !matching($0.rule) }
        if remaining.count != old.count { try store(remaining, in: directory) }
    }

    @MainActor private static func store(_ observations: [Observation], in directory: URL) throws {
        try JSONEncoder().encode(observations).write(to: url(in: directory), options: .atomic)
        cache[directory] = observations
    }

    @MainActor
    static func reset(in directory: URL) throws {
        do {
            try FileManager.default.removeItem(at: url(in: directory))
        } catch CocoaError.fileNoSuchFile {
            // まだ学習していない。
        }
        cache[directory] = nil
    }

    private static func url(in directory: URL) -> URL {
        directory.appendingPathComponent("atok-correction-patterns.json")
    }
}
