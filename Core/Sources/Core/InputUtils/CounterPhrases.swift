import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// Counter readings can consume a particle ("今年は｜質") or start inside
/// the preceding word. Only reslice when both the reading and the context agree.
enum CounterPhrases {
    private static let timeWords = ["今年", "昨年", "去年", "来年", "今月", "来月", "先月", "今日", "明日", "昨日"]
    private static let counters = Set("年月日時分秒歳才回階冊本膳升個枚杯匹人週間合台円度着組つ")
    private static let units = [
        "いちぜん": "一膳", "にぜん": "二膳", "さんぜん": "三膳",
        "いっしょう": "一升", "にしょう": "二升", "さんしょう": "三升",
        "いちごう": "一合", "にごう": "二合", "さんごう": "三合",
        "いっかい": "一階", "にかい": "二階", "さんがい": "三階", "さんかい": "三階",
        "はたち": "二十歳", "はつか": "二十日", "くじ": "九時", "しょうご": "正午"
    ]

    /// Offer a spelling, never change the configured Arabic digit width.
    static func alternatives(for part: ATOKClauses.Part) -> [String] {
        let text = part.choice.text
        let normalized = part.reading.toHiragana()
        var variants: [String] = []
        if let start = text.firstIndex(where: { $0.isNumber && $0.isWholeNumber && ($0.isASCII || ("０"..."９").contains($0)) }) {
            let digits = text[start...].prefix { ("0"..."9").contains($0) || ("０"..."９").contains($0) }
            let tail = text[digits.endIndex...]
            if let counter = tail.first, counters.contains(counter), digits.count <= 4,
               !text[..<start].hasSuffix("."), !text[..<start].hasSuffix(","),
               normalized.contains(where: { ("ぁ"..."ゖ").contains($0) }),
               !normalized.contains(where: \.isNumber) {
                let half = String(digits.map { ATOKAlphanumeric.render($0, fullWidth: false) })
                if let number = Int(half), number > 0, String(number) == half {
                    let formatter = NumberFormatter()
                    formatter.locale = Locale(identifier: "ja_JP")
                    formatter.numberStyle = .spellOut
                    if let kanji = formatter.string(from: NSNumber(value: number)) {
                        variants.append(String(text[..<start]) + kanji + tail)
                    }
                }
            }
        }
        for length in [5, 4, 3, 2] where length <= normalized.count {
            guard let word = units[String(normalized.prefix(length))] else { continue }
            let suffix = String(normalized.dropFirst(length))
            guard ["", "に", "を", "は", "も", "の", "で", "だ", "だと", "には", "から", "まで", "。", "、"].contains(suffix),
                  text.hasSuffix(suffix) || suffix.isEmpty else { continue }
            if !variants.contains(word + suffix), word + suffix != text { variants.append(word + suffix) }
        }
        return variants
    }

    static func refine(_ parts: [ATOKClauses.Part]) -> [ATOKClauses.Part] {
        var result = parts
        for index in result.indices {
            let part = result[index]
            guard safe(part) else { continue }
            let previous = index > 0 ? result[index - 1].choice.text : ""
            let reading = part.reading.toHiragana()
            let following = result.dropFirst(index + 1).first?.reading.toHiragana() ?? ""
            if previous.hasSuffix("は"), timeWords.contains(String(previous.dropLast())),
               safe(result[index - 1]), result[index - 1].reading.toHiragana().hasSuffix("は"),
               ["たちに", "たちで", "たちの"].contains(reading),
               (following.hasPrefix("な") || following.hasPrefix("むかえ") || following.hasPrefix("たんじょう")) {
                let first = result[index - 1]
                result[index - 1] = revised(String(previous.dropLast()), String(first.reading.dropLast()))
                result[index] = revised("二十歳" + reading.dropFirst(2), String(first.reading.suffix(1)) + part.reading)
            } else if reading == "いち", index > 0, index + 1 < result.count,
                      ["はしを", "おはしを", "ごはんを", "めしを"].contains(result[index - 1].reading.toHiragana()),
                      safe(result[index - 1]), safe(result[index + 1]), following.hasPrefix("ぜん") {
                let next = result[index + 1]
                guard let head = next.choice.data.first, head.ruby.toHiragana() == "ぜん" else { continue }
                if previous == "橋を" || previous == "端を" {
                    result[index - 1] = revised("箸を", result[index - 1].reading)
                }
                result[index] = revised("一膳", part.reading + next.reading.prefix(2))
                result[index + 1] = revised(next.choice.data.dropFirst().map(\.word).joined(), String(next.reading.dropFirst(2)))
            } else if reading.hasPrefix("さんがい"), part.choice.text.hasPrefix("三界"),
                      ["ビルの", "建物の", "校舎の", "病院の", "ホテルの", "マンションの", "駅の"].contains(where: previous.hasSuffix) {
                result[index] = revised("三階" + part.choice.text.dropFirst(2), part.reading)
            } else if reading.hasPrefix("いっしょう"), part.choice.text.hasPrefix("一生"),
                      ["", "だ", "だと", "分", "ずつ", "を", "の", "に", "だけ", "です", "。"].contains(String(part.choice.text.dropFirst(2))),
                      !["けんめい", "がい", "もの"].contains(where: following.hasPrefix),
                      hasVolumeContext(result[..<index]) {
                result[index] = revised("一升" + part.choice.text.dropFirst(2), part.reading)
            }
        }
        return result.filter { !$0.reading.isEmpty }
    }

    private static func hasVolumeContext(_ preceding: ArraySlice<ATOKClauses.Part>) -> Bool {
        let nearby = preceding.suffix(6).map(\.reading).joined().toHiragana()
        let local = String(nearby.reversed().prefix { !"。！？".contains($0) }.reversed())
        return ["みずのりょう", "ますで", "さけを", "こめを", "しょうゆを", "こめが", "さけが"]
            .contains(where: { local.contains($0) })
    }

    private static func safe(_ part: ATOKClauses.Part) -> Bool {
        part.choice.actions.isEmpty && ATOKClauses.isAligned(part.choice, with: part.reading)
            && !part.choice.data.contains { $0.metadata.contains(.isLearned) || $0.metadata.contains(.isFromUserDictionary) }
    }

    private static func revised(_ text: String, _ reading: String) -> ATOKClauses.Part {
        .init(reading: reading, choice: ATOKClauses.verbatim(text, reading: reading))
    }
}
