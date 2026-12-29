@testable import Core
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private func phrase(_ pieces: [(String, String)], learned: Bool = false) -> Candidate {
    var data = pieces.map { word, ruby in
        DicdataElement(word: word, ruby: ruby.toKatakana(), cid: CIDData.一般名詞.cid,
                       mid: MIDData.一般.mid, value: 0)
    }
    if learned { data[0].metadata.insert(.isLearned) }
    return Candidate(text: data.map(\.word).joined(), value: -10,
                     composingCount: .surfaceCount(data.map(\.ruby).joined().count),
                     lastMid: MIDData.一般.mid, data: data)
}

private func corrected(_ pieces: [(String, String)]) -> Candidate {
    let source = phrase(pieces)
    return ContextualHomophones.rerank(source, reading: source.data.map(\.ruby).joined())
}

@Test func contextualHomophonesRankAlternativesWithoutChangingSelection() {
    let input = ["橋を", "端を", "箸を"].map { phrase([($0, "はしを")]) }
    func ranked(_ choices: [Candidate], followedBy text: String) -> [Candidate] {
        ContextualHomophones.rankAlternatives(choices, reading: "はしを", left: "", right: text)
    }
    #expect(ranked(input, followedBy: "持って食べる") == [input[0], input[2], input[1]])
    #expect(ranked(input, followedBy: "渡る") == input)
    #expect(ranked(input, followedBy: "、持って食べる") == input)
    var user = input
    user[1].data[0].metadata.insert(.isFromUserDictionary)
    #expect(ranked(user, followedBy: "持って食べる") == user)
    #expect(corrected([("池の", "いけの"), ("そこから", "そこから"), ("湧く", "わく")]).text == "池の底から湧く")
    #expect(corrected([("そこから", "そこから"), ("始める", "はじめる")]).text == "そこから始める")
}

@Test func contextualHomophonesUseAdjacentCollocations() {
    let cases: [([(String, String)], String)] = [
        ([("焼き菓子", "やきがし"), ("を", "を"), ("買った", "かった"), ("雨", "あめ"), ("を", "を"), ("配る", "くばる")], "焼き菓子を買った飴を配る"),
        ([("この", "この"), ("橋", "はし"), ("で食べる", "でたべる")], "この箸で食べる"),
        ([("犬が", "いぬが"), ("花", "はな"), ("を鳴らす", "をならす")], "犬が鼻を鳴らす"),
        ([("布を", "ぬのを"), ("風邪", "かぜ"), ("で揺らす", "でゆらす")], "布を風で揺らす"),
        ([("包丁の", "ほうちょうの"), ("歯", "は")], "包丁の刃"),
        ([("患者を", "かんじゃを"), ("見る", "みる")], "患者を診る"),
        ([("鍋で", "なべで"), ("似", "に"), ("て", "て"), ("味を", "あじを"), ("整える", "ととのえる")], "鍋で煮て味を整える"),
        ([("落ち葉を", "おちばを"), ("履い", "はい"), ("て", "て"), ("集める", "あつめる")], "落ち葉を掃いて集める"),
        ([("ピアノを", "ぴあのを"), ("引く", "ひく")], "ピアノを弾く"),
        ([("新しい", "あたらしい"), ("電池を", "でんちを"), ("変える", "かえる")], "新しい電池を替える"),
        ([("質問に", "しつもんに"), ("解凍", "かいとう")], "質問に回答"),
        ([("記事を", "きじを"), ("構成", "こうせい")], "記事を校正"),
        ([("手紙を", "てがみを"), ("呼んで", "よんで")], "手紙を読んで"),
        ([("けがを", "けがを"), ("直した", "なおした")], "けがを治した"),
        ([("ドアを", "どあを"), ("締めて", "しめて")], "ドアを閉めて"),
    ]
    for (pieces, expected) in cases {
        let result = corrected(pieces)
        #expect(result.text == expected)
        #expect(result.data.map(\.word).joined() == result.text)
        #expect(result.data.map(\.ruby).joined() == pieces.map { $0.1.toKatakana() }.joined())
    }
}

@Test func contextualHomophonesSeparateArticleStructureFromProofreading() {
    let cases: [([(String, String)], String)] = [
        ([("章立てを決め、", "しょうだてをきめ、"), ("記事を", "きじを"), ("校正した", "こうせいした")], "章立てを決め、記事を構成した"),
        ([("誤字を探し、", "ごじをさがし、"), ("記事を", "きじを"), ("構成した", "こうせいした")], "誤字を探し、記事を校正した"),
        ([("誤字がある。", "ごじがある。"), ("記事を", "きじを"), ("構成した", "こうせいした")], "誤字がある。記事を構成した"),
        ([("写真を残すため、", "しゃしんをのこすため、"), ("正面から", "しょうめんから"), ("取る", "とる")], "写真を残すため、正面から撮る"),
        ([("写真を確認した。", "しゃしんをかくにんした。"), ("正面から", "しょうめんから"), ("取る", "とる")], "写真を確認した。正面から取る"),
        ([("輸入品を", "ゆにゅうひんを"), ("痛感", "つうかん"), ("できる", "できる")], "輸入品を通関できる"),
        ([("重みを", "おもみを"), ("痛感", "つうかん"), ("できる", "できる")], "重みを痛感できる")
    ]
    for (words, expected) in cases {
        #expect(corrected(words).text == expected)
    }
}

@Test func contextualHomophonesLeaveUnsupportedContextsUntouched() {
    let cases: [[(String, String)]] = [
        [("花束の", "はなたばの"), ("花", "はな"), ("を飾る", "をかざる")],
        [("橋", "はし"), ("の端", "のはし"), ("に立つ", "にたつ")],
        [("後悔", "こうかい"), ("の記録", "のきろく")],
        [("予定を", "よていを"), ("帰る", "かえる")],
        [("患者を、", "かんじゃを、"), ("見る", "みる")],
        [("皿が", "さらが"), ("欠けた", "かけた")],
    ]
    for pieces in cases {
        let source = phrase(pieces)
        #expect(ContextualHomophones.rerank(source, reading: source.data.map(\.ruby).joined()) == source)
    }
    #expect(corrected([("鼻", "はな"), ("が咲く", "がさく")]).text == "花が咲く")
    #expect(corrected([("予定を", "よていを"), ("替える", "かえる")]).text == "予定を変える")
}

@Test func contextualHomophonesProtectLearningNamesAndReadingAlignment() {
    let pieces = [("患者を", "かんじゃを"), ("見る", "みる")]
    let learned = phrase(pieces, learned: true)
    #expect(ContextualHomophones.rerank(learned, reading: "かんじゃをみる") == learned)

    var user = phrase(pieces)
    user.data[1].metadata.insert(.isFromUserDictionary)
    #expect(ContextualHomophones.rerank(user, reading: "かんじゃをみる") == user)

    var name = phrase(pieces)
    name.data[1].rcid = CIDData.人名一般.cid
    #expect(ContextualHomophones.rerank(name, reading: "かんじゃをみる") == name)

    let plain = phrase(pieces)
    #expect(ContextualHomophones.rerank(plain, reading: "かんじゃをみた") == plain)
    var broken = plain
    broken.text = "患者を診る"
    #expect(ContextualHomophones.rerank(broken, reading: "かんじゃをみる") == broken)
}

@Test func contextualHomophonesDistinguishVerbsAndGrammaticalUses() {
    #expect(corrected([("箱の幅を", "はこのはばを"), ("図り", "はかり"), ("直す", "なおす")]).text == "箱の幅を測り直す")
    #expect(corrected([("戸を", "とを"), ("占め", "しめ"), ("た", "た")]).text == "戸を閉めた")
    #expect(corrected([("首位を", "しゅいを"), ("占め", "しめ"), ("た", "た")]).text == "首位を占めた")
    #expect(corrected([("細い", "ほそい"), ("線", "せん"), ("を抜く", "をぬく")]).text == "細い線を抜く")
    #expect(corrected([("瓶の", "びんの"), ("線", "せん"), ("を抜く", "をぬく")]).text == "瓶の栓を抜く")
    #expect(corrected([("駅に", "えきに"), ("つい", "つい"), ("て話す", "てはなす")]).text == "駅について話す")
    #expect(corrected([("駅に", "えきに"), ("つい", "つい"), ("てから", "てから")]).text == "駅に着いてから")
}

@Test func contextualHomophonesUseObjectAndActionTogether() {
    let cases: [([(String, String)], String)] = [
        ([("手数料を", "てすうりょうを"), ("聴取", "ちょうしゅ"), ("してきた", "してきた")], "手数料を徴取してきた"),
        ([("犬が", "いぬが"), ("庭を", "にわを"), ("かける", "かける"), ("姿", "すがた")], "犬が庭を駆ける姿"),
        ([("お礼の声を", "おれいのこえを"), ("かける", "かける")], "お礼の声を掛ける"),
        ([("向かいの窓の", "むかいのまどの"), ("日", "ひ"), ("が見えた", "がみえた")], "向かいの窓の灯が見えた"),
        ([("容器内の", "ようきないの"), ("制圧", "せいあつ"), ("を測る", "をはかる")], "容器内の静圧を測る"),
        ([("ブラウザの", "ぶらうざの"), ("規定地", "きていち"), ("に戻す", "にもどす")], "ブラウザの既定値に戻す"),
        ([("画面設定の", "がめんせっていの"), ("規定", "きてい"), ("地", "ち"),
          ("を確認した", "をかくにんした")], "画面設定の既定値を確認した"),
        ([("岸へ寄せる", "きしへよせる"), ("並", "なみ"), ("の", "の"),
          ("感覚", "かんかく"), ("を高台から眺めた", "をたかだからながめた")], "岸へ寄せる波の間隔を高台から眺めた"),
        ([("赤い", "あかい"), ("シミ", "しみ"), ("が残った", "がのこった")], "赤い染みが残った"),
        ([("表面に", "ひょうめんに"), ("幕", "まく"), ("を浮かべる", "をうかべる")], "表面に膜を浮かべる"),
        ([("会議の", "かいぎの"), ("擬似", "ぎじ"), ("を記録する", "をきろくする")], "会議の議事を記録する"),
        ([("手引きの", "てびきの"), ("海底", "かいてい"), ("を済ませた", "をすませた")], "手引きの改訂を済ませた"),
        ([("魚の", "さかなの"), ("悪", "あく"), ("を取り除く", "をとりのぞく")], "魚の灰汁を取り除く"),
    ]
    for (pieces, expected) in cases {
        let result = corrected(pieces)
        #expect(result.text == expected)
        #expect(result.data.map(\.ruby).joined() == pieces.map { $0.1.toKatakana() }.joined())
    }
}

@Test func contextualHomophonesLeaveOtherMeaningsAndProtectedWords() {
    let cases: [[(String, String)]] = [
        [("目撃者の話を", "もくげきしゃのはなしを"), ("聴取", "ちょうしゅ"), ("した", "した")],
        [("机に", "つくえに"), ("掛ける", "かける"), ("布", "ぬの")],
        [("晴れた", "はれた"), ("日", "ひ"), ("が続く", "がつづく")],
        [("要塞を", "ようさいを"), ("制圧", "せいあつ"), ("した", "した")],
        [("人の", "ひとの"), ("感覚", "かんかく"), ("を大切にする", "をたいせつにする")],
        [("深海の", "しんかいの"), ("海底", "かいてい"), ("を調べる", "をしらべる")],
    ]
    for pieces in cases {
        let source = phrase(pieces)
        #expect(ContextualHomophones.rerank(source, reading: source.data.map(\.ruby).joined()) == source)
    }
    let pieces = [("税金を", "ぜいきんを"), ("聴取", "ちょうしゅ")]
    let learned = phrase(pieces, learned: true)
    #expect(ContextualHomophones.rerank(learned, reading: "ぜいきんをちょうしゅ") == learned)
    var user = phrase(pieces)
    user.data[1].metadata.insert(.isFromUserDictionary)
    #expect(ContextualHomophones.rerank(user, reading: "ぜいきんをちょうしゅ") == user)
}

@Test func contextualHomophonesHandleParticlesInsideDictionaryEntries() {
    let cases: [([(String, String)], String)] = [
        ([("神に", "かみに"), ("書く", "かく")], "紙に書く"),
        ([("紙袋の", "かみぶくろの"), ("そこに", "そこに"), ("穴が開いた", "あながあいた")], "紙袋の底に穴が開いた"),
        ([("神に", "かみに"), ("祈る", "いのる")], "神に祈る"),
        ([("虫が", "むしが"), ("なく", "なく"), ("声", "こえ")], "虫が鳴く声"),
        ([("子が", "こが"), ("泣く", "なく"), ("声", "こえ")], "子が泣く声"),
        ([("港に", "みなとに"), ("ついた", "ついた")], "港に着いた"),
        ([("泥の", "どろの"), ("ついた", "ついた"), ("靴", "くつ")], "泥の付いた靴"),
        ([("駅に", "えきに"), ("ついて", "ついて"), ("調べる", "しらべる")], "駅について調べる"),
        ([("発想の", "はっそうの"), ("転換", "てんかん")], "発想の転換"),
        ([("発想の", "はっそうの"), ("手続き", "てつづき")], "発送の手続き"),
        ([("楽曲の", "がっきょくの"), ("歌詞", "かし")], "楽曲の歌詞"),
        ([("契機の", "けいきの"), ("メモリ", "めもり")], "計器の目盛り"),
        ([("パソコンの", "ぱそこんの"), ("メモリ", "めもり")], "パソコンのメモリ"),
        ([("毛布を", "もうふを"), ("そこに", "そこに"), ("置く", "おく")], "毛布をそこに置く"),
        ([("写真を", "しゃしんを"), ("取る", "とる")], "写真を撮る")
    ]
    for (words, expected) in cases {
        let result = corrected(words)
        #expect(result.text == expected)
        #expect(result.data.map(\.ruby) == words.map { $0.1.toKatakana() })
    }
}

@Test func contextualHomophonesAfterGrammarRetainLearningPolicy() {
    let original = phrase([("座席の感覚", "ざせきのかんかく"), ("が広いことがわかった", "がひろいことがわかった")])
    let reading = "ざせきのかんかくがひろいことがわかった"
    let adjusted = LongSentenceGrammar.rerank(original, reading: reading)
    #expect(!adjusted.isLearningTarget)
    let parts = [("座席の", "ざせきの"), ("感覚", "かんかく"), ("が広いことが分かった", "がひろいことがわかった")].map {
        ATOKClauses.Part(reading: $0.1, choice: ATOKClauses.verbatim($0.0, reading: $0.1))
    }
    let result = ContextualHomophones.refineSplit(parts, original: adjusted, reading: reading)
    #expect(result.map(\.choice.text).joined() == "座席の間隔が広いことが分かった")
    #expect(result.allSatisfy { !$0.choice.isLearningTarget })
    var registered = adjusted
    registered.data[0].metadata.insert(.isFromUserDictionary)
    #expect(ContextualHomophones.refineSplit(parts, original: registered, reading: reading).map(\.choice.text) == parts.map(\.choice.text))
}
