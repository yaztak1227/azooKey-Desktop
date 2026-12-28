# 日本人名辞典の生成と検証

原本は `Core/Sources/Core/JapaneseNames/` の姓と名の2冊です。姓11,200件のうち202件は姓と名のどちらにも使えます。名16,271件と合わせて27,471件です。既存の標準辞書と利用者の登録・学習データはそのまま使います。

## 原本の再生成

通常のアプリのビルドではリポジトリに収録した2冊を使います。原本を作り直すときだけ、Python 3.11以降と SudachiPy 0.7.0 が必要です。SudachiDict Full 20261015 の `system.dic` と [IPADIC の Noun.name.csv](https://github.com/taku910/mecab/blob/master/mecab-ipadic/Noun.name.csv)（EUC-JP）を指定します。両入力のハッシュは生成スクリプトに固定しています。

```sh
python3 Core/Tools/generate_name_sources.py \
  --sudachi-dic "${SUDACHI_FULL_DIC:?}" \
  --ipadic-names "${IPADIC_NAME_CSV:?}" \
  --output-dir "${OUTPUT_DIRECTORY:?}"
```

入力するのは上記2辞書だけです。人名のうち独立した姓・名の語に限定し、両辞書の読み・表記・分類が一致する組を採用します。代表的な異体字などは、生成スクリプトの指定表にあり、かつ SudachiDict に同じ品詞で存在するものを加えます。人名一般の項目は取り込みません。

## 収録範囲

各行は読み、表記、品詞「人名」、分類（姓・名・姓と名の兼用）の4列に限ります。姓と名を組にしたデータや、特定人物のプロフィール、所属、経歴、人物別の注釈やリンクは収録しません。出典には資料名と利用条件を記録し、ライセンスで必要な表示を保持します。ことのは帳からの一括書き出しをそのまま原本に使用しないでください。

原本2冊と「出典.md」「同梱時の変更.md」は、レビューした内容と一致するかビルド時に検査します。更新する際は差分を確認し、UTF-8・LFで保存した変更対象に `shasum -a 256` を実行します。`Core/Tools/build_standard_names.py` の対応する `NAME_SHA256` または `REVIEWED_DOCUMENT_SHA256` を更新し、下記の検証を実行してください。許可リストにないファイルやシンボリックリンクは同梱できません。

## 生成

通常のXcodeビルドとSwiftPMビルドで `StandardDictionaryPlugin` がシステムのPython 3を使って `Core/Tools/build_standard_names.py` を実行します。入力は `Core/Package.swift` に固定した変換器の標準辞書と上記2冊です。依存先は読み取り専用で扱い、プラグインの作業領域で生成した `StandardDictionary` をCoreのリソースに含めます。ことのは帳の接続やユーザー辞書は不要です。

変換器の既存レコードを残し、同じ読み・表記で不足する品詞だけを追加します。追加分のスコアは姓が−12、名が−13です。変換器が返す上位候補から漏れた表記は、明示的な変換時に限り、読みが一致するものを候補末尾に補います。既存の候補順は保持します。生成時の全件照合では異体字をUTF-8のバイト列で区別し、候補表示ではSwiftの文字列比較で重複を除きます。

## 検証

生成時に元の辞書の保持と全件の読み・表記・品詞を検査します。ビルド済みの辞書を再検査する場合は、環境変数 `AZOOKEY_VERIFY_STANDARD_DICTIONARY` にCoreリソース内の `StandardDictionary` の絶対パスを設定して、リポジトリのルートから次を実行します。

```sh
/usr/bin/python3 -I -B Core/Tools/build_standard_names.py --verify \
  Core/Sources/Core/JapaneseNames "${AZOOKEY_VERIFY_STANDARD_DICTIONARY:?}"
Tools/test-isolated.sh core
Tools/test-isolated.sh app
```

Coreテストでは通常変換とATOK風の変換、姓と名を続けた入力、ユーザー辞書の差し替え・取り消しを確認します。再同期後の追加検証だけは、書き出したユーザー辞書のコピーを `AZOOKEY_VERIFY_USER_SNAPSHOT` で指定できます。コピーはリポジトリ外で管理してください。
