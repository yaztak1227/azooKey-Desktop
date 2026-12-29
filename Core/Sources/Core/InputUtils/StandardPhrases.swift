import KanaKanjiConverterModuleWithDefaultDictionary

/// 初期学習用の短句。個人の学習ストアには書き込まず、初回の自動分割だけに使う。
enum StandardPhrases {
    // 同じ意味で活用できる連語と、表現全体で意味の決まる慣用句を分ける。
    static let entries: [String: String] = {
        var result = [
            "いっせきをとうじる": "一石を投じる", "いっせきをとうじた": "一石を投じた",
            "こけつにいらずんばこじをえず": "虎穴に入らずんば虎子を得ず",
            "いそがばまわれ": "急がば回れ", "ふくすいぼんにかえらず": "覆水盆に返らず",
            "ねみみにみず": "寝耳に水", "かりてきたねこ": "借りてきた猫",
            "のれんにうでおし": "のれんに腕押し", "あおなにしお": "青菜に塩",
            "ほねおりそんのくたびれもうけ": "骨折り損のくたびれもうけ",
            "ちりもつもればやまとなる": "ちりも積もれば山となる",
            "あめふってじかたまる": "雨降って地固まる",
            "あまだれいしをうがつ": "雨垂れ石をうがつ",
            "ほとけのかおもさんどまで": "仏の顔も三度まで",
            "うまのみみにねんぶつ": "馬の耳に念仏", "ねこにこばん": "猫に小判",
            "たていたにみず": "立て板に水", "いしのうえにもさんねん": "石の上にも三年",
            "さるもきからおちる": "猿も木から落ちる", "めからうろこ": "目からうろこ",
            "あしもとにごちゅうい": "足元にご注意",
            "おせわになっております": "お世話になっております",
            "よろしくおねがいいたします": "よろしくお願いいたします"
        ]
        func forms(_ reading: String, _ text: String, _ endings: [String]) {
            for ending in endings { result[reading + ending] = text + ending }
        }
        let ra = ["る", "った", "って", "らない", "ります", "りました"]
        forms("あめがあが", "雨が上が", ra)
        forms("あめがふ", "雨が降", ra)
        forms("ゆきがふ", "雪が降", ra)
        forms("かねがな", "鐘が鳴", ra)
        forms("せんにもれ", "選に漏れ", ["る", "た", "て", "ました"])
        forms("あみをは", "網を張", ra)
        forms("ききにい", "聞きに行", ["く", "った", "って", "きます", "きました"])
        forms("ひがくれ", "日が暮れ", ["る", "た", "て", "ます", "ました"])
        forms("はながさ", "花が咲", ["く", "いた", "いて", "きます", "きました"])
        forms("かぜをひ", "風邪をひ", ["く", "いた", "いて", "きます", "きました"])
        forms("おなかがす", "お腹が空", ["く", "いた", "いて", "きました"])
        forms("くちびをき", "口火を切", ra)
        forms("ちょうじりがあ", "帳尻が合", ["う", "った", "って", "わない"])
        forms("きもをつぶ", "肝をつぶ", ["す", "した", "して"])
        forms("しっぽをつか", "しっぽをつか", ["む", "んだ", "んで"])
        return result
    }()

    // Every match starts at a clause boundary. Stop at the first impossible prefix.
    private static let prefixes: Set<String> = {
        let keys = Array(entries.keys) + TechnicalTermCandidates.compoundReadings
        return Set(keys.flatMap { key in key.indices.map { String(key[...$0]) } })
    }()

    /// Match only from a clause boundary through a complete string of dictionary
    /// elements. Carry inflections, particles and punctuation in the final clause.
    static func grouping(_ parts: [ATOKClauses.Part]) -> [ATOKClauses.Part] {
        var result: [ATOKClauses.Part] = []
        var start = 0
        while start < parts.count {
            var key = ""
            var match: (end: Int, count: Int, text: String)?
            scan: for index in start..<parts.count {
                let part = parts[index]
                guard part.choice.actions.isEmpty,
                      ATOKClauses.isAligned(part.choice, with: part.reading),
                      !part.choice.data.contains(where: {
                          $0.metadata.contains(.isLearned) || $0.metadata.contains(.isFromUserDictionary)
                      }) else { break }
                for (offset, item) in part.choice.data.enumerated() {
                    key += item.ruby.toHiragana()
                    guard prefixes.contains(key) else { break scan }
                    if let text = entries[key] {
                        match = (index, offset + 1, text)
                    } else if let word = TechnicalTermCandidates.unambiguousCompound(for: key) {
                        // A longer noun may span several low-ranked dictionary hits.
                        // Do not swallow the beginning of the next content word.
                        let rest = part.choice.data.dropFirst(offset + 1)
                        if rest.isEmpty || rest.first.map({ CIDData.isJoshi(cid: $0.lcid) || "、。".contains($0.word) }) == true {
                            match = (index, offset + 1, word)
                        }
                    }
                }
            }
            guard let match else {
                result.append(parts[start])
                start += 1
                continue
            }
            let group = parts[start...match.end]
            let reading = group.map(\.reading).joined()
            let tail = parts[match.end].choice
            let suffix = tail.data.dropFirst(match.count)
            let text = match.text + suffix.map(\.word).joined()
            var choice: Candidate
            if text == group.map(\.choice.text).joined() {
                choice = Candidate(text: text, value: group.reduce(0) { $0 + $1.choice.value },
                                   composingCount: .surfaceCount(reading.count), lastMid: tail.lastMid,
                                   data: group.flatMap(\.choice.data),
                                   isLearningTarget: group.allSatisfy { $0.choice.isLearningTarget })
            } else {
                // A synthetic spelling is not evidence of a personal preference.
                choice = ATOKClauses.verbatim(text, reading: reading)
            }
            result.append(.init(reading: reading, choice: choice))
            start = match.end + 1
        }
        return result
    }
}
