@testable import Core
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private func boundaryPart(_ reading: String, _ text: String) -> ATOKClauses.Part {
    .init(reading: reading, choice: ATOKClauses.verbatim(text, reading: reading))
}

private func refined(_ pairs: [(String, String)]) -> [ATOKClauses.Part] {
    BoundaryCollocations.refine(pairs.map { boundaryPart($0.0, $0.1) })
}

@Test func boundaryCollocationsRepairLocalReadingAcrossClauses() {
    let examples: [([(String, String)], String)] = [
        ([("げんかんに", "玄関に"), ("ここでは", "ここでは"), ("きものを", "着物を"),
          ("ぬいで", "脱いで"), ("たたみを", "畳を")], "玄関にここで履物を脱いで畳を"),
        ([("みほんをもって", "見本を持って"), ("きょうかいに", "協会に"),
          ("いくと", "行くと"), ("みせがしまっていた", "店が閉まっていた")],
         "見本を持って今日買いに行くと店が閉まっていた"),
        ([("とびらの", "扉の"), ("かけきんを", "掛け金を"), ("いましめたと", "戒めたと")],
         "扉の掛け金を今締めたと"),
        ([("かわべに", "川辺に"), ("いしが", "意思が"), ("ふたつならぶ", "二つ並ぶ")],
         "川辺に石が二つ並ぶ"),
        ([("りょうりにんは", "料理人は"), ("いまからすが", "今カラスが"),
          ("しみこんだ", "染み込んだ")], "料理人は今から酢が染み込んだ"),
        ([("きのうは", "機能は"), ("いったから", "いったから"), ("きょうは", "今日は")],
         "昨日は行ったから今日は"),
        ([("きのうは", "昨日は"), ("いった", "言った"), ("へやで", "部屋で")],
         "昨日入った部屋で"),
        ([("むかしは", "昔は"), ("たけで", "たけで"), ("そだてた", "育てた")],
         "昔畑で育てた"),
        ([("せんせいに", "先生に"), ("ききに", "危機に"), ("いったところ", "いったところ"),
          ("せつめいしてくれた", "説明してくれた")], "先生に聞きに行ったところ説明してくれた"),
        ([("かべがみを", "壁紙を"), ("はりかえることになった", "張り替えることになった")],
         "壁紙を貼り替えることになった"),
        ([("くつの", "靴の"), ("かかとが", "踵が"), ("かけてしまったので", "かけてしまったので")],
         "靴のかかとが欠けてしまったので"),
        ([("かいぎの", "会議の"), ("ぼうちょうは", "包丁は"), ("かかと", "踵"),
          ("たずねたら", "尋ねたら")], "会議の傍聴は可かと尋ねたら"),
        ([("みまわりで", "見回りで"), ("まどから", "窓から"), ("いちいち", "いちいち"),
          ("さして", "さして"), ("ばしょを", "場所を")],
         "見回りで窓から一々指して場所を"),
        ([("しょくにんが", "職人が"), ("まっさきに", "真っ先に"), ("さじを", "さじを"),
          ("さがした", "探した")], "職人が真っ先に匙を探した"),
        ([("せんこうで", "選考で"), ("せんに", "線に"), ("もれたひとも", "漏れた人も"),
          ("さくひんを", "作品を"), ("みられる", "見られる")],
         "選考で選に漏れた人も作品を見られる"),
        ([("ちずを", "地図を"), ("おりなおしてから、", "おり直してから、"), ("かばんに", "鞄に")],
         "地図を折り直してから、鞄に"),
        ([("ぬのを", "布を"), ("てまえに", "手前に"), ("おってからは", "折ってからは"),
          ("しを", "死を"), ("はさみで", "ハサミで"), ("きり", "切り")],
         "布を手前に折ってから端をはさみで切り"),
        ([("うんどうかいで", "運動会で"), ("こうていの", "皇帝の"), ("はしに", "橋に"),
          ("あつまった", "集まった")], "運動会で校庭の端に集まった"),
        ([("しやく", "試薬"), ("がさんに", "ガさんに"), ("ふれる", "触れる")],
         "試薬が酸に触れる"),
        ([("きんじょの", "近所の"), ("ひとがた", "人型"), ("ていたにみずと", "低谷水と"),
          ("ばかりに", "ばかりに")], "近所の人が立て板に水とばかりに"),
        ([("あかい", "赤い"), ("しまのものだけ", "島のものだけ"), ("ぱっと", "パッと"),
          ("はえたので", "生えたので"), ("みほんにした", "見本にした")],
         "赤い縞のものだけぱっと映えたので見本にした"),
        ([("しらないふりをして", "知らないふりをして"), ("ほお", "頬"),
          ("かむりを", "カムリを"), ("きめこんだ", "決め込んだ")],
         "知らないふりをしてほおかむりを決め込んだ"),
        ([("ばめん", "場面"), ("といきを", "吐息を"), ("すう", "数"),
          ("ばしょを", "場所を")], "場面と息を吸う場所を"),
        ([("かしょ", "箇所"), ("といきを", "吐息を"), ("すう", "数"),
          ("たいみんぐを", "タイミングを")], "箇所と息を吸うタイミングを"),
        ([("うちがわを", "内側を"), ("はしから", "橋から"),
          ("はしまで", "端島で"), ("まきじゃくで", "巻尺で")],
         "内側を端から端まで巻尺で"),
        ([("はばを", "幅を"), ("はしから", "橋から"),
          ("はしまで", "端島で"), ("じょうぎで", "定規で")],
         "幅を端から端まで定規で"),
        ([("はしの", "橋の"), ("かけ", "賭け"), ("かえで", "楓")],
         "橋の架け替えで"),
        ([("ほどうきょうの", "歩道橋の"), ("かけ", "賭け"), ("かえで", "楓")],
         "歩道橋の架け替えで"),
        ([("ししゅつ", "支出"), ("とくべつ", "特別"), ("して", "して"),
          ("せいさんした", "生産した")], "支出と区別して精算した"),
        ([("けいひ", "経費"), ("とくべつ", "特別"), ("して", "して"),
          ("きろくした", "記録した")], "経費と区別して記録した"),
    ]
    for (pairs, expected) in examples {
        let result = refined(pairs)
        #expect(result.map(\.choice.text).joined() == expected)
        #expect(result.map(\.reading).joined() == pairs.map(\.0).joined())
        #expect(result.allSatisfy { ATOKClauses.isAligned($0.choice, with: $0.reading) })
        #expect(BoundaryCollocations.refine(result).map(\.choice.text).joined() == expected)
    }
}

@Test func boundaryCollocationsRespectContrastingMeanings() {
    let examples: [[(String, String)]] = [
        [("ぬのを", "布を"), ("ほどき、", "ほどき、"), ("いとを", "糸を"), ("おりなおした", "織り直した")],
        [("ここでは", "ここでは"), ("きものを", "着物を"), ("ぬいで", "脱いで"),
         ("せんたくする", "洗濯する")],
        [("きょうかいに", "協会に"), ("いくと", "行くと"), ("かいぎがあった", "会議があった")],
        [("むかしは", "昔は"), ("たけで", "竹で"), ("つくった", "作った")],
        [("みな", "皆"), ("きのうは", "昨日は"), ("いった", "言った"), ("ときく", "と聞く")],
        [("こうていの", "皇帝の"), ("はしに", "橋に"), ("ならんだ", "並んだ")],
        [("かみが", "髪が"), ("さんに", "三に"), ("なった", "なった")],
        [("といきを", "吐息を"), ("すう", "数"), ("かぞえる", "数える")],
        [("はしから", "橋から"), ("はしまで", "端島で"),
         ("ふねで", "船で"), ("むかう", "向かう")],
        [("でんしゃの", "電車の"), ("かけ", "賭け"), ("かえで", "楓")],
        [("ししゅつ", "支出"), ("とくべつ", "特別"), ("して", "して"),
         ("つかう", "使う")],
    ]
    for pairs in examples {
        let original = pairs.map { boundaryPart($0.0, $0.1) }
        let result = BoundaryCollocations.refine(original)
        #expect(result.map(\.choice.text) == original.map(\.choice.text))
        #expect(result.map(\.reading) == original.map(\.reading))
    }
}

@Test func boundaryCollocationsProtectLearnedAndUserDictionaryChoices() {
    var learned = boundaryPart("ここでは", "ここでは")
    learned.choice.data[0].metadata.insert(.isLearned)
    var registered = boundaryPart("きものを", "着物を")
    registered.choice.data[0].metadata.insert(.isFromUserDictionary)
    let rest = [boundaryPart("ぬいで", "脱いで"), boundaryPart("たたみに", "畳に")]
    let left = [learned, boundaryPart("きものを", "着物を")] + rest
    let right = [boundaryPart("ここでは", "ここでは"), registered] + rest
    #expect(BoundaryCollocations.refine(left).map(\.choice.text) == left.map(\.choice.text))
    #expect(BoundaryCollocations.refine(right).map(\.choice.text) == right.map(\.choice.text))

    var broken = boundaryPart("きょうかいに", "協会に")
    broken.choice.data[0].ruby = "キョウカイ"
    let source = [boundaryPart("みほんをもって", "見本を持って"), broken,
                  boundaryPart("みせへ", "店へ")]
    #expect(BoundaryCollocations.refine(source).map(\.choice.text) == source.map(\.choice.text))

    var protected = boundaryPart("とくべつ", "特別")
    protected.choice.data[0].metadata.insert(.isFromUserDictionary)
    let accounting = [boundaryPart("ししゅつ", "支出"), protected,
                      boundaryPart("して", "して"), boundaryPart("せいさんした", "生産した")]
    #expect(BoundaryCollocations.refine(accounting).map(\.choice.text) == accounting.map(\.choice.text))
}

@Test func boundaryCollocationsRepairSplitWordsWithLocalEvidence() {
    let examples: [([(String, String)], String)] = [
        ([ ("かける", "かける"), ("まえにはを", "前にはを"), ("あらう", "洗う"),
           ("ざるを", "猿を") ], "かける前に葉を洗う猿を"),
        ([ ("おく", "置く"), ("かこうしに", "加工しに"), ("たずねた", "訪ねた") ],
         "置くか講師に尋ねた"),
        ([("じしゅうしつに", "自習室に"), ("はへい", "派兵"), ("しつ", "室"),
          ("じかん", "時間")], "自習室には閉室時間"),
        ([("けいびの", "警備の"), ("み", "未"), ("まわりのひと", "周りの人")], "警備の見回りの人"),
        ([("なえを", "苗を"), ("うえ", "上"), ("かえる", "変える")], "苗を植え替える"),
        ([ ("まきすに", "巻きすに"), ("しいた", "しいた"), ("のりを", "ノリを"),
           ("うらがえし", "裏返し") ], "巻きすに敷いた海苔を裏返し"),
        ([ ("ほそく", "細く"), ("きっ", "きっ"), ("たぐを", "タグを"),
           ("てまえに", "手前に") ], "細く切った具を手前に"),
        ([ ("つうろの", "通路の"), ("はしにおいて", "橋において"),
           ("あった", "あった") ], "通路の端に置いてあった"),
        ([ ("ねつでんどうりつを", "熱伝導率を"), ("おなじほうほうでは", "同じ方法では"),
           ("かって", "勝手"), ("くらべた", "比べた") ],
         "熱伝導率を同じ方法で測って比べた"),
        ([ ("みずを", "水を"), ("すう", "数"), ("そざいに", "素材に") ],
         "水を吸う素材に"),
        ([ ("すと", "スト"), ("さとうを", "砂糖を") ], "酢と砂糖を"),
        ([ ("にているうちに", "似ているうちに"), ("しるが", "知るが"),
           ("にごる", "濁る") ], "煮ているうちに汁が濁る"),
        ([ ("すそのはしは", "裾野橋は"), ("まつりぬいで", "まつり縫いで") ],
         "裾の端はまつり縫いで"),
        ([ ("たけを", "たけを"), ("ほそく", "補足"), ("さいた", "最多"),
           ("ざいりょうは", "材料は"), ("おれ", "俺"), ("やすいので", "安いので") ],
         "たけを細く割いた材料は折れやすいので"),
        ([ ("うえ", "上"), ("かえたばかりの", "変えたばかりの"),
           ("きが", "気が"), ("かぜで", "風で") ],
         "植え替えたばかりの木が風で")
    ]
    for (pairs, expected) in examples {
        let result = refined(pairs)
        #expect(result.map(\.choice.text).joined() == expected)
        #expect(result.map(\.reading).joined() == pairs.map(\.0).joined())
        #expect(result.allSatisfy { ATOKClauses.isAligned($0.choice, with: $0.reading) })
        #expect(BoundaryCollocations.refine(result).map(\.choice.text).joined() == expected)
    }
}

@Test func boundaryCollocationsKeepContrastingSplitWordsAndProtectedChoices() {
    let contrasts: [[(String, String)]] = [
        [("みずを", "水を"), ("すう", "数"), ("ひと", "人")],
        [("きょうそうに", "競争に"), ("すと", "スト"), ("さとう", "佐藤")],
        [("すそのはしは", "裾野橋は"), ("しゅくばに", "宿場に")],
        [("まきすに", "巻きすに"), ("しいた", "しいた"), ("きのこを", "キノコを")],
        [("はしにおいて", "橋において"), ("かんがえる", "考える")],
        [("うえ", "上"), ("かえたばかりの", "変えたばかりの"),
         ("せっていが", "設定が")]
    ]
    for pairs in contrasts {
        #expect(refined(pairs).map(\.choice.text) == pairs.map(\.1))
    }

    var learned = boundaryPart("ほそく", "補足")
    learned.choice.data[0].metadata.insert(.isLearned)
    let source = [boundaryPart("たけを", "たけを"), learned,
                  boundaryPart("さいた", "最多"), boundaryPart("ざいりょうは", "材料は")]
    #expect(BoundaryCollocations.refine(source).map(\.choice.text) == source.map(\.choice.text))

    var registered = boundaryPart("すう", "数")
    registered.choice.data[0].metadata.insert(.isFromUserDictionary)
    let moisture = [boundaryPart("みずを", "水を"), registered, boundaryPart("そざい", "素材")]
    #expect(BoundaryCollocations.refine(moisture).map(\.choice.text) == moisture.map(\.choice.text))
}
