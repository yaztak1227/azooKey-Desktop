@testable import Core
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private func additionalCandidate(_ words: [(String, String)]) -> Candidate {
    let data = words.map { word, ruby in
        DicdataElement(word: word, ruby: ruby.toKatakana(), cid: CIDData.一般名詞.cid,
                       mid: MIDData.一般.mid, value: 0)
    }
    return Candidate(text: data.map(\.word).joined(), value: -10,
                     composingCount: .surfaceCount(data.map(\.ruby).joined().count),
                     lastMid: MIDData.一般.mid, data: data)
}

private func additionalCorrected(_ words: [(String, String)]) -> Candidate {
    let source = additionalCandidate(words)
    return ContextualHomophones.rerank(source, reading: source.data.map(\.ruby).joined())
}

@Test func additionalHomophoneContextsRequireMeaningfulCollocations() {
    // 元の評価文とは異なる語を組み合わせ、両義が成立しうる対照文も確認する。
    let cases: [(String, String, String, String, String, String)] = [
        ("びひん", "備品", "研究所の", "を管理する", "展示会の", "を眺める"),
        ("こうない", "校内", "新入生に", "の地図を渡す", "大学の", "を散歩する"),
        ("しょうてん", "商店", "駅前の", "の営業時間を調べる", "研究の", "を絞る"),
        ("ていおん", "低音", "太鼓の", "が響いた", "冷蔵庫の", "で保存する"),
        ("ようせい", "幼生", "トンボの", "が育つ", "市への", "が届く"),
        ("ゆうかい", "融解", "金属が", "し始めた", "事件の", "を防ぐ"),
        ("けいほう", "警報", "火災を知らせる", "が鳴った", "法律の", "を学ぶ"),
        ("たいひ", "退避", "安全な場所へ", "した", "二つの図を", "した"),
        ("りとう", "離島", "船で", "へ向かう", "議員が", "を表明した"),
        ("きょうかい", "教会", "街角の", "の鐘が鳴る", "業界の", "に加盟する"),
        ("はやし", "林", "村の", "を歩く", "祭りの", "が聞こえる"),
        ("ようし", "用紙", "手元の", "に書く", "その人の", "を褒める"),
        ("こうてい", "校庭", "放課後の", "で遊ぶ", "王国の", "に仕える"),
        ("ぶたい", "舞台", "古い", "の床を直す", "前線の", "の指揮を執る"),
        ("じたい", "字体", "漢字の", "を変える", "事件の", "を調べる"),
        ("しお", "潮", "海岸で", "が引く", "料理の", "を足す"),
        ("はく", "拍", "次の", "で手を打つ", "外国の", "を訪ねる"),
        ("おさまっ", "治まっ", "痛みが", "た", "荷物が", "た"),
        ("やむ", "止む", "雪が", "まで待つ", "病気を", "人"),
        ("あい", "空い", "体育館が", "ていた", "扉が", "ていた"),
        ("のばす", "延ばす", "営業時間を", "と決めた", "腕を", "と決めた"),
        ("とれた", "採れた", "農園で", "野菜を売る", "写真が", "ので安心した"),
        ("はりだし", "貼り出し", "掲示板に", "た案内を見る", "建物から", "た屋根を直す"),
    ]
    for (reading, preferred, left, right, otherLeft, otherRight) in cases {
        let rule = ContextualHomophones.additionalContexts.first {
            $0.reading == reading.toKatakana() && $0.preferred == preferred
        }
        #expect(rule != nil)
        #expect(rule?.strength(before: left, after: right) != nil)
        #expect(rule?.strength(before: otherLeft, after: otherRight) == nil)
    }
}

@Test func additionalHomophoneContextsApplyWithoutChangingReadingOrUnrelatedWords() {
    let examples: [([(String, String)], String)] = [
        ([("太鼓の", "たいこの"), ("低温", "ていおん"), ("が響いた", "がひびいた")], "太鼓の低音が響いた"),
        ([("街角の", "まちかどの"), ("協会", "きょうかい"), ("の鐘が鳴る", "のかねがなる")], "街角の教会の鐘が鳴る"),
        ([("体育館が", "たいいくかんが"), ("開い", "あい"), ("ていた", "ていた")], "体育館が空いていた"),
        ([("雪が", "ゆきが"), ("病む", "やむ"), ("まで待つ", "までまつ")], "雪が止むまで待つ"),
        ([("営業所の営業時間を", "えいぎょうしょのえいぎょうじかんを"), ("伸ばす", "のばす")], "営業所の営業時間を延ばす"),
    ]
    for (words, expected) in examples {
        let result = additionalCorrected(words)
        #expect(result.text == expected)
        #expect(result.data.map(\.ruby).joined() == words.map { $0.1.toKatakana() }.joined())
    }
    let controls: [[(String, String)]] = [
        [("冷蔵庫の", "れいぞうこの"), ("低温", "ていおん"), ("で保存する", "でほぞんする")],
        [("前線の", "ぜんせんの"), ("部隊", "ぶたい"), ("の指揮を執る", "のしきをとる")],
        [("扉が", "とびらが"), ("開い", "あい"), ("ていた", "ていた")],
    ]
    for words in controls {
        #expect(additionalCorrected(words).text == words.map(\.0).joined())
    }
}
