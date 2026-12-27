# Mac版ATOKとazooKeyの入力操作の比較

対象は横書き、ローマ字入力、ATOK風、ライブ変換オフ。公式の[注目文節の移動](https://www.atok.com/other/support/howtouse/mac/tr/pgs/tr_tr_bunsetu_change.htm)、[文節区切りの修正](https://www.atok.com/other/support/howtouse/mac/cr/pgs/cr_tr_bunsetu.htm)、[推測変換](https://www.atok.com/other/support/howtouse/mac/ip/pgs/ip_conv_auto_tr.htm)、[キー一覧](https://www.atok.com/other/support/howtouse/mac/ap/pgs/ap_key.htm)、[一時英語入力](https://atok.com/other/support/howtouse/mac/ev/pgs/ev_modechg_shift.htm)、[英字の大小変換](https://www.atok.com/other/support/howtouse/mac/ip/pgs/ip_alpha_bigsmall.htm)、[コメント位置](https://atok.com/other/support/howtouse/mac/ev/pgs/ev_coment_hyoji.htm)を基準に、入力状態ごとに比較した。

## 今回の改善と確認手順

| 場面 | 以前の挙動 | 改善後に確認する操作 |
| --- | --- | --- |
| 読みの修正 | 左右キーで変換が始まる | 「あいえお」で左を2回、u と打って「あいうえお」。変換し、取消後も「う」の直後に戻る |
| 前後の削除 | 文中でも末尾を削除 | 読みの途中で Delete は左、Control＋G は右を削除。先頭の Delete と末尾の前方削除は何も消さない |
| 読みの先頭と末尾 | 修飾付き矢印が効かない | Control または Option と左右キーで移動。変換中の左右キーは文節の伸縮 |
| 文節の移動 | Shift＋左右でも先頭の区切りを変えていた | 「ことしはじめてのこうかいはせいこうだった」を変換し、Shift＋→で「公開は」に移動。「航海は」に切り替え、前後に移っても表記が残ることを確認 |
| 文頭・文末 | 変換中は移動できなかった | Control または Option と左右で先頭・末尾の文節に移動。端でさらに進めても反対側に回らない |
| 全文確定 | 一覧でReturnを押すと一部だけ確定 | 文中の候補一覧を開いた状態で Return、テンキーEnter、Control＋M のいずれかを押し、全文が一度で確定して改行が入らないことを確認 |
| 部分確定 | 候補一覧の下矢印で次の候補へ移動 | 通常変換中は一覧でも ↓ または Control＋N で先頭から注目文節までを確定。変換器が区切りを返さない場合は表示候補が対象 |
| 候補の移動 | 修飾付き上下キーが効かない | Control または Option と上下キーで候補を移動。通常変換は Space で次へ、↑ で前へ |
| 省入力 | 開発用の予測機能がオフだとTabが効かない | 「とうき」などの入力中、Tabで省入力候補を選ぶ。Tab・↓・Spaceで次へ、Shift＋Tab・↑で前へ。Returnで確定し、Esc・Deleteで読みを復元。先頭候補はShift＋Returnで直接確定。Control＋Returnは入力先でメニューが開くことがある |
| 学習しない確定 | Option＋Return が無効 | 表示中の文字列を確定し、辞書の学習処理を呼ばない |
| 辞書の情報 | ヒントが保存されても変換中に見えない | 読みと単語が一致した候補に注釈。サイドペインには `details` のMarkdownだけを表示。Control＋W／End で開閉し、Shift を加えると閉じる |
| 辞書の編集 | 基本設定の中から開く | 入力メニューまたは未入力時の Control＋Shift＋E から編集画面を開く |

## まだ差がある操作

| 優先 | 場面 | ATOKの操作と現在の差 |
| --- | --- | --- |
| 高 | 文節境界 | 変換器の品詞と読みに基づくためATOKと区切りが異なることがある。学習で一語になった長い語は同じ読みの別候補と照合する。照合できない場合や、読み補正やテンプレートで元の入力と対応しない場合は自動分割しない |
| 中 | 区切りの修正 | 左右キーで直後の文節と合わせて再変換する。ATOKのような区切り変更時の一時的な読み表示やマウスでの境界指定は未対応 |
| 中 | 縦書き | 横書きと同じキーを使用する。ATOKの縦書き時の上下・左右の入れ替えは未対応 |
| 高 | 確定の取り消し・再変換 | Control＋Delete は現状、候補の学習解除。ATOK の確定取消と競合する。Control＋Shift＋Y の再変換も未対応 |
| 中 | 部分確定の粒度 | Shift＋↓ の1音確定と Page Up の先頭1文字確定は未対応。候補表示中はページ移動を優先 |
| 中 | 英字入力 | Shift 再打は単独押しで復帰。大文字の連続入力を許容。英単語の推測候補は大小変換とは別途必要 |
| 中 | 単語登録 | Control＋Shift＋E は編集画面への移動。選択文字列と読みを埋めた登録画面にはならない |
| 中 | 情報表示 | 注釈は候補の横、詳細はサイドペインに表示。本文中の表示位置指定、外部辞典の参照、置換候補は未対応 |
| 低 | その他の後変換 | F11 の英字・カナ置換、Option＋Tab の順次後変換は未対応 |
