import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// 読みと文節の対応が確認できる場合だけ、局所的な連語の表記を補正する。
enum BoundaryCollocations {
    private struct Rule {
        let reading: String
        let text: String
        let before: [String]
        let after: [String]
        let beforeReading: [String]
        let afterReading: [String]
        let prefixReading: String
        let prefixText: String
        init(_ reading: String, _ text: String, before: [String] = [], after: [String] = [],
             beforeReading: [String] = [], afterReading: [String] = [],
             prefix: (String, String) = ("", "")) {
            self.reading = reading
            self.text = text
            self.before = before
            self.after = after
            self.beforeReading = beforeReading
            self.afterReading = afterReading
            self.prefixReading = prefix.0
            self.prefixText = prefix.1
        }

        var fullReading: String { prefixReading + reading }
        var fullText: String { prefixText + text }

        func hasEvidence(before left: String, after right: String,
                         beforeReading leftRuby: String, afterReading rightRuby: String) -> Bool {
            (before.isEmpty || before.contains { left.contains($0) })
                && (after.isEmpty || after.contains { right.contains($0) })
                && (beforeReading.isEmpty || beforeReading.contains { leftRuby.contains($0) })
                && (afterReading.isEmpty || afterReading.contains { rightRuby.contains($0) })
        }
    }

    // 文例の全文や位置には依存せず、誤った切れ目をまたぐ短い読みと前後の証拠を使う。
    private static let rules: [Rule] = [
        .init("つんだいしを", "積んだ石を", after: ["外して", "崩して", "積み直"]),
        .init("のこした", "遺した", before: ["書記が", "著者が"], afterReading: ["ししをしりょう", "いこうを", "いごんを"]),
        .init("かえた", "替えた", before: ["吸う素材に", "別の素材に", "新品に"]),
        .init("ざるを", "ざるを", before: ["葉を洗う", "野菜を洗う", "水を切る"], after: ["どこに", "流しに"]),
        .init("おもしを", "重しを", after: ["外して浅漬け", "外して漬物", "乗せて漬け"]),
        .init("みまわりのひと", "見回りの人", before: ["おそれが", "恐れが", "夜間", "警備"]),
        .init("うえかえる", "植え替える", before: ["苗木", "花壇", "植木", "鉢", "苗を"]),
        .init("たずねた", "尋ねた", before: ["可かと", "か講師に", "か係員に", "か先生に"]),
        .init("はへいしつ", "は閉室", before: ["閲覧室に", "自習室に", "資料室に"], after: ["時刻", "時間"]),
        .init("びんに", "瓶に", afterReading: ["はいるみずのりょう", "はいるさけのりょう", "みずをそそ"]),
        .init("みずのりょう", "水の量", before: ["瓶に", "水槽に", "容器に", "コップに", "タンクに"]),
        .init("めもりを", "目盛りを", before: ["水の量", "水を", "温度計", "定規", "計器"], afterReading: ["よ", "かくにん", "みる"]),
        .init("めもりを", "目盛りを", afterReading: ["いっしょう", "りっとる", "みりりっとる", "せんちめーとる"]),
        .init("せっていち", "設定値", afterReading: ["をかくにん", "をへんこう", "にもど"]),
        .init("まるいなし", "丸い梨", afterReading: ["たべ", "ひや", "れいぞう", "かわを", "むい"]),
        .init("こうにんへいかん", "後任へ移管", afterReading: ["する", "した", "して", "され"]),
        .init("はなみが", "は波が", beforeReading: ["はま", "かいがん", "うみ", "おき"], afterReading: ["あら", "たか", "しずか"]),
        .init("たいは", "隊は", before: ["研究の", "調査の", "救助の", "探検の"]),
        .init("であかいたいが", "で赤い鯛が", afterReading: ["つれ", "およ", "はね"]),
        .init("つれる", "釣れる", before: ["鯛が", "魚が", "サバが", "アジが"]),
        .init("ひが", "灯が", before: ["小屋の", "窓の", "街灯の"], afterReading: ["みえ", "とも", "きえ"]),
        .init("こえをかける", "声を掛ける", before: ["お礼の", "励ましの", "応援の", "人に", "相手に"]),
        .init("かける", "駆ける", before: ["庭を", "野原を", "草原を"], afterReading: ["ようす", "すがた", "いぬ"]),
        .init("きていち", "既定値", before: ["ブラウザーの", "ブラウザの", "設定の"], afterReading: ["もど", "りせっと"]),
        .init("てんとう", "点灯", before: ["ランタンを", "ライトを", "電球を", "街灯を", "照明を"]),
        .init("ここではきものを", "ここで履物を", after: ["脱い"], afterReading: ["たたみ", "げんかん", "あがっ", "すりっぱ", "くつばこ"]),
        .init("きょうかいに", "今日買いに", before: ["見本を持って", "品物を", "材料を", "商品を", "財布を持って"], after: ["店", "売り場", "スーパー"]),
        .init("いましめたと", "今締めたと", before: ["掛け金を", "ベルトを", "帯を", "ネジを"]),
        .init("いしが", "石が", before: ["岸辺", "河原", "川辺"], afterReading: ["みっつ", "ふたつ", "ならび", "ごろごろ"]),
        .init("いまからすが", "今から酢が", afterReading: ["しみこ", "きい", "しみて"]),
        .init("きのうはいったから", "昨日は行ったから", after: ["今日"]),
        .init("きのうはいった", "昨日入った", after: ["倉庫", "部屋", "建物"]),
        .init("むかしはたけで", "昔畑で", after: ["使う", "育て"]),
        .init("もんから", "紋から", before: ["うちわに", "旗に", "布に"],
              prefix: ("えがかれた", "描かれた")),
        .init("ききにいった", "聞きに行った", before: ["講師に", "先生に", "担当者に"]),
        .init("はりかえる", "貼り替える", before: ["壁紙を", "障子紙を", "襖紙を"]),
        .init("しょきが", "書記が", before: ["当時の", "会議の"], after: ["残した", "遺した", "記した"]),
        .init("ししを", "私史を", before: ["書記が", "著者が", "遺した", "残した"], after: ["資料に", "記録に"]),
        .init("かかとが", "かかとが", before: ["革靴の", "靴の"], afterReading: ["かけて"]),
        .init("かけて", "欠けて", before: ["踵が", "かかとが", "縁が"]),
        .init("ぼうちょうは", "傍聴は", before: ["オンラインでの", "会議の"], afterReading: ["かかと"]),
        .init("かかと", "可かと", before: ["傍聴は"], after: ["尋ねた", "訪ねた"]),
        .init("きじの", "生地の", after: ["片側", "端", "表面"]),
        .init("はしを", "端を", before: ["手前に", "半分に"], after: ["ハサミ", "はさみ"], prefix: ("おってから", "折ってから")),
        .init("はさみで", "はさみで", before: ["端を"], after: ["切り"]),
        .init("きじを", "生地を", afterReading: ["あかいしま", "あおいしま", "ぬい", "そめ"]),
        .init("しまのものだけ", "縞のものだけ", before: ["赤い", "青い", "細い"]),
        .init("ぱっと", "ぱっと", afterReading: ["はえた", "はなや", "あかるく"]),
        .init("はえた", "映えた", before: ["ぱっと", "パッと"]),
        .init("いちいち", "一々", before: ["窓から", "地図を"], afterReading: ["さして"]),
        .init("さして", "指して", before: ["一々"], after: ["屋根", "場所", "位置"]),
        .init("ゆきどめを", "雪止めを", before: ["屋根に", "軒に"], after: ["足す", "付ける"]),
        .init("さじを", "匙を", after: ["探し", "洗い", "投げ", "手に取"]),
        .init("はし", "箸", before: ["味付け", "味つけ", "料理", "戸棚", "とだな"], afterReading: ["しかな", "がない"]),
        .init("おりなおし", "折り直し", before: ["布を", "紙を", "地図を", "ハンカチを", "シャツを", "手紙を", "鶴を"]),
        .init("せんに", "選に", afterReading: ["もれた", "もれる", "もれな", "もれて"]),
        .init("こうていのはしに", "校庭の端に", before: ["見学会", "運動会", "学校"], after: ["並んだ", "集まった"]),
        .init("さんに", "酸に", before: ["絵の具", "試薬", "液体"], after: ["触れる", "反応"], prefix: ("が", "が")),
        .init("たていたにみず", "立て板に水", after: ["ばかりに", "話す", "語る", "話し", "しゃべ"],
              prefix: ("ひとが", "人が")),
        .init("ほおかむりを", "ほおかむりを", before: ["知らないふり", "責任"], after: ["決め込"]),
        .init("といきをすう", "と息を吸う", before: ["場面", "箇所"], after: ["場所", "箇所", "タイミング"]),
        .init("はしからはしまで", "端から端まで", before: ["内側を", "幅を", "長さを"],
              after: ["巻尺", "巻き尺", "定規", "測"]),
        .init("かけかえで", "架け替えで", before: ["橋の", "歩道橋の", "陸橋の", "鉄橋の"]),
        .init("とくべつして", "と区別して", before: ["支出", "経費", "費用"],
              afterReading: ["せいさん", "かいけい", "きろく"]),
        .init("せいさんし", "精算し", before: ["と区別して"], afterReading: ["た", "て"]),
        .init("まえにはを", "前に葉を", before: ["かける", "切る", "摘む"], after: ["洗う", "水洗い"]),
        .init("かこうしに", "か講師に", before: ["置く", "聞く", "尋ねる"], after: ["尋ね", "訪ね", "聞い"]),
        .init("しいたのりを", "敷いた海苔を", before: ["巻きすに", "巻き簾に"], after: ["裏返", "巻", "広げ"]),
        .init("きったぐを", "切った具を", before: ["細く", "小さく", "薄く"], after: ["手前", "上に", "並べ"]),
        .init("はしにおいて", "端に置いて", before: ["通路の", "机の", "棚の"], after: ["あった", "ある", "おく"]),
        .init("おなじほうほうではかって", "同じ方法で測って", before: ["熱伝導率を", "長さを", "重さを", "温度を"], after: ["比べ", "比較"]),
        .init("すう", "吸う", before: ["水を", "湿気を", "油を"], after: ["素材", "布", "紙"]),
        .init("すと", "酢と", after: ["砂糖", "塩", "油"]),
        .init("にているうちにしるが", "煮ているうちに汁が", afterReading: ["にご", "へ", "なくな"]),
        .init("すそのはしは", "裾の端は", after: ["まつり縫い", "縫い", "ほつれ"]),
        .init("ほそくさいた", "細く割いた", before: ["竹を", "たけを", "木を", "布を"], after: ["材料", "ひご", "繊維"]),
        .init("おれやすい", "折れやすい", before: ["竹", "材料は", "ひごは"], afterReading: ["ので", "から", "ため"]),
        .init("うえかえたばかりの", "植え替えたばかりの", afterReading: ["きが", "なえが", "はなが"]),
        .init("きが", "木が", before: ["植え替えたばかりの"], after: ["風", "倒れ", "枯れ"])
    ]
    private static let rulesByInitial: [Character: [Rule]] = Dictionary(
        grouping: rules, by: { $0.fullReading.first ?? " " }
    )

    static func refine(_ parts: [ATOKClauses.Part]) -> [ATOKClauses.Part] {
        var result: [ATOKClauses.Part] = []
        var index = 0
        while index < parts.count {
            var matched: (end: Int, text: String)?
            // 助詞と解析された「は」が、実際は次の名詞の先頭だった場合。
            if let previous = result.last, previous.choice.text.hasSuffix("匹ものは"),
               parts[index].reading.toHiragana() == "ちが",
               [previous, parts[index]].allSatisfy(eligible),
               parts.dropFirst(index + 1).prefix(2).contains(where: { $0.reading.toHiragana().hasPrefix("はな") }) {
                let head = String(previous.reading.dropLast())
                let bee = String(previous.reading.suffix(1)) + parts[index].reading
                result[result.count - 1] = .init(reading: head, choice: ATOKClauses.verbatim(String(previous.choice.text.dropLast()), reading: head))
                result.append(.init(reading: bee, choice: ATOKClauses.verbatim("蜂が", reading: bee)))
                index += 1
                continue
            }
            let initial = parts[index].reading.toHiragana().first
            for rule in initial.flatMap({ rulesByInitial[$0] }) ?? [] {
                var reading = ""
                for end in index..<min(parts.count, index + 5) {
                    let part = parts[end]
                    guard eligible(part) else { break }
                    reading += part.reading.toHiragana()
                    if reading.count < rule.fullReading.count {
                        guard rule.fullReading.hasPrefix(reading) else { break }
                        continue
                    }
                    guard reading.hasPrefix(rule.fullReading) else { break }
                    // Never guess the spelling of a remainder within a token.
                    let rest = String(reading.dropFirst(rule.fullReading.count))
                    guard let tail = suffix(rest, of: part.choice) else { break }
                    let prev = result.suffix(3)
                    let next = parts.dropFirst(end + 1).prefix(3)
                    let left = context(prev.map(\.choice.text).joined(), preceding: true)
                    let right = context(tail + next.map(\.choice.text).joined(), preceding: false)
                    let leftRuby = context(prev.map(\.reading).joined(), preceding: true).toHiragana()
                    let rightRuby = context(rest + next.map(\.reading).joined(), preceding: false).toHiragana()
                    if rule.hasEvidence(before: left, after: right,
                                        beforeReading: leftRuby, afterReading: rightRuby) {
                        matched = (end, rule.fullText + tail)
                    }
                    break
                }
                if matched != nil { break }
            }
            if let matched {
                let original = parts[index...matched.end]
                let reading = original.map(\.reading).joined()
                let text = original.map(\.choice.text).joined()
                if text == matched.text {
                    result.append(contentsOf: original)
                } else {
                    result.append(.init(reading: reading,
                                        choice: ATOKClauses.verbatim(matched.text, reading: reading)))
                }
                index = matched.end + 1
            } else {
                result.append(parts[index])
                index += 1
            }
        }
        return result
    }

    private static func context(_ text: String, preceding: Bool) -> String {
        let punctuation = "。！？、"
        if preceding {
            let tail = text.suffix(14)
            return tail.lastIndex(where: punctuation.contains).map { String(tail[tail.index(after: $0)...]) } ?? String(tail)
        }
        return String(text.prefix(14).prefix { !punctuation.contains($0) })
    }

    private static func eligible(_ part: ATOKClauses.Part) -> Bool {
        part.choice.actions.isEmpty && ATOKClauses.isAligned(part.choice, with: part.reading) &&
            !part.choice.data.contains { $0.metadata.contains(.isLearned) || $0.metadata.contains(.isFromUserDictionary) }
    }

    private static func suffix(_ reading: String, of choice: Candidate) -> String? {
        if reading.isEmpty { return "" }
        let kana = reading.toHiragana()
        if choice.text.hasSuffix(kana) { return kana }
        var key = ""
        var text = ""
        for item in choice.data.reversed() {
            key = item.ruby.toHiragana() + key
            text = item.word + text
            if key == kana { return text }
            if !kana.hasSuffix(key) { break }
        }
        return nil
    }
}
