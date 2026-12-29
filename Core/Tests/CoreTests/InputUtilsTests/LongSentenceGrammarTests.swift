@testable import Core
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private func grammarCandidate(_ words: [(String, String)]) -> Candidate {
    let data = words.map { word, ruby in
        DicdataElement(word: word, ruby: ruby.toKatakana(), cid: CIDData.一般名詞.cid,
                       mid: MIDData.一般.mid, value: 0)
    }
    return Candidate(text: data.map(\.word).joined(), value: 0,
                     composingCount: .surfaceCount(data.map(\.ruby).joined().count),
                     lastMid: MIDData.一般.mid, data: data)
}

@Test func grammarRepairsPredicateBoundariesWithUnseenPhrases() {
    for (parts, expected) in [
        ([("書類をお", "しょるいをお"), ("あずかり", "あずかり"), ("します", "します")], "書類をお預かりします"),
        ([("ご案内", "ごあんない"), ("致し", "いたし"), ("ます", "ます")], "ご案内いたします"),
        ([("調べ", "しらべ"), ("て見る", "てみる")], "調べてみる"),
        ([("友人に見せて", "ゆうじんにみせて"), ("上げた", "あげた")], "友人に見せてあげた"),
        ([("先に確認した", "さきにかくにんした"), ("方が", "ほうが"), ("いい", "いい")], "先に確認したほうがいい"),
        ([("短い", "みじかい"), ("方を", "ほうを"), ("選ぶ", "えらぶ")], "短いほうを選ぶ"),
        ([("出るつもりは", "でるつもりは"), ("内容だった", "ないようだった")], "出るつもりはないようだった"),
        ([("気付い", "きづい"), ("た", "た")], "気づいた"),
        ([("荷物を片づけた", "にもつをかたづけた"), ("時", "とき"), ("に", "に")], "荷物を片づけたときに"),
        ([("手順を確かめる", "てじゅんをたしかめる"), ("事", "こと")], "手順を確かめること"),
        ([("仕上げた", "しあげた"), ("所", "ところ")], "仕上げたところ"),
        ([("読み直して", "よみなおして"), ("頂ける", "いただける")], "読み直していただける"),
        ([("知らせて", "しらせて"), ("下さい", "ください")], "知らせてください"),
        ([("転ばれ", "ころばれ"), ("内容", "ないよう")], "転ばれないよう"),
        ([("失うことの", "うしなうことの"), ("内容", "ないよう")], "失うことのないよう"),
        ([("強すぎ", "つよすぎ"), ("内容", "ないよう")], "強すぎないよう"),
        ([("作業した時", "さぎょうしたとき")], "作業したとき"),
        ([("伝える", "つたえる"), ("時には", "ときには")], "伝えるときには"),
        ([("事情が", "じじょうが"), ("わかっ", "わかっ"), ("た", "た")], "事情が分かった"),
        ([("休むことがわかった", "やすむことがわかった")], "休むことが分かった"),
        ([("子供が", "こどもが"), ("転ば", "ころば"), ("なかった", "なかった")], "子どもが転ばなかった"),
        ([("見つかれ", "みつかれ"), ("ば良いと", "ばよいと")], "見つかればよいと"),
        ([("流され", "ながされ"), ("内容に", "ないように")], "流されないように"),
        ([("見て頂く", "みていただく")], "見ていただく")
    ] {
        let candidate = grammarCandidate(parts)
        let reading = parts.map(\.1).joined()
        let result = LongSentenceGrammar.rerank(candidate, reading: reading)
        #expect(result.text == expected)
        #expect(result.data.map(\.word).joined() == expected)
        #expect(result.data.map(\.ruby).joined() == reading.toKatakana())
        #expect(!result.isLearningTarget)
    }
}

@Test func grammarKeepsIndependentWordsAndUserChoices() {
    for parts in [
        [("質問した", "しつもんした"), ("方が", "かたが"), ("戻った", "もどった")],
        [("荷物を", "にもつを"), ("上げる", "あげる")],
        [("窓から", "まどから"), ("見る", "みる")],
        [("確認した", "かくにんした"), ("内容だった", "ないようだった")],
        [("致し方", "いたしかた"), ("ない", "ない")],
        [("日時", "にちじ"), ("を", "を")],
        [("調べた", "しらべた"), ("内容に", "ないように")],
        [("良い", "よい"), ("仕事", "しごと")],
        [("春が", "はるが"), ("わかば", "わかば")],
        [("仕事", "しごと"), ("の", "の"), ("内容", "ないよう")],
        [("お知らせ", "おしらせ"), ("内容", "ないよう")],
        [("仕分け", "しわけ"), ("内容", "ないよう")],
        [("説明した", "せつめいした"), ("内容", "ないよう")],
        [("山頂", "さんちょう"), ("で", "で")],
        [("資料を頂く", "しりょうをいただく")],
        [("王様", "おうさま")]
    ] {
        let candidate = grammarCandidate(parts)
        #expect(LongSentenceGrammar.rerank(candidate, reading: parts.map(\.1).joined()).text == candidate.text)
    }
    var learned = grammarCandidate([("戻った", "もどった"), ("時", "とき")])
    learned.data[1].metadata.insert(.isLearned)
    #expect(LongSentenceGrammar.rerank(learned, reading: "もどったとき").text == learned.text)
    var user = grammarCandidate([("見て", "みて"), ("頂く", "いただく")])
    user.data[1].metadata.insert(.isFromUserDictionary)
    #expect(LongSentenceGrammar.rerank(user, reading: "みていただく").text == user.text)
    let normal = grammarCandidate([("戻った", "もどった"), ("時", "とき")])
    #expect(LongSentenceGrammar.rerank(normal, reading: "もどったところ").text == normal.text)
}
