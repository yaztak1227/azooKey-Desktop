@testable import Core
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private func verbPhrase(_ pieces: [(String, String)]) -> Candidate {
    let data = pieces.map { word, ruby in
        DicdataElement(word: word, ruby: ruby.toKatakana(), cid: CIDData.一般名詞.cid,
                       mid: MIDData.一般.mid, value: 0)
    }
    return Candidate(text: data.map(\.word).joined(), value: -10,
                     composingCount: .surfaceCount(data.map(\.ruby).joined().count),
                     lastMid: MIDData.一般.mid, data: data)
}

@Test func verbHomophonesUseInflectedObjectAndSubjectCollocations() {
    let cases: [([(String, String)], String)] = [
        ([ ("十分に", "じゅうぶんに"), ("売れた", "うれた"), ("桃を食べる", "ももをたべる") ],
         "十分に熟れた桃を食べる"),
        ([ ("丘に家が", "おかにいえが"), ("立っていた", "たっていた") ],
         "丘に家が建っていた"),
        ([ ("新しい住宅を", "あたらしいじゅうたくを"), ("立てる", "たてる") ],
         "新しい住宅を建てる"),
        ([ ("通路に自転車を", "つうろにじてんしゃを"), ("止めない", "とめない") ],
         "通路に自転車を停めない"),
        ([ ("古い地図に", "ふるいちずに"), ("乗って", "のって"), ("いる", "いる") ],
         "古い地図に載っている"),
        ([ ("窓から朝日が", "まどからあさひが"), ("指し", "さし"), ("込んだ", "こんだ") ],
         "窓から朝日が差し込んだ"),
        ([ ("記念に似顔絵を", "きねんににがおえを"), ("書いて", "かいて"), ("渡す", "わたす") ],
         "記念に似顔絵を描いて渡す"),
        ([ ("夕食に玄米を", "ゆうしょくにげんまいを"), ("焼いた", "たいた") ],
         "夕食に玄米を炊いた"),
        ([ ("週末は故郷へ", "しゅうまつはこきょうへ"), ("変える", "かえる") ],
         "週末は故郷へ帰る"),
    ]
    for (pieces, expected) in cases {
        let source = verbPhrase(pieces)
        let reading = source.data.map(\.ruby).joined()
        let result = ContextualHomophones.rerank(source, reading: reading)
        #expect(result.text == expected)
        #expect(result.data.map(\.word).joined() == expected)
        #expect(result.data.map(\.ruby).joined() == reading)
    }
}

@Test func verbHomophonesLeaveOtherMeaningsUntouched() {
    let cases: [[(String, String)]] = [
        [("店で", "みせで"), ("売れた", "うれた"), ("トマトを買う", "とまとをかう")],
        [("舞台に俳優が", "ぶたいにはいゆうが"), ("立った", "たった")],
        [("旗を", "はたを"), ("立てる", "たてる")],
        [("時計を", "とけいを"), ("止めた", "とめた")],
        [("電車に", "でんしゃに"), ("乗って", "のって"), ("行く", "いく")],
        [("方向を", "ほうこうを"), ("指して", "さして")],
        [("日記を", "にっきを"), ("書いた", "かいた")],
        [("肉を", "にくを"), ("焼いた", "やいた")],
        [("設定を", "せっていを"), ("変える", "かえる")],
    ]
    for pieces in cases {
        let source = verbPhrase(pieces)
        #expect(ContextualHomophones.rerank(source, reading: source.data.map(\.ruby).joined()) == source)
    }
}
