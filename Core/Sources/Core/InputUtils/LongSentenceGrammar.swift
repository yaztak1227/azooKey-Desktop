import KanaKanjiConverterModuleWithDefaultDictionary

/// 長い候補の中で、辞書の語境界をまたぐ文法語の表記だけを補正する。
/// 語の読みを変えず、ユーザー辞書や学習済み候補はそのまま残す。
enum LongSentenceGrammar {
    static func rerank(_ candidate: Candidate, reading: String) -> Candidate {
        guard candidate.actions.isEmpty, candidate.data.map(\.word).joined() == candidate.text,
              candidate.data.map(\.ruby).joined().toKatakana() == reading.toKatakana(),
              !candidate.data.contains(where: {
                  $0.metadata.contains(.isFromUserDictionary) || $0.metadata.contains(.isLearned)
              }) else { return candidate }

        var data = candidate.data
        var changed = false
        var prefix = ""
        for index in data.indices {
            defer { prefix = String((prefix + data[index].word).suffix(16)) }
            let ruby = data[index].ruby.toKatakana()
            var word = data[index].word
            let nextWord = data.dropFirst(index + 1).first?.word ?? ""

            // 「日時」「仕事内容」などの名詞ではなく、用言に続く形式名詞だけ。
            for (kanji, kana, suffixes) in [
                ("時", "とき", "トキ"), ("事", "こと", "コト"), ("所", "ところ", "トコロ")
            ] {
                guard let range = word.range(of: kanji, options: .backwards) else { continue }
                let tail = String(word[range.upperBound...])
                guard ["", "に", "は", "も", "には", "にも", "から", "まで", "に、", "は、", "、", "。"].contains(tail),
                      ruby.hasSuffix(suffixes + tail.toKatakana()) else { continue }
                let before = prefix + word[..<range.lowerBound]
                guard followsPredicate(before, for: kanji) else { continue }
                word.replaceSubrange(range, with: kana)
                break
            }

            // 「事情が分かる」「〜だと分かった」。若葉・若者といった名詞は対象外。
            if let stem = word.range(of: "わか", options: .backwards),
               ruby.hasSuffix(String(word[stem.lowerBound...]).toKatakana()),
               ["が", "だと", "たと", "ると", "いと", "まで", "よく", "良く", "だけに", "くと", "か", "公開と", "違いを"]
                .contains(where: (prefix + word[..<stem.lowerBound]).hasSuffix) {
                let next = word[stem.upperBound...].first ?? nextWord.first
                if let next, "らりるれっ".contains(next) {
                    word.replaceSubrange(stem, with: "分か")
                }
            }

            // 「連絡をいたす」「お預かりする」。独立した「致し方」などは除く。
            if word.hasPrefix("致し"), ruby.hasPrefix("イタシ"),
               ["ます", "まし", "ませ", "たい", "た"].contains(where: (String(word.dropFirst(2)) + nextWord).hasPrefix),
               ["を", "連絡", "案内", "説明", "失礼", "確認", "お願い", "承知", "お待ち"].contains(where: prefix.hasSuffix) {
                word = "いたし" + word.dropFirst(2)
            }
            if prefix.hasSuffix("お"), word.hasPrefix("あずかり"), ruby.hasPrefix("アズカリ") {
                word = "預かり" + word.dropFirst(4)
            }
            if word.hasPrefix("方"), ruby.hasPrefix("ホウ"),
               ["上の", "下の", "左の", "右の", "奥の", "大きい", "小さい", "長い", "短い", "早い", "遅い", "した", "ない"]
                .contains(where: prefix.hasSuffix),
               ["が", "の", "に", "を", "は"].contains(where: (String(word.dropFirst()) + nextWord).hasPrefix) {
                word = "ほう" + word.dropFirst()
            }
            // 「試してみる」と「写真を見る」、「開けてあげる」と「荷物を上げる」。
            if word == "て見る", ruby == "テミル",
               ["試し", "解い", "ほどい", "開け", "調べ", "確かめ", "使っ", "やっ", "考え"].contains(where: prefix.hasSuffix) {
                word = "てみる"
            }
            if word.hasPrefix("上げ"), ruby.hasPrefix("アゲ"),
               ["開けて", "教えて", "読んで", "貸して", "手伝って", "見せて"].contains(where: prefix.hasSuffix) {
                word = "あげ" + word.dropFirst(2)
            }
            if word.hasPrefix("片付け"), ruby.hasPrefix("カタヅケ"),
               word == "片付け" || ["道具を", "机を", "部屋を", "食器を"].contains(where: prefix.hasSuffix) {
                word = "片づけ" + word.dropFirst(3)
            }
            if word.hasPrefix("気付"), ruby.hasPrefix("キヅ") {
                word = "気づ" + word.dropFirst(2)
            }

            if word.hasPrefix("子供"), ruby.hasPrefix("コドモ"),
               ["", "が", "の", "を", "と", "は", "に", "も", "たち", "用"].contains(String(word.dropFirst(2))) {
                word = "子ども" + word.dropFirst(2)
            }
            if let adjective = word.range(of: "良い"), ruby.contains("ヨイ") {
                let before = prefix + word[..<adjective.lowerBound]
                if ["ば", "ておくと", "でおくと", "たほうが", "見晴らしの", "日当たりの", "足場の", "都合の"]
                    .contains(where: before.hasSuffix) {
                    word.replaceSubrange(adjective, with: "よい")
                }
            }
            if word.hasPrefix("良く"), ruby.hasPrefix("ヨク"),
               ["見え", "聞こえ", "分か", "わか"].contains(where: (String(word.dropFirst(2)) + (data.dropFirst(index + 1).first?.word ?? "")).hasPrefix) {
                word = "よく" + word.dropFirst(2)
            }

            // 「して頂く」「見て下さる」の補助動詞。名詞の「頂」や
            // 単独で使う「頂く」は直前の接続が違うため対象外。
            for (kanji, kana, pronunciation) in [
                ("頂", "いただ", "イタダ"), ("下さ", "くださ", "クダサ")
            ] {
                guard ruby.contains(pronunciation), let range = word.range(of: kanji) else { continue }
                let before = prefix + word[..<range.lowerBound]
                guard before.hasSuffix("て") || before.hasSuffix("で") else { continue }
                word.replaceSubrange(range, with: kana)
            }

            // 「〜され内容」は「〜されないよう」の語境界の誤認。
            // 「説明した内容」のような本来の名詞は変えない。
            if word.hasPrefix("内容だ"), ruby.hasPrefix("ナイヨウダ"),
               ["気は", "気が", "つもりは", "つもりが", "余裕は", "予定は"].contains(where: prefix.hasSuffix) {
                word = "ないよう" + word.dropFirst(2)
            }
            if let noun = word.range(of: "内容", options: .backwards),
               ["", "に", "に、"].contains(String(word[noun.upperBound...])),
               ruby.hasSuffix("ナイヨウ" + String(word[noun.upperBound...]).toKatakana()) {
                let before = prefix + word[..<noun.lowerBound]
                if before.hasSuffix("ことの") || negativeStem(before) {
                    word.replaceSubrange(noun, with: "ないよう")
                }
            }

            if word != data[index].word {
                data[index].word = word
                changed = true
            }
        }
        guard changed else { return candidate }
        var result = candidate
        result.data = data
        result.text = data.map(\.word).joined()
        // 合成した表記を辞書由来の学習として保存しない。
        result.isLearningTarget = false
        return result
    }

    private static func followsPredicate(_ text: String, for word: String) -> Bool {
        if text.hasSuffix("ない") { return true }
        guard let last = text.last else { return false }
        switch word {
        case "時", "所": return "たるうくすつぬむぶぐい".contains(last)
        case "事": return "たるうくすつぬむぶぐ".contains(last)
        default: return false
        }
    }

    private static func negativeStem(_ text: String) -> Bool {
        // 「お知らせ内容」「仕分け内容」などの名詞連結を避ける。
        text.hasSuffix("れ") || text.hasSuffix("すぎ") || text.hasSuffix("音を立て")
            || (text.contains("を") && (text.hasSuffix("け") || text.hasSuffix("し")))
    }
}
