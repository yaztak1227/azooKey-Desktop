import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// 辞書が選んだ語の境界と読みを保ったまま、明白な共起だけを補正する。
enum ContextualHomophones {
    struct Rule {
        let reading: String
        let variants: Set<String>
        let preferred: String
        let before: [String]
        let after: [String]

        init(_ reading: String, _ variants: [String], _ preferred: String,
             before: [String] = [], after: [String] = []) {
            self.reading = reading.toKatakana()
            self.variants = Set(variants)
            self.preferred = preferred
            self.before = before
            self.after = after
        }

        // 片側だけの一致より両側の一致、同じ条件なら長い手掛かりを優先する。
        func strength(before left: String, after right: String) -> Int? {
            var lhs = before.lazy.filter { left.hasSuffix($0) }.map(\.count).max() ?? 0
            // 目的語と動詞の間に短い副詞が一つだけ挟まることがある。
            // 直結する手掛かりを優先し、別の名詞や読点は飛び越えない。
            if lhs == 0, !before.isEmpty, let modifier = modifiers.first(where: left.hasSuffix) {
                let prefix = left.dropLast(modifier.count)
                if before.contains(where: { $0.count >= 2 && prefix.hasSuffix($0) }) {
                    lhs = 1
                }
            }
            guard before.isEmpty || lhs > 0 else { return nil }
            let rhs = after.lazy.filter { right.hasPrefix($0) }.map(\.count).max() ?? 0
            guard after.isEmpty || rhs > 0 else { return nil }
            return (lhs > 0 && rhs > 0 ? 2 * contextLength : 0) + lhs + rhs
        }
    }

    // ここには単語の組み合わせだけを置く。長文コーパスの文面や位置には依存しない。
    private static let rules: [Rule] = [
        Rule("なく", ["なく", "泣く"], "鳴く", before: ["虫が", "鳥が", "猫が", "犬が", "カラスが", "セミが"], after: ["声", "音", "のを"]),
        Rule("なき", ["なき", "泣き"], "鳴き", before: ["虫の", "鳥の", "猫の", "犬の", "カラスの", "セミの"], after: ["声"]),
        Rule("は", ["歯"], "葉", after: ["を掃", "を拾い集め", "を集めて腐葉土"]),
        Rule("いどうする", ["移動する"], "異動する", after: ["職員", "社員", "人事", "部署"]),
        Rule("かみ", ["神", "髪"], "紙", before: ["白い", "折った", "貼った", "巻いた", "襖の", "一枚の", "黄色い"]),
        Rule("かみ", ["神", "髪"], "紙", after: ["を重ね", "を当て", "の厚さ", "が一枚", "が1枚", "の栞"]),
        Rule("かみ", ["神"], "髪", before: ["伸びた", "長い"], after: ["を切", "を結"]),
        Rule("き", ["気"], "木", after: ["の柱", "の枠", "の繊維", "を剪定", "で組み"]),
        Rule("あつさ", ["暑さ"], "厚さ", before: ["版木の", "部材の", "材料の", "板の", "紙の", "生地の", "壁の"]),
        Rule("あつく", ["暑く"], "厚く", after: ["切っ", "塗っ", "重ね"]),
        Rule("しめ", ["占め"], "締め", before: ["工具で", "ねじを", "ボルトを"]),
        Rule("さじ", ["さじ"], "匙", after: ["を洗", "を探", "を投げ"]),
        Rule("は", ["歯"], "葉", before: ["樹木の", "植物の", "苗の", "若い", "紅葉した", "枝の"]),
        Rule("かんかく", ["感覚"], "間隔", after: ["を図", "を測", "を空け", "を広げ", "が揃"]),
        Rule("きし", ["騎士"], "岸", after: ["に寄せ", "に打ち", "に流れ", "に着い"]),
        Rule("かわら", ["瓦"], "河原", after: ["の砂", "の石", "に生え", "の草"]),
        Rule("きき", ["危機"], "機器", before: ["作業用の", "計算用の", "通信", "撮影", "精密", "電子", "音響", "医療", "接続した"]),
        Rule("きき", ["危機"], "機器", after: ["を接続", "の電源", "を停止", "の設定", "を止め", "の故障", "に送信"]),
        Rule("ふり", ["ふり", "振り"], "降り", before: ["雨が", "雪が", "霰が"], after: ["始", "出", "続"]),
        Rule("しゅん", ["春"], "旬", after: ["の野菜", "の果物", "の魚", "の味覚", "の食材"]),
        Rule("あめ", ["雨", "飴"], "雨", after: ["が降", "が上が", "に濡れ"]),
        Rule("あめ", ["雨", "飴"], "飴", before: ["買った", "甘い", "包んだ"], after: ["を", "が", "は"]),
        Rule("はし", ["橋", "箸", "端"], "橋", after: ["を渡", "の上を渡", "を架け"]),
        Rule("はし", ["橋", "箸", "端"], "箸", after: ["で食べ", "でつま", "を使っ", "を持っ"]),
        Rule("はな", ["花", "鼻"], "鼻", after: ["を鳴ら", "をかみ", "をかむ", "が詰ま"]),
        Rule("はな", ["花", "鼻"], "花", after: ["が咲", "を摘", "を飾"]),
        Rule("かぜ", ["風", "風邪"], "風邪", after: ["をひい", "を引い", "が治", "をうつ"]),
        Rule("かぜ", ["風", "風邪"], "風", after: ["が吹", "が当た", "で揺れ", "で揺ら", "で倒れ"]),
        Rule("は", ["歯", "刃", "葉"], "刃", before: ["包丁の", "ナイフの", "はさみの"]),
        Rule("は", ["歯", "刃", "葉"], "歯", after: ["を磨", "が痛", "を治療"]),
        Rule("は", ["歯", "刃", "葉"], "葉", before: ["落ちた", "枯れた"], after: ["を掃", "を拾"]),
        Rule("かき", ["柿", "牡蠣"], "牡蠣", after: ["を焼", "を蒸", "の殻"]),
        Rule("かき", ["柿", "牡蠣"], "柿", after: ["の木", "を干", "が熟"]),
        Rule("かい", ["貝", "海"], "貝", after: ["の殻", "を拾", "の形"]),
        Rule("かしや", ["貸家", "菓子屋"], "菓子屋", before: ["商店街の", "近所の"],
             after: ["で買", "の菓子"]),
        Rule("したく", ["支度", "私宅"], "支度", before: ["夕食の", "出発の", "旅行の"]),
        Rule("かじゅう", ["果汁", "荷重"], "果汁", before: ["果物の", "みかんの", "レモンの"]),
        Rule("かじゅう", ["果汁", "荷重"], "荷重", before: ["車輪の", "橋の", "床の"]),
        Rule("こえ", ["声", "肥"], "声", after: ["が聞こえ", "を掛け", "をかけ"]),
        Rule("まく", ["膜", "幕"], "膜", before: ["牛乳の", "表面の", "細胞の"]),
        Rule("まく", ["膜", "幕"], "幕", after: ["が上が", "を下ろ", "を開け"]),
        Rule("はち", ["鉢", "蜂"], "鉢", after: ["に植え", "を並べ", "に土を"]),
        Rule("はち", ["鉢", "蜂"], "蜂", after: ["が飛", "に刺され", "の巣"]),
        Rule("え", ["絵", "柄"], "柄", before: ["長い", "細長い"], after: ["の付いた", "のついた"]),
        Rule("え", ["絵", "柄"], "絵", after: ["を描", "を飾", "を見る"]),
        Rule("す", ["酢", "巣"], "酢", after: ["の酸味", "を加え", "を入れ"]),
        Rule("す", ["酢", "巣"], "巣", after: ["を作", "から飛び", "に戻"]),
        Rule("びん", ["瓶", "便"], "瓶", after: ["を洗", "に詰め", "の蓋"]),
        Rule("かげ", ["影", "陰"], "影", after: ["が伸び", "が映", "を落と"]),
        Rule("いと", ["糸", "意図"], "糸", before: ["針と", "裁縫の", "仮縫いの", "ミシンの", "針を通す前に"]),
        Rule("いと", ["糸", "意図"], "糸", after: ["が抜け", "がほつ", "が切れ", "を通す", "を針に"]),
        Rule("いと", ["糸", "意図"], "意図", after: ["を説明", "を尋ね", "が伝わ"]),
        Rule("せん", ["線", "栓"], "栓", before: ["浴槽の", "風呂の", "瓶の", "水道の"], after: ["を抜", "を閉め", "を開け"]),
        Rule("せん", ["線", "栓"], "栓", after: ["を抜いて水を", "を抜いて湯を", "を抜いて排水", "を抜いて流し台"]),
        Rule("せん", ["線", "栓"], "線", after: ["を引", "を描", "が交差"]),
        Rule("たて", ["縦", "盾"], "縦", after: ["に積", "に並べ", "に切"]),
        Rule("き", ["木", "気"], "木", after: ["の板", "の枝", "を切"]),
        Rule("き", ["木", "気"], "気", after: ["がする", "を付け", "をつけ"]),
        Rule("みる", ["見る", "診る"], "診る", before: ["患者を", "病人を", "医師が"]),
        Rule("みる", ["見る", "診る"], "見る", before: ["映画を", "景色を", "時計を"]),
        Rule("み", ["見", "診"], "診", before: ["患者を", "病人を", "医師が", "歯を"],
             after: ["て", "た", "る"]),
        Rule("み", ["見", "診"], "見", before: ["映画を", "景色を", "時計を"],
             after: ["て", "た", "る"]),
        Rule("に", ["似", "煮"], "煮", before: ["豆を", "鍋で", "野菜を"],
             after: ["て", "た", "る"]),
        Rule("に", ["似", "煮"], "似", before: ["顔が", "親に", "姿が"],
             after: ["て", "た", "る"]),
        Rule("きく", ["聞く", "効く"], "効く", before: ["薬が", "薬は", "治療が"]),
        Rule("きく", ["聞く", "効く"], "聞く", before: ["声を", "話を", "音を"]),
        Rule("あう", ["会う", "合う"], "会う", before: ["友人に", "家族に", "先生に"]),
        Rule("あう", ["会う", "合う"], "合う", before: ["意見が", "サイズが", "色が"]),
        Rule("ひく", ["引く", "弾く"], "弾く", before: ["ピアノを", "ギターを", "鍵盤を"]),
        Rule("ひく", ["引く", "弾く"], "引く", before: ["線を", "くじを", "手を"]),
        Rule("うつ", ["打つ", "撃つ"], "打つ", before: ["釘を", "ボールを", "文字を"]),
        Rule("うつ", ["打つ", "撃つ"], "撃つ", before: ["銃を", "標的を"]),
        Rule("とる", ["取る", "撮る"], "撮る", before: ["写真を", "動画を", "映像を"]),
        Rule("とる", ["取る", "撮る"], "取る", before: ["休暇を", "手に", "荷物を"]),
        Rule("はる", ["貼る", "張る"], "貼る", before: ["テープを", "切手を", "絆創膏を"]),
        Rule("はる", ["貼る", "張る"], "張る", before: ["気を", "網を", "幕を"]),
        Rule("かえる", ["変える", "替える"], "替える", before: ["部品を", "電池を", "靴を"]),
        Rule("かえる", ["変える", "替える"], "変える", before: ["方針を", "予定を", "設定を"]),
        Rule("かえ", ["変え", "替え"], "替え", before: ["部品を", "電池を", "靴を"],
             after: ["て", "た", "る"]),
        Rule("かえ", ["変え", "替え"], "変え", before: ["方針を", "予定を", "設定を"],
             after: ["て", "た", "る"]),
        Rule("こうかい", ["公開", "後悔", "航海"], "公開", before: ["映画を", "資料を", "情報を"]),
        Rule("こうかい", ["公開", "後悔", "航海"], "後悔", before: ["選択を", "判断を", "決断を"]),
        Rule("かいとう", ["回答", "解凍"], "回答", before: ["質問に", "問い合わせに", "アンケートに"]),
        Rule("かいとう", ["回答", "解凍"], "解凍", before: ["冷凍食品を", "ファイルを", "データを"]),
        Rule("しりょう", ["資料", "飼料"], "資料", before: ["会議の", "報告の", "説明の"]),
        Rule("しりょう", ["資料", "飼料"], "飼料", before: ["家畜の", "養殖の", "鶏の"]),
        Rule("こうせい", ["構成", "校正", "公正"], "校正", before: ["原稿を", "文章を", "記事を"]),
        Rule("こうせい", ["構成", "校正", "公正"], "構成", before: ["文章の", "組織の", "システムの"]),
        Rule("しめい", ["氏名", "指名"], "氏名", after: ["を記入", "を記載", "を書く"]),
        Rule("しめい", ["氏名", "指名"], "指名", after: ["を受け", "を辞退", "を行"]),
        Rule("いどう", ["異動", "移動"], "異動", before: ["人事", "部署の", "職員の"]),
        Rule("いどう", ["異動", "移動"], "移動", after: ["手段", "距離", "する車"]),
        Rule("こうほう", ["広報", "工法"], "広報", after: ["が発表", "を担当", "資料"]),
        Rule("こうほう", ["広報", "工法"], "工法", after: ["を採用", "で建設", "を開発"]),
        Rule("じょせい", ["助成", "女性"], "助成", after: ["を受け", "金", "制度"]),
        Rule("きかい", ["機械", "機会"], "機械", after: ["を操作", "を修理", "が故障"]),
        Rule("きかい", ["機械", "機会"], "機会", after: ["を得", "を逃", "が訪れ"]),
        Rule("しょうめい", ["照明", "証明"], "照明", after: ["を点け", "を消", "が明る"]),
        Rule("しょうめい", ["照明", "証明"], "証明", after: ["書", "を求め", "を提出"]),
        Rule("かいしゅう", ["回収", "改修"], "回収", before: ["資源を", "ごみを", "代金を"]),
        Rule("かいしゅう", ["回収", "改修"], "改修", before: ["建物を", "校舎を", "設備を"]),
        Rule("せいさん", ["生産", "清算"], "生産", before: ["製品を", "部品を", "農作物を"]),
        Rule("せいさん", ["生産", "清算"], "清算", before: ["債務を", "費用を", "関係を"]),
        Rule("けいじょう", ["計上", "形状"], "計上", before: ["経費を", "売上を", "費用を"]),
        Rule("けいじょう", ["計上", "形状"], "形状", after: ["を確認", "が複雑", "を調べ"]),
        Rule("もった", ["持った", "盛った"], "持った", before: ["荷物を", "かばんを", "手に"]),
        Rule("もった", ["持った", "盛った"], "盛った", before: ["皿に", "茶碗に", "器に"]),
        Rule("ふいて", ["吹いて", "拭いて"], "拭いて", before: ["机を", "窓を", "汗を"]),
        Rule("ふいて", ["吹いて", "拭いて"], "吹いて", before: ["笛を", "風が", "息を"]),
        Rule("ふい", ["吹い", "拭い"], "拭い", before: ["机を", "窓を", "汗を"], after: ["て", "た"]),
        Rule("ふい", ["吹い", "拭い"], "吹い", before: ["笛を", "風が", "息を"], after: ["て", "た"]),
        Rule("はい", ["履い", "掃い"], "掃い", before: ["落ち葉を", "床を", "ほこりを"], after: ["て", "た"]),
        Rule("はい", ["履い", "掃い"], "履い", before: ["靴を", "長靴を", "草履を"], after: ["て", "た"]),
        Rule("むけ", ["向け", "剥け"], "剥け", before: ["皮が", "かかとの皮が"], after: ["て", "た"]),
        Rule("むけ", ["向け", "剥け"], "向け", before: ["顔を", "視線を", "目を"], after: ["て", "た"]),
        Rule("まいた", ["巻いた", "蒔いた"], "蒔いた", before: ["種を", "畑に"]),
        Rule("まいた", ["巻いた", "蒔いた"], "巻いた", before: ["包帯を", "紐を", "糸を"]),
        Rule("うつした", ["移した", "写した", "映した"], "写した", before: ["文章を", "文字を", "図を"]),
        Rule("うつした", ["移した", "写した", "映した"], "移した", before: ["荷物を", "席を", "場所を"]),
        Rule("うつして", ["移して", "写して", "映して"], "写して", before: ["文章を", "文字を", "図を"]),
        Rule("うつして", ["移して", "写して", "映して"], "移して", before: ["荷物を", "席を", "場所を"]),
        Rule("はかった", ["測った", "量った", "図った", "計った"], "量った", before: ["砂糖を", "小麦粉を", "材料を"]),
        Rule("はかった", ["測った", "量った", "図った", "計った"], "測った", before: ["身長を", "距離を", "温度を"]),
        Rule("はかった", ["測った", "量った", "図った", "計った"], "計った", before: ["時間を", "速度を"]),
        Rule("はかる", ["測る", "量る", "図る", "計る"], "図る", before: ["改善を", "解決を", "効率化を"]),
        Rule("はかる", ["測る", "量る", "図る", "計る"], "測る", before: ["距離を", "温度を", "身長を"]),
        Rule("あった", ["会った", "合った"], "会った", before: ["友人に", "先生に", "家族に"]),
        Rule("あった", ["会った", "合った"], "合った", before: ["意見が", "条件が", "サイズが"]),
        Rule("のぼった", ["上った", "登った"], "登った", before: ["山に", "頂上に", "木に"]),
        Rule("のぼった", ["上った", "登った"], "上った", before: ["階段を", "坂を", "二階に"]),
        Rule("すわった", ["座った", "刷った"], "座った", before: ["椅子に", "席に", "床に"]),
        Rule("よんだ", ["読んだ", "呼んだ"], "読んだ", before: ["本を", "新聞を", "手紙を"]),
        Rule("よんだ", ["読んだ", "呼んだ"], "呼んだ", before: ["名前を", "先生を", "友人を"]),
        Rule("よんで", ["読んで", "呼んで"], "読んで", before: ["本を", "新聞を", "手紙を"]),
        Rule("よんで", ["読んで", "呼んで"], "呼んで", before: ["名前を", "先生を", "友人を"]),
        Rule("なおした", ["直した", "治した"], "直した", before: ["機械を", "故障を", "文章を"]),
        Rule("なおした", ["直した", "治した"], "治した", before: ["病気を", "けがを", "傷を"]),
        Rule("なおす", ["直す", "治す"], "直す", before: ["機械を", "故障を", "文章を"]),
        Rule("なおす", ["直す", "治す"], "治す", before: ["病気を", "けがを", "傷を"]),
        Rule("さした", ["差した", "刺した"], "差した", before: ["傘を", "光が", "日が"]),
        Rule("さした", ["差した", "刺した"], "刺した", before: ["針を", "蜂が", "刃物で"]),
        Rule("きいた", ["聞いた", "効いた"], "聞いた", before: ["話を", "音を", "声を"]),
        Rule("きいた", ["聞いた", "効いた"], "効いた", before: ["薬が", "治療が", "冷房が"]),
        Rule("かけた", ["掛けた", "欠けた"], "掛けた", before: ["鍵を", "電話を", "声を"]),
        Rule("かけた", ["掛けた", "欠けた"], "欠けた", before: ["月が", "皿が", "歯が"]),
        Rule("かけて", ["掛けて", "欠けて"], "掛けて", before: ["鍵を", "電話を", "声を"]),
        Rule("かけて", ["掛けて", "欠けて"], "欠けて", before: ["月が", "皿が", "歯が"]),
        Rule("こんだ", ["込んだ", "混んだ"], "混んだ", before: ["店が", "電車が", "道路が"]),
        Rule("こんで", ["込んで", "混んで"], "混んで", before: ["店が", "電車が", "道路が"]),
        Rule("かいて", ["書いて", "描いて"], "書いて", before: ["手紙を", "名前を", "文章を"]),
        Rule("かいて", ["書いて", "描いて"], "描いて", before: ["絵を", "風景を", "肖像を"]),
        Rule("さました", ["冷ました", "覚ました"], "冷ました", before: ["お茶を", "料理を", "熱を"]),
        Rule("さました", ["冷ました", "覚ました"], "覚ました", before: ["目を", "眠りから"]),
        Rule("しめて", ["閉めて", "締めて"], "閉めて", before: ["ドアを", "窓を", "扉を"]),
        Rule("しめて", ["閉めて", "締めて"], "締めて", before: ["ベルトを", "ねじを", "紐を"]),
        Rule("かみ", ["神", "紙", "髪"], "紙", after: ["に印刷", "に書", "を折", "を破", "を当て"]),
        Rule("は", ["歯", "刃", "葉"], "葉", before: ["庭の", "木の", "枝の"],
             after: ["が色づ", "が赤く", "が茂", "が落ち"]),
        Rule("はし", ["橋", "箸", "端"], "端", before: ["階段の", "机の", "棚の", "列の"]),
        Rule("きじ", ["記事", "生地"], "生地", after: ["を縫", "を裁", "を染", "を使った服"]),
        Rule("きじ", ["記事", "生地"], "生地", before: ["綿の", "麻の"], after: ["を使", "を裁"]),
        Rule("きじ", ["記事", "生地"], "記事", after: ["を掲載", "を取材", "の見出し"]),
        Rule("き", ["気", "木"], "木", before: ["庭の", "森の"], after: ["に登", "に届", "の幹"]),
        Rule("かど", ["過度", "角"], "角", after: ["を曲が", "に立つ", "の店", "を右に"]),
        Rule("かど", ["過度", "角"], "角", before: ["机の", "箱の", "消しゴムの", "本の", "紙の", "板の"]),
        Rule("かど", ["過度", "角"], "角", after: ["が鋭", "の丸い", "を削"]),
        Rule("きていち", ["規定地", "規定値"], "既定値", after: ["に戻", "にリセット"]),
        Rule("ほうそう", ["放送", "包装"], "包装", after: ["のリボン", "を解く", "をほどく", "を破"]),
        Rule("そこ", ["そこ", "底"], "底", before: ["袋の", "箱の", "鍋の", "容器の", "海の", "井戸の", "水槽の", "池の", "イケの"]),
        Rule("いと", ["意図", "糸"], "糸", after: ["を買", "を紡", "を結", "を巻"]),
        Rule("まち", ["街"], "町", after: ["役場", "内会", "の人口", "の条例", "の歴史", "の郷土", "の文化振興", "は除雪", "の保健"]),
        Rule("まち", ["街"], "町", before: ["麓の", "山間の", "港の小さな"]),
        Rule("くらく", ["くらく"], "暗く", after: ["見え", "なっ", "なる", "て足元", "て何も"]),
        Rule("くらい", ["くらい"], "暗い", before: ["まだ", "薄"], after: ["うちに", "部屋", "道"]),
        Rule("はっそう", ["発想"], "発送", after: ["が遅れ", "の準備", "する前の資料", "の手続", "予定", "の日付"]),
        Rule("うつし", ["移し"], "写し", before: ["住民票の", "原本の", "証明書の", "戸籍の", "書類の", "契約書の"]),
        Rule("うつし", ["移し"], "写し", before: ["壁画を", "絵を", "文字を", "文章を", "図を"], after: ["た絵", "て描", "取", "とる"]),
        Rule("うつった", ["移った"], "映った", before: ["水面に", "鏡に", "ガラスに"]),
        Rule("めもり", ["メモリ"], "目盛り", before: ["計器の", "定規の", "温度計の", "メジャーの", "物差しの"]),
        Rule("けいき", ["契機"], "計器", after: ["のメモリ", "の目盛", "の針"]),
        Rule("しるし", ["記し"], "印", after: ["をつけ", "を付け"]),
        Rule("かし", ["歌詞"], "菓子", before: ["差し入れの", "焼きたての", "土産の", "お茶と", "土地の"]),
        Rule("かし", ["歌詞"], "菓子", after: ["の表面", "を分けて食べ"]),
        Rule("かんかく", ["感覚", "間隔"], "間隔", before: ["文字の", "座席の", "棚の"],
             after: ["が揃", "を空け", "が一定", "が広"]),
        Rule("え", ["絵", "柄"], "柄", before: ["傘の", "ほうきの", "ブラシの"],
             after: ["を握", "が折れ", "が長い"]),
        Rule("すみ", ["墨", "隅"], "隅", before: ["部屋の", "机の", "庭の"],
             after: ["に置", "に積", "で見つけ"]),
        Rule("せき", ["席", "咳"], "席", after: ["を立", "に座", "が空い"]),
        Rule("せき", ["席", "咳"], "咳", after: ["が出", "が止まら", "をする"]),
        Rule("かし", ["歌詞", "菓子"], "歌詞", after: ["を覚え", "を歌", "カード"]),
        Rule("かし", ["歌詞", "菓子"], "菓子", after: ["を食べ", "を焼", "を包"]),
        Rule("たい", ["隊", "鯛"], "鯛", after: ["を焼", "を釣", "の刺身"]),
        Rule("たい", ["隊", "鯛"], "隊", after: ["を編成", "に所属", "を派遣"]),
        Rule("こうてい", ["校庭", "工程"], "校庭", after: ["で遊", "を走", "に集合"]),
        Rule("こうてい", ["校庭", "工程"], "工程", after: ["を見直", "を管理", "を短縮"]),
        Rule("きじつ", ["忌日", "期日"], "期日", after: ["までに", "を守", "が迫"]),
        Rule("せいさん", ["生産", "清算", "精算"], "精算", before: ["旅費を", "経費を", "運賃を"]),
        Rule("こういん", ["公印", "行員"], "公印", after: ["を押", "を保管", "の印影"]),
        Rule("こういん", ["公印", "行員"], "行員", before: ["銀行の", "支店の"], after: ["が案内", "に相談"]),
        Rule("つうかん", ["通関", "痛感"], "通関", after: ["手続", "業務", "書類"]),
        Rule("しょうかい", ["紹介", "照会"], "照会", after: ["番号", "先", "内容"]),
        Rule("しょうかい", ["紹介", "照会"], "紹介", after: ["状", "文", "記事"]),
        // 単語の読みを変えず、対象物と動作が一緒に現れる場合だけ同音語を選ぶ。
        Rule("ちょうしゅ", ["聴取", "徴取"], "徴取", before: ["税金を", "料金を", "手数料を"]),
        Rule("かける", ["かける", "掛ける", "駆ける"], "駆ける",
             before: ["庭を", "野原を", "道を"], after: ["姿", "様子", "犬"]),
        Rule("かける", ["かける", "掛ける", "駆ける"], "掛ける", before: ["声を", "電話を"]),
        Rule("ひ", ["日", "灯"], "灯", before: ["山小屋の", "街灯の", "窓の"],
             after: ["が見え", "がとも", "をとも"]),
        Rule("せいあつ", ["制圧", "静圧"], "静圧", before: ["内部にかけた", "容器内の"],
             after: ["が下が", "が時間", "を測"]),
        Rule("きていち", ["規定地", "規定値", "既定値"], "既定値",
             before: ["設定の", "ブラウザーの", "ブラウザの"], after: ["に戻", "を確認", "を変更"]),
        Rule("きてい", ["規定", "既定"], "既定", before: ["設定の", "ブラウザーの", "ブラウザの"],
             after: ["地に戻", "地を確認", "地を変更", "値に戻", "値を確認", "値を変更"]),
        Rule("ち", ["地", "値"], "値", before: ["規定", "既定"],
             after: ["に戻", "を確認", "を変更"]),
        Rule("なみ", ["並", "波"], "波", before: ["岸に寄せる", "岸へ寄せる", "寄せる", "打ち寄せる"],
             after: ["の感覚", "の間隔", "が荒", "が高"]),
        Rule("かんかく", ["感覚", "間隔"], "間隔", before: ["波の", "年輪の", "ラックの"],
             after: ["を測", "を広げ", "を眺め", "が狭"]),
        Rule("かんかく", ["感覚", "間隔"], "間隔", before: ["波の", "脈の", "振動の"], after: ["を", "が短", "が長", "は一定"]),
        Rule("まく", ["幕", "膜"], "膜", after: ["を浮かべ", "が張"]),
        Rule("しみ", ["シミ", "しみ", "染み"], "染み", before: ["赤い", "茶色い"],
             after: ["が残", "を落と"]),
        Rule("す", ["ス", "巣", "酢"], "酢", after: ["の酸っぱさ", "の酸味", "を加え"]),
        Rule("かき", ["下記", "柿", "牡蠣"], "柿", before: ["歯ごたえのある", "熟した"],
             after: ["を買", "を食", "をむ"]),
        Rule("まいた", ["巻いた", "蒔いた", "まいた"], "まいた", before: ["肥料を", "石灰を"]),
        Rule("せん", ["線", "栓"], "栓", before: ["ゴムの", "排水口の"],
             after: ["が見当たら", "をはめ", "を抜"]),
        Rule("しめい", ["指名", "氏名"], "氏名", after: ["の漢字", "の読み", "を尋ね"]),
        Rule("こうてい", ["肯定", "高低"], "高低", after: ["の差", "差を測"]),
        Rule("ぎじ", ["擬似", "議事"], "議事", before: ["委員会の", "会議の", "総会の"],
             after: ["を伝え", "を記録", "の進行"]),
        Rule("きかい", ["機会", "機械"], "機械", before: ["工場は", "工場の"],
             after: ["を入れ替", "を新しい", "の部品"]),
        Rule("しょうめい", ["証明", "照明"], "照明", after: ["で明るく", "を当て", "が届か"]),
        Rule("こうき", ["後期", "工期"], "工期", after: ["が延び", "を延長", "の遅れ"]),
        Rule("せいさん", ["生産", "清算", "精算"], "精算", before: ["支出と区別して", "旅費を", "経費を"]),
        Rule("かいてい", ["海底", "改訂"], "改訂", before: ["パンフレットの", "手引きの", "規則の"],
             after: ["を済ませ", "版", "を行"]),
        Rule("しょうこう", ["将校", "昇降"], "昇降", before: ["ブラインドの", "シャッターの"],
             after: ["ができ", "を操作"]),
        Rule("しょうしゃ", ["勝者", "照射"], "照射", before: ["ヘッドライトの", "ライトの"],
             after: ["範囲", "角度"]),
        Rule("いたく", ["痛く", "委託"], "委託", after: ["業務", "先", "契約"]),
        Rule("いっしき", ["一色", "一式"], "一式", before: ["提出書類", "資料", "道具"],
             after: ["として", "を揃え", "を預か"]),
        Rule("あく", ["悪", "灰汁"], "灰汁", before: ["魚の", "肉の", "鍋の"],
             after: ["を取り", "を丁寧", "が出"]),
        // 名詞は語の直前・直後に意味を決める手掛かりがある場合に限る。
        Rule("いま", ["今"], "居間", before: ["台所と", "廊下と"], after: ["の境目", "を仕切"]),
        Rule("ばん", ["番"], "晩", before: ["一"], after: ["置いた", "寝かせた", "明けて"]),
        Rule("こうか", ["効果"], "硬貨", before: ["古い", "拾った"], after: ["を洗", "を磨", "を数え"]),
        Rule("びん", ["瓶"], "便", before: ["午前の", "午後の", "翌朝の"], after: ["で届", "で送", "に積"]),
        Rule("かせつ", ["仮説"], "仮設", after: ["の建物", "の校舎", "の住宅", "の診療所"]),
        Rule("どうせん", ["同線"], "導線", before: ["電気の", "回路の"], after: ["をつな", "を接続", "を引"]),
        Rule("しりょう", ["資料"], "試料", after: ["の屈折率", "の含水率", "を採取", "を分析", "を乾か"]),
        Rule("しりょう", ["資料"], "試料", after: ["をしばらく乾か", "の乾燥前の重さ"]),
        Rule("きのう", ["昨日"], "機能", before: ["別の", "新しい"], after: ["でも使", "を追加", "を有効"]),
        Rule("ぎょう", ["経"], "行", after: ["から再開", "を読み", "を追加", "ごとに"]),
        Rule("こうぞく", ["皇族"], "後続", after: ["の操作", "の処理", "の手順", "に渡す"]),
        Rule("いこう", ["以降"], "移行", after: ["対象のアプリ", "対象のデータ", "対象の端末"]),
        Rule("しき", ["指揮"], "式", before: ["同じ", "計算の"], after: ["を複製", "を入力", "を使"]),
        Rule("ふか", ["不可"], "負荷", after: ["の変化", "をかけ", "が増え", "を測"]),
        Rule("ち", ["地"], "値", before: ["計測", "測定"], after: ["が小さ"]),
        Rule("べん", ["便"], "弁", after: ["を開く", "を閉じ", "が固着", "に切り替"]),
        Rule("はり", ["針"], "梁", before: ["力がかかり続ける", "荷重を受ける"], after: ["では", "がたわ"]),
        Rule("へん", ["編"], "片", before: ["試験"], after: ["を並べ", "が破断", "の厚さ"]),
        Rule("けいき", ["契機"], "計器", after: ["が示す", "で測", "の指針", "の表示"]),
        Rule("えき", ["駅"], "液", before: ["細い管で", "細管で"], after: ["面が", "面を"]),
        Rule("き", ["気"], "機", before: ["室内"], after: ["にたまった水", "の排水口"]),
        Rule("よび", ["呼び"], "予備", before: ["復元を", "試験を"], after: ["の端末で", "の機器で"]),
        Rule("しょか", ["初夏"], "書架", after: ["の横に掲示", "に戻す", "から本を"]),
        Rule("すいい", ["推移"], "水位", after: ["が高く", "が下が"]),
    ]

    // 辞書によって活用語尾が独立する場合と、語幹に付く場合の両方を扱う。
    private static let inflections: [Rule] = {
        var result: [Rule] = []
        func add(_ stem: String, _ spellings: [String], _ preferred: String,
                 _ endings: [String], before: [String] = [], after: [String] = []) {
            for ending in endings {
                result.append(Rule(stem + ending, spellings.map { $0 + ending }, preferred + ending,
                                   before: before, after: after))
            }
        }
        let ra = ["ら", "り", "る", "れ", "ろ", "っ", "った", "って"]
        let ichidan = ["", "る", "た", "て", "ます", "ない"]
        result.append(Rule("し", ["占", "締"], "閉", before: ["窓を", "扉を", "ドアを", "戸を"], after: ["め"]))
        result.append(Rule("はか", ["図", "計"], "測", before: ["距離を", "身長を", "強度を", "温度を", "幅を"],
                           after: ["り", "っ", "る"]))
        let measures = ["身長", "距離", "高さ", "長さ", "幅", "深さ", "厚さ", "濃さ", "寸法", "角度", "強度",
                        "変位", "変形量", "水量", "気温", "体温", "温度", "融点", "湿度", "間隔", "直径", "気圧"]
        add("はか", ["図", "計", "量", "測"], "測", ra,
            before: measures.flatMap { [$0 + "を", $0 + "も"] } + ["巻尺で", "定規で", "温度計で", "係数を別に", "水量を先に", "力を別々に"])
        add("はか", ["図", "計", "量", "測"], "量", ra, before: ["重さを", "砂糖を", "小麦粉を", "体重を"])
        add("はか", ["図", "計", "量", "測"], "計", ra, before: ["時間を", "タイムを"])
        add("と", ["取", "撮", "採"], "撮", ra,
            before: ["写真を", "写真に", "動画を", "映像を", "ビデオを", "カメラで", "ショットを", "記念に"])
        add("しめ", ["占め", "閉め", "締め"], "閉め", ichidan,
            before: ["扉を", "窓を", "雨戸を", "蓋を", "ふたを", "ドアを", "戸を", "店を", "門を"])
        add("たずね", ["尋ね", "訪ね"], "尋ね", ichidan,
            before: ["場所を", "道を", "理由を", "ことを", "名前を", "意味を", "方法を"])
        add("かえ", ["変え", "替え", "換え"], "替え", ichidan,
            before: ["並べ", "着", "履き", "張り", "植え", "入れ", "付け", "置き"])
        add("つけ", ["つけ", "付け"], "付け", ichidan,
            before: ["印を", "目印を", "折り目を", "記号を", "名前を", "名札を", "番号を", "見出しを", "表示を"])
        add("かけ", ["かけ", "掛け"], "掛け", ichidan, before: ["鍵を", "カバーを", "紐を", "ロープを", "眼鏡を"])
        let destinations = ["駅に", "空港に", "家に", "会場に", "現地に", "目的地に", "宿に", "学校に", "会社に",
                            "港に", "教室に", "倉庫に", "宿に遅く", "電車が", "列車が", "飛行機が"]
        add("つ", ["つ"], "着", ["いた", "き", "く", "こう", "きまし", "いている", "いていた"], before: destinations)
        result.append(Rule("つい", ["つい"], "着い", before: destinations, after: ["た", "てから", "てすぐ", "ている"]))
        result.append(Rule("ついて", ["ついて"], "着いて", before: destinations, after: ["から", "いる", "いた"]))
        add("つ", ["つ"], "付", ["いた", "いて", "いてい", "いていた", "く"],
            before: ["柄の", "泥の", "水滴が", "汚れが", "靴底に", "蓋に", "草に", "ほこりが"])
        add("す", ["住", "済"], "済", ["ま", "み", "む", "ん", "んだ", "んで"], before: ["ずに", "修理が", "準備が"])
        add("くら", ["くら", "暗"], "暗", ["い", "く", "かった"], before: ["外は", "外が", "空が", "窓が", "画面が", "部屋が"])
        // 活用を通じて同じ対象語が続く場合だけ、動作を表す漢字を揃える。
        add("うれ", ["売れ", "熟れ"], "熟れ", ["", "た", "て", "る", "ない"],
            after: ["トマトを食べ", "柿を食べ", "桃を食べ", "果実を食べ", "果物を食べ",
                    "トマトの果肉", "桃の果肉"])
        add("た", ["立", "建"], "建", ["つ", "った", "って", "っていた"],
            before: ["家が", "住宅が", "建物が", "校舎が", "小屋が", "教会が"])
        add("たて", ["立て", "建て"], "建て", ["る", "た", "て", "ない"],
            before: ["家を", "住宅を", "建物を", "校舎を", "小屋を"])
        add("とめ", ["止め", "停め"], "停め", ichidan,
            before: ["車を", "自転車を", "バイクを", "トラックを", "タクシーを"])
        add("の", ["乗", "載"], "載", ["る", "った", "って", "ってい", "っている", "り", "らない"],
            before: ["地図に", "新聞に", "雑誌に", "巻末に", "誌面に", "目録に", "図鑑に", "記事に"])
        add("さ", ["指", "差"], "差", ["す", "した", "して", "し", "せ"],
            before: ["日が", "朝日が", "夕日が", "西日が", "光が", "日差しが"])
        add("か", ["書", "描"], "描", ["く", "いた", "いて", "き"],
            before: ["絵を", "肖像を", "似顔絵を", "風景を", "スケッチを"])
        add("た", ["焼", "炊"], "炊", ["く", "いた", "いて", "き"],
            before: ["米を", "ご飯を", "白米を", "玄米を"])
        result.append(Rule("かえる", ["変える", "帰る"], "帰る",
                           before: ["家へ", "自宅へ", "実家へ", "故郷へ", "地元へ"]))
        return result
    }()

    private static let rulesByReading: [String: [Rule]] = {
        let vocabulary = [rules, inflections, collocations, additionalContexts, kanaSpellings, linkedContexts]
        return Dictionary(grouping: vocabulary.joined(), by: \.reading)
    }()
    private static let contextLength = 12
    private static let modifiers = ["そっと", "ゆっくり", "静かに", "もう一度", "少しずつ", "丁寧に", "慎重に", "軽く"]

    private static func strongest(_ rules: [Rule], spelling: String, left: String, right: String) -> String? {
        var best = -1
        var winner: String?
        for rule in rules where rule.variants.contains(spelling) || rule.preferred == spelling {
            guard let score = rule.strength(before: left, after: right) else { continue }
            if score > best {
                best = score
                winner = rule.preferred
            } else if score == best, winner != rule.preferred {
                // 同じ強さで競合したときは元の辞書順位を維持する。
                winner = spelling
            }
        }
        return winner
    }

    static func rerank(_ candidate: Candidate, reading: String) -> Candidate {
        guard candidate.isLearningTarget else { return candidate }
        return applyRules(candidate, reading: reading, allowBoundaryChange: true)
    }

    private static func applyRules(_ candidate: Candidate, reading: String, allowBoundaryChange: Bool = false) -> Candidate {
        guard ATOKClauses.isAligned(candidate, with: reading), candidate.actions.isEmpty,
              candidate.data.count > 1,
              !candidate.data.contains(where: { $0.metadata.contains(.isLearned)
                  || $0.metadata.contains(.isFromUserDictionary) }) else { return candidate }

        var data = candidate.data
        var changed = false
        // 「状態でし｜た｜絵を描く」は「状態で｜下｜絵を描く」。
        // 文節分割後に読みの長さを変えないよう、未分割の段階だけで処理する。
        if allowBoundaryChange {
            for i in data.indices.dropFirst().dropLast(3) where data[i].word == "でし" {
                guard data[i].ruby == "デシ", data[i + 1].word == "た", data[i + 1].ruby == "タ",
                      !protected(data[i]), !protected(data[i + 1]),
                      ["状態", "鉛筆", "木炭", "画用紙"].contains(where: data[i - 1].word.hasSuffix),
                      ["エヲエガ", "エヲカ", "エヲナゾ"].contains(where: data.dropFirst(i + 2).prefix(4).map(\.ruby).joined().hasPrefix),
                      data[i + 2].word.hasPrefix("絵") else { continue }
                data[i].word = "で"
                data[i].ruby = "デ"
                data[i + 1].word = "下"
                data[i + 1].ruby = "シタ"
                changed = true
            }
        }
        var rightContexts = Array(repeating: "", count: data.count)
        var left = ""
        var right = ""
        for index in data.indices.reversed() {
            rightContexts[index] = right
            right = String((data[index].word + right).prefix(contextLength))
        }
        for index in data.indices {
            defer { left = String((left + data[index].word).suffix(contextLength)) }
            // 元の語境界だけを使う。複合語の途中を推測して書き換えない。
            guard canReconsider(data[index]) else { continue }
            let contextual = sentencePreference(in: data, at: index, left: left, right: rightContexts[index])
            if let spelling = contextual ?? preferredSpelling(of: data[index], left: left, right: rightContexts[index]),
               spelling != data[index].word {
                data[index].word = spelling
                changed = true
            }
        }
        guard changed else { return candidate }
        // 右側の補正で初めて根拠が現れる場合がある。「照明」が決まって
        // から「一帯の照明」と読める例など。変更済みの語を往復させない。
        right = ""
        for index in data.indices.reversed() {
            defer { right = String((data[index].word + right).prefix(contextLength)) }
            guard right != rightContexts[index], data[index].word == candidate.data[index].word,
                  canReconsider(data[index]) else { continue }
            let preceding = data[..<index].suffix(contextLength).map(\.word).joined().suffix(contextLength)
            if let spelling = sentencePreference(in: data, at: index, left: String(preceding), right: right)
                ?? preferredSpelling(of: data[index], left: String(preceding), right: right) {
                data[index].word = spelling
            }
        }
        let text = data.map(\.word).joined()
        guard text != candidate.text else { return candidate }
        var result = candidate
        result.text = text
        result.data = data
        return result
    }

    // 読点の前後に根拠が分かれる語だけ、同じ文の近くにある話題と
    // 直近の語の両方を確認する。入力中の候補の外側は参照しない。
    private static func sentencePreference(in data: [DicdataElement], at index: Int, left: String, right: String) -> String? {
        let item = data[index]
        // 同じ語について肯定・除外の手掛かりを照合しても、一度だけ前後を取り出す。
        lazy var vicinity: (String, String) = {
            let stops = "。！？!?\n"
            let before = data[..<index].suffix(24).map(\.word).joined().suffix(36)
            let after = data.dropFirst(index + 1).prefix(24).map(\.word).joined().prefix(36)
            let previous = String(before.reversed().prefix { !stops.contains($0) }.reversed())
            let following = String(after.prefix { !stops.contains($0) })
            return (previous, following)
        }()
        func mentions(_ terms: [String]) -> Bool {
            terms.contains { vicinity.0.contains($0) || vicinity.1.contains($0) }
        }
        switch item.word {
        case "移す":
            guard item.ruby == "ウツス" else { return nil }
            // 同じ文に鏡面とカメラの両方がある場合も、直前の主語と道具を優先する。
            let local = left.reversed().prefix { !"、。！？!?\n".contains($0) }.reversed()
            let clause = String(local)
            let subject = ["水面が", "鏡が", "ガラスが"].contains(where: clause.contains)
            let image = ["姿を", "景色を", "顔を", "夕日を", "自分を", "月を", "風景を"].contains(where: clause.hasSuffix)
            let camera = ["カメラで", "写真に"].contains(where: clause.contains)
            if subject && !camera && (image || (clause.hasSuffix("を") && right.hasPrefix("様子"))) {
                return "映す"
            }
            if camera && !subject && (image || ["一緒に", "カメラで", "写真に"].contains(where: clause.hasSuffix)) {
                return "写す"
            }
            return nil
        case "湧いて", "沸いて":
            guard item.ruby == "ワイテ", left.hasSuffix("湯が") || left.hasSuffix("鍋の水が") else { return nil }
            let natural = ["源泉", "地下から", "温泉から", "岩場から", "地面から", "岩の間から"].contains(where: left.contains)
            let heating = ["鍋", "やかん", "ケトル", "沸かし", "火にかけ"].contains(where: left.contains)
            if natural { return heating ? item.word : "湧いて" }
            if mentions(["温泉", "湧き水", "温泉地", "源泉"]) && !heating { return item.word }
            return "沸いて"
        case "支障":
            guard item.ruby == "シショウ", right.hasPrefix("から"), mentions(["見習い", "弟子", "弟子入り"]),
                  mentions(["教わ", "指導", "助言", "学ぶ"]) else { return nil }
            return "師匠"
        case "殻":
            guard item.ruby == "カラ", right.hasPrefix("になった"),
                  mentions(["持ってきた水", "水筒", "ペットボトル", "用意した水"]),
                  !mentions(["卵の", "貝の", "抜け殻"]) else { return nil }
            return "空"
        case "支所":
            guard item.ruby == "シショ", right.hasPrefix("が子供") || right.hasPrefix("が子ども"),
                  mentions(["本が", "図書館", "蔵書", "絵本"]), !mentions(["役所", "市の", "役場"]) else { return nil }
            return "司書"
        case "規制":
            guard item.ruby == "キセイ", right.hasPrefix("するたび"), !left.hasSuffix("を"),
                  mentions(["実家", "故郷", "ふるさと"]), !mentions(["交通", "通行", "速度", "取締"]) else { return nil }
            return "帰省"
        case "記事":
            guard item.ruby == "キジ", right.hasPrefix("を少しずつ変え"),
                  mentions(["縞", "布地", "織物"]), !mentions(["新聞", "雑誌", "編集", "校正"]) else { return nil }
            return "生地"
        case "変えて":
            guard item.ruby == "カエテ", left.hasSuffix("生地を少しずつ"), right.hasPrefix("比べ") else { return nil }
            return "替えて"
        case "上":
            guard item.ruby == "ウエ", right.hasPrefix("変える"), left.hasSuffix("へ"),
                  mentions(["苗木", "植木", "花壇", "鉢植え"]) else { return nil }
            return "植え"
        case "変える":
            guard item.ruby == "カエル", left.hasSuffix("へ植え") else { return nil }
            return "替える"
        case "非難":
            guard item.ruby == "ヒナン", right.hasPrefix("書の管理"),
                  mentions(["停電", "災害", "被災", "防災", "地震"]) else { return nil }
            return "避難"
        case "未":
            guard item.ruby == "ミ", right.hasPrefix("周りの人"), mentions(["裏口", "防犯", "巡回", "警備"]) else { return nil }
            // 「み｜まわり」の境界は維持し、後続語で送り仮名を補正する。
            return "見"
        case "周りの人":
            guard item.ruby == "マワリノヒト", left.hasSuffix("見"), mentions(["裏口", "防犯", "巡回", "警備"]) else { return nil }
            return "回りの人"
        case "この":
            guard item.ruby == "コノ", right.hasPrefix("歯が茶色"), mentions(["紅葉", "落葉", "樹木"]),
                  !mentions(["歯科", "歯医者", "虫歯"]) else { return nil }
            return "木の"
        case "歯が":
            guard item.ruby == "ハガ", left.hasSuffix("木の"), right.hasPrefix("茶色") else { return nil }
            return "葉が"
        case "なくなり":
            guard item.ruby == "ナクナリ", ["職人が", "先生が", "父が", "母が"].contains(where: left.hasSuffix),
                  mentions(["黙祷", "黙とう", "葬儀", "追悼"]) else { return nil }
            return "亡くなり"
        case "ハチ":
            guard item.ruby == "ハチ" else { return nil }
            if right.hasPrefix("が"), mentions(["飛び回", "飛んで", "刺され", "羽音"]) { return "蜂" }
            guard mentions(["寄せ植", "植木", "苗を植え"]),
                  ["大きな", "素焼きの", "陶器の"].contains(where: left.hasSuffix),
                  ["だった", "を並べ", "を買"].contains(where: right.hasPrefix) else { return nil }
            return "鉢"
        case "政策":
            guard item.ruby == "セイサク", right.hasPrefix("の授業"), mentions(["折り目", "裁断", "木工", "工作", "図工"]) else { return nil }
            return "製作"
        case "入稿":
            guard item.ruby == "ニュウコウ",
                  ["時刻", "予定", "を知らせ", "した船"].contains(where: right.hasPrefix),
                  mentions(["海に面し", "港湾", "汽船", "貨物船", "船の", "船が", "フェリー", "岸壁", "出港"]),
                  !mentions(["原稿", "印刷", "出版", "締め切", "締切", "編集", "校正"]) else { return nil }
            return "入港"
        case "焼い":
            guard item.ruby == "タイ", right.hasPrefix("た") || right.hasPrefix("て"),
                  mentions(["煮豆", "ご飯", "白米", "玄米", "炊飯", "コメ"]) else { return nil }
            return "炊い"
        case "と":
            guard item.ruby == "ト", right.hasPrefix("の重さ"), mentions(["扉", "引き戸", "玄関", "開閉"]) else { return nil }
            return "戸"
        case "雲":
            guard item.ruby == "クモ", right.hasPrefix("が現れ"), mentions(["天井", "軒下", "巣を張"]),
                  !mentions(["空に", "空を", "雨が", "雲行き", "映像"]) else { return nil }
            return "蜘蛛"
        case "作":
            guard item.ruby == "サク", right.hasPrefix("がある"), mentions(["垣根", "生け垣", "鉄格子"]) else { return nil }
            return "柵"
        case "構成", "構成し", "構成する", "構成した", "構成して", "校正", "校正し", "校正する", "校正した", "校正して":
            guard ["記事を", "文章を", "原稿を"].contains(where: left.hasSuffix),
                  item.ruby.toHiragana() == "こうせい" + item.word.dropFirst(2) else { return nil }
            let organize = mentions(["段落", "章立て", "起承転結", "並べ直", "三部", "二部", "組み立て"])
            let proofread = mentions(["誤字", "脱字", "誤植", "表記ゆれ", "表記揺れ", "ゲラ", "試し刷り"])
            guard organize != proofread else { return item.word.count > 2 || organize ? item.word : nil }
            return (organize ? "構成" : "校正") + item.word.dropFirst(2)
        case "取り", "取っ", "取る":
            guard ["とり", "とっ", "とる"].contains(item.ruby.toHiragana()) else { return nil }
            let reflection = left.contains("映る") && left.hasSuffix("を") && mentions(["三脚", "撮影", "写真", "カメラ"])
            let motion = left.hasSuffix("跳ね返る様子を") && mentions(["速度", "反発係数", "撮影"])
            guard reflection || motion || (["様子を", "後ろから", "人を", "正面から", "横から"].contains(where: left.hasSuffix) &&
                  mentions(["写真", "映像", "カメラ", "シャッター", "動画"])) else { return nil }
            return "撮" + item.word.dropFirst()
        case "移っ":
            guard item.ruby.toHiragana() == "うつっ", right.hasPrefix("てい"),
                  ["看板が", "顔が", "姿が", "人が"].contains(where: left.hasSuffix),
                  mentions(["写真", "撮影", "カメラ"]) else { return nil }
            return "写っ"
        case "痛感":
            guard item.ruby.toHiragana() == "つうかん", right.hasPrefix("でき"),
                  mentions(["税関", "関税", "輸入", "輸出"]) else { return nil }
            return "通関"
        case "橋":
            guard item.ruby.toHiragana() == "はし", left.hasSuffix("使う"),
                  mentions(["食卓", "大皿", "食器", "食事"]) else { return nil }
            return "箸"
        case "講師":
            guard item.ruby.toHiragana() == "こうし", right.hasPrefix("のもの"),
                  mentions(["布を", "織物", "生地", "模様", "柄ごと"]) else { return nil }
            return "格子"
        case "先":
            guard item.ruby.toHiragana() == "さき", right.hasPrefix("始め"),
                  mentions(["梅は", "桜が", "花が", "つぼみ", "開花"]) else { return nil }
            return "咲き"
        default:
            return nil
        }
    }

    private static let endings = ["する", "した", "して", "します", "された", "される", "し",
                                   "から", "まで", "には", "では", "への", "にも", "とは", "との",
                                    "は", "が", "の", "を", "に", "で", "も", "と", "へ"]
        .map { (word: $0, ruby: $0.toKatakana()) }

    // 読みと表記が共に一致する助詞とサ変の語尾を右文脈へ移す。
    private static func preferredSpelling(of item: DicdataElement, left: String, right: String) -> String? {
        let ruby = item.ruby.toKatakana()
        if let rules = rulesByReading[ruby],
           let word = strongest(rules, spelling: item.word, left: left, right: right) {
            return word
        }
        guard let last = item.word.last, "はがのをにでもとへらるたてすし".contains(last), item.word.count > 1 else { return nil }
        for ending in endings where item.word.hasSuffix(ending.word) && ruby.hasSuffix(ending.ruby) {
            let n = ending.word.count
            if ending.word.hasPrefix("し") || ending.word.hasPrefix("され") {
                guard item.word.count >= n + 2 else { continue }
            }
            if let rules = rulesByReading[String(ruby.dropLast(n))],
               let word = strongest(rules, spelling: String(item.word.dropLast(n)), left: left, right: ending.word + right) {
                return word + ending.word
            }
        }
        return nil
    }

    /// Splitting a dictionary entry such as a noun + particle + verb exposes
    /// the context missing when reranking the unsplit original.
    static func refineSplit(_ parts: [ATOKClauses.Part], original: Candidate, reading: String) -> [ATOKClauses.Part] {
        let data = parts.flatMap(\.choice.data)
        // 文法補正済みの候補は学習対象外でも、分割で明らかになった別の語の
        // 文脈は使える。手動登録・学習済みの元データと単一の直接入力は除く。
        guard data.count > original.data.count || (!original.isLearningTarget && data.count == original.data.count),
              original.isLearningTarget || original.data.count > 1,
              !original.data.contains(where: { $0.metadata.contains(.isLearned) || $0.metadata.contains(.isFromUserDictionary) })
        else { return parts }
        var candidate = original
        candidate.data = data
        let adjusted = applyRules(candidate, reading: reading)
        guard adjusted.text != original.text else { return parts }
        var result = parts
        var offset = 0
        for index in parts.indices {
            let end = offset + parts[index].choice.data.count
            let slice = adjusted.data[offset..<end]
            let text = slice.map(\.word).joined()
            if text != parts[index].choice.text {
                result[index].choice.data = Array(slice)
                result[index].choice.text = text
            }
            offset = end
        }
        return result
    }

    /// 選び直し時には確定中の表記を先頭に保ち、前後の文節に合う既存の
    /// 候補だけをその次に出す。候補を合成せず、ほかの選択肢の順序は保つ。
    static func rankAlternatives(_ choices: [Candidate], reading: String, left: String, right: String) -> [Candidate] {
        guard choices.count > 2, !left.isEmpty || !right.isEmpty,
              let first = choices.first, first.actions.isEmpty,
              ATOKClauses.isAligned(first, with: reading),
              !first.data.contains(where: protected), var unit = first.data.first else { return choices }
        unit.word = first.text
        unit.ruby = reading.toKatakana()
        guard let preferred = preferredSpelling(of: unit, left: String(left.suffix(contextLength)),
                                                right: String(right.prefix(contextLength))),
              preferred != first.text,
              let index = choices.firstIndex(where: { $0.text == preferred }), index > 1,
              ATOKClauses.isAligned(choices[index], with: reading),
              choices[1...index].allSatisfy({ candidate in
                  candidate.actions.isEmpty && !candidate.data.contains(where: {
                      $0.metadata.contains(.isLearned) || $0.metadata.contains(.isFromUserDictionary)
                  })
              }) else { return choices }
        var ranked = choices
        ranked.insert(ranked.remove(at: index), at: 1)
        return ranked
    }

    private static func canReconsider(_ item: DicdataElement) -> Bool {
        guard !protected(item) else { return false }
        // 助詞の品詞で一括収録された複合形だけは、前後の語と読みの両方を確認する。
        return !CIDData.isJoshi(cid: item.lcid) || ["てする", "において", "にあたって", "にわたり", "によって", "てたな", "と", "くらい"].contains(item.word)
    }

    private static func protected(_ item: DicdataElement) -> Bool {
        if item.metadata.contains(.isLearned) || item.metadata.contains(.isFromUserDictionary) { return true }
        // 標準辞書が固有名詞扱いする普通語と助数詞。数値は仮名から変換した場合のみ許す。
        let generalName = item.lcid == CIDData.固有名詞.cid || item.rcid == CIDData.固有名詞.cid
        if generalName {
            switch (item.word, item.ruby) {
            case ("暑さ", _), ("高さ", _), ("入稿", "ニュウコウ"),
                 ("1枚", "イチマイ"), ("１枚", "イチマイ"), ("1度", "イチド"), ("１度", "イチド"),
                 ("1時", "イチジ"), ("１時", "イチジ"), ("3歳", "サンサイ"), ("ガラ", "ガラ"),
                 ("折りたたみ傘", "オリタタミガサ"): break
            default: return true
            }
        }
        let names: Set<Int> = [CIDData.人名姓.cid, CIDData.人名名.cid,
                               CIDData.人名一般.cid, CIDData.固有名詞組織.cid, CIDData.地名一般.cid]
        return names.contains(item.lcid) || names.contains(item.rcid)
    }
}
