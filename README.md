# azooKey on macOS

[azooKey](https://github.com/ensan-hcl/azooKey)のmacOS版です。高精度なニューラルかな漢字変換エンジン「Zenzai」を導入した、オープンソースの日本語入力システムです。

**現在アルファ版のため、動作は一切保証できません**。

## 動作環境

macOS 15で動作確認しています。macOS 14およびmacOS 26でも利用できますが、動作は検証していません。

## リリース版インストール

[Releases](https://github.com/ensan-hcl/azooKey-Desktop/releases)から`.pkg`ファイルをダウンロードして、インストールしてください。

その後、以下の手順で利用できます。

- macOSからログアウトし、再ログイン
- 「設定」>「キーボード」>「入力ソース」を編集>「+」ボタン>「日本語」>azooKeyを追加>完了
- メニューバーアイコンからazooKeyを選択

### Install with Homebrew
または、Homebrewを用いてインストールすることもできます。

```bash
brew install azooKey
```
この場合も上記のログアウト・再ログイン後の設定は必要です。
アップグレードは以下のコマンドで実行できますが、再起動が必要になることがあります。

```bash
brew upgrade azooKey
```

## コミュニティ

azooKey on macOSの開発に参加したい方、使い方に質問がある方、要望や不具合報告がある方は、ぜひ[azooKeyのDiscordサーバ](https://discord.gg/dY9gHuyZN5)にご参加ください。


### azooKey on macOSを支援する

GitHub Sponsorsをご利用ください。


## 機能

* ニューラルかな漢字変換システム「Zenzai」による高精度な変換
  * プロフィールプロンプト機能
  * 履歴学習機能
  * ユーザ辞書機能
  * 個人最適化システム「[Tuner](https://github.com/azooKey/Tuner)」との連携機能
* LLMによる「いい感じ変換」機能
* ライブ変換
* AZIKのネイティブサポート

### 辞書を登録する

日本人名辞典（姓・名の計27,471件）は標準で使えます。姓と名は別々の候補として選べます。ことのは帳との連携は不要です。入力メニューの「日本人名辞典の出典とライセンス…」から[収録元と利用条件](Core/Sources/Core/JapaneseNames/出典とライセンス/出典.md)を確認できます。

azooKeyの設定で「azooKeyユーザ辞書」→「編集」→「ファイルから登録…」を開くと、TSV・CSVの辞書をプレビューして登録できます。読みと単語の列を選び、重複や形式対象外の行を確認してください。ファイル登録は手動登録と別枠で最大10,000件です。

「ことのは帳」と連携する場合は、azooKeyの設定で「ことのは帳との連携（ことのは帳からの更新を許可）」を有効にします。ことのは帳の「辞書を書き出す」→「現在の全件をazooKeyに反映」を押すか、azooKey側の「ことのは帳から辞書の更新を受け取る」を押してください。ことのは帳がこのMacのポート8765で起動している必要があります。更新はボタンを押したときだけ実行します。

### 変換候補に辞書の詳細を表示する

入力メニューの「ユーザ辞書を編集…」で「詳細（Markdown）」に説明を入力し、「詳細をプレビュー」で確認して「完了」を押します。読みと表記が一致する候補を選ぶと、候補一覧の右側に詳細が表示されます。画面の右端では左側に切り替わります。「コメント」（旧「ヒント」）は候補の横に短く表示されます。詳細が空のときはサイドペインを表示しません。

たとえば、次のように書くと、見出し、太字、箇条書きで表示されます。

~~~markdown
## 青
- **読み**　あお
- **用例**　空の青が深い。
~~~

TSV・CSVでは「詳細」「details」「Markdown」「md」の列を自動認識します。複数行にわたる詳細はセル全体を二重引用符で囲んでください。見出しのないファイルでは、プレビューで列を選択します。

「設定」→「基本」→「変換設定」で表示のオン・オフを変更できます。ATOK風では Control＋W または End で詳細を開閉し、Control＋Shift＋Page Up / Page Down でスクロールできます。

### ATOK風の入力を使う

入力メニューの「ATOK風の入力設定と操作ガイド…」から「ATOK風の入力設定を適用」を押します。個別に変更する場合は「キー操作」で「ATOK風」を選びます。

- Shift＋A のあとに Shift を離して pple と入力すると、未確定のまま Apple と打てます。Shift 単独または「かな」で日本語に戻り、Return で確定します。英語入力中の Space は、表記候補の表示と半角空白の入力から選べます。
- 読みの入力中は ← → でカーソルを移動し、Control＋← → で先頭・末尾へ移動します。Delete で左側、Control＋G または fn＋Delete で右側の文字を削除します。
- 変換中は Shift＋← → で注目文節を移動し、Control または Option と ← → で先頭・末尾の文節へ移動します。Space でその文節の候補を選べます。別の文節へ移動しても、選んだ表記は残ります。
- Return で候補一覧を開いたまま全文を一度に確定できます。変換中の ← → で注目文節の長さを調整します。Delete または Esc で読みへ戻ります。通常の変換中は候補一覧を開いたあとも ↓ または Control＋N で文節を部分確定します。Option＋Return で学習せずに確定します。
- 確定した直後に Control＋Delete を押すと、直前の入力を未確定に戻せます。変換中だった場合は Space で候補を選び直せます。カーソルの移動や別の入力をすると取り消せなくなります。
- 学習が有効なとき、確定した語の途中や末尾の余分なかなを Delete で消すと、残った表記を学習します。「きりぬき」で「切り抜き」を確定し、左右キーで移動して「切抜き」や「切抜」に直せます。入力先で削除を確認したあと、次回も元の読みで修正後の表記を優先します。同じ読みで別の候補を確定すると、その優先を解除します。
- 確定済みの日本語を選択して Control＋Shift＋Y を押すと、再変換の候補が開きます。選択がないときは直前の確定内容、またはカーソル位置の単語が対象です。候補を選択中は Return で確定、Esc で元の表記に戻し、Delete で読みの編集に切り替えます。入力先が本文の取得や置換に対応している必要があります。
- 読みを2文字以上入力して省入力候補が出たら、Tab で候補を入力欄に取り込みます。Tab・↓・Space で次へ、Shift＋Tab・↑ で前へ移動します。Return で確定し、Esc または Delete で元の読みへ戻ります。先頭候補は選択前に Shift＋Return で確定できます。Control＋Return はアプリによってメニューが開くことがあります。
- F6〜F8 でひらがな・カタカナ・半角カナ、F9・F10 で全角・半角英字に切り替えます。例えば「とまと」で F10 を繰り返すと、tomato → TOMATO → Tomato と切り替わります。Return で確定します。

#### 記号・句読点・表記の設定

「カスタマイズ」の「入力オプション」で、ATOK風のときに設定できます。変更は自動で保存されます。

- **英字の幅（ATOK風）**と**数字の幅（ATOK風）**は、半角固定・全角固定・学習をそれぞれ選べます。初期設定はどちらも学習で、学習前は半角です。日本語入力中の数字と、Shiftで始めた一時英語入力に適用されます。F9またはF10で変換して確定すると、入力に含まれていた文字種の幅を学習します。
- **スペースの幅（ATOK風）**は「従来の設定に従う」「半角に固定」「全角に固定」「学習に従う」「文脈で自動」から選べます。日本語の入力待機中に適用され、自動では英数字のあとに半角、日本語のあとに全角を入力します。Shift＋Spaceで反対の幅を入力できます。学習モードでは、Shift＋Spaceで選んだ幅を次回のSpaceでも使います。
- **記号の幅（ATOK風）**は「従来どおり」「半角に固定」「全角に固定」「学習に従う」から選べます。「学習に従う」は、F9またはF10で記号の幅を選んで確定した履歴を、記号ごとに使います。「こーひー」の長音は、かなの直後に `-` を入力できます。
- **中点・スラッシュ・記号の詳細…** で共通設定より優先する記号を選べます。スラッシュを「通常は『・』、英数字の直後は『/』」にすると、文頭や日本語のあとで `/` を押すと「・」になり、日付やURLには `/` を使えます。Shift＋/ の `?` も個別に半角にできます。
- **中点の3連打（///）** では、未確定の全角中点を3つ続けて打ったときに「・・・」「･･･」「…」を選べます。一時英語入力では `///` のままです。変換中は連続する中点を1文節として扱い、候補一覧やF9・F10で個数を変えずに全角・半角を選べます。個別設定を解除しても学習履歴は残ります。
- **句読点の入力方式（ATOK風）**は従来の設定、文脈で自動、半角固定、日本語固定から選べます。自動では日本語のあとに「、。」、英数字のあとに「,.」を使います。未確定の入力があれば優先します。Option＋カンマ／ピリオドで、その場の句読点を切り替えられます。
- **「->」を「→」に変換**をオンにすると、日本語入力中に `->` が `→` になります。例えば `a->` は「あ→」になります。一時英語入力と英数モードでは `->` のまま入力できます。
- **学習した表記を優先**をオンにすると、「きりぬき」で「切り抜き」から「切抜」を選んで確定したときなど、同じ読みの表記を次回の先頭に出します。履歴学習の設定は、表記と記号幅の学習にも適用されます。
- 確定した語に送り仮名を戻したり、確定を取り消して候補を選び直したりしたときも、選び直した表記を次回に生かします。文の一部の再変換、助数詞付き数字の書式、英数字と日本語の間の空白、読みの入れ替えは、同じ修正を繰り返すと候補に反映します。空白は「Swift5 入門」「バージョン 2」「2026 年度」のような短い語句が対象です。

変換候補は1ページに最大10件表示します。候補一覧では Space で次の候補、Shift＋Space で前の候補に移動します。Page Down / Page Up でページを送ったり戻したりできます。ATOK風では Option＋Space / Option＋Shift＋Space でもページを移動できます。表示中の1〜9番は対応する数字キー、10番は0で選べます。テンキーも使えます。英数・カナ・ひらがなの候補は Control＋Shift＋Space で表示します。

最後の候補からさらに進むと先頭に戻ります。両端で止めるには「設定」→「カスタマイズ」→「操作スタイル」の「変換候補の末尾から先頭に戻る」をオフにします。この設定はページ送りにも適用されます。


## 開発ガイド

コントリビュート歓迎です！！

### 必要な環境
* macOS 15+
* Xcode 26.1+
* Git LFS（必須。Hugging Face上のsubmoduleがLFSを利用しているため、未導入だとモデル重みが取得できません）
* SwiftLint

```bash
brew install git-lfs swiftlint
git lfs install
```

### 開発版のビルド・デバッグ

#### 1. クローン

submoduleにzenzのgguf重みと言語モデル（`.marisa`）が含まれるため、`--recursive`と Git LFS の有効化が必須です。

```bash
git lfs install        # 未実行の場合のみ
git clone https://github.com/azooKey/azooKey-Desktop --recursive
cd azooKey-Desktop
```

既にcloneしていてsubmoduleやLFSが揃っていない場合は以下を実行してください。

```bash
git submodule update --init
git -C azooKeyMac/Resources/zenz-v3.1-small-gguf lfs pull
git -C azooKeyMac/Resources/base_n5_lm lfs pull
```

重みファイルが正しく取得できているか、サイズで確認できます（数十MB以上あればLFSの実体、134B程度ならポインタのままです）。

```bash
ls -lh azooKeyMac/Resources/zenz-v3.1-small-gguf/ggml-model-Q5_K_M.gguf
```

#### 2. 署名の設定（初回のみ）

`install.sh` はアーカイブビルドを行うため、Xcode上で署名設定が通っている必要があります。Apple Developer Programに加入していない場合は、Personal Teamでの署名に切り替えてください。

* `azooKeyMac.xcodeproj` を Xcode で開く
* azooKeyMac ターゲット → Signing & Capabilities で Team を自身の Personal Team に変更
* リポジトリ内のバンドルID（`dev.ensan.inputmethod.azooKeyMac` など）を、自身の所有するプレフィックスに一括置換（例: `dev.yourname.inputmethod.azooKeyMac`）

#### 3. ビルド＆インストール

```bash
./install.sh
```

`.pkg`によるインストールと同等の状態になります。その後、上記の「リリース版インストール」の手順（ログアウト→入力ソース追加）を行ってください。

開発中はazooKeyのプロセスをkillすることで最新版を反映することが出来ます。また、必要に応じて入力ソースからazooKeyを削除して再度追加する、macOSからログアウトして再ログインするなど、リセットが必要になる場合があります。

### 開発時のトラブルシューティング

`install.sh`でビルドが成功しない場合、以下をご確認ください。

* 署名エラーで失敗する場合は、上記「署名の設定」が完了しているかを確認してください（Team変更とバンドルID置換の両方が必要です）
* 「Packages are not supported when using legacy build locations, but the current project has them enabled.」と表示される場合は[https://qiita.com/glassmonkey/items/3e8203900b516878ff2c](https://qiita.com/glassmonkey/items/3e8203900b516878ff2c)を参考に、Xcodeの設定をご確認ください
* Xcode 26.0ではビルドできない可能性があります。Xcode 16系または26.1以降をご利用ください。

変換精度がリリース版に比べて悪いと感じた場合、以下をご確認ください。
* Git LFSが導入されていない環境では、重みファイルがローカル環境に落とせていない場合があります。`azooKeyMac/Resources/zenz-v3.1-small-gguf/ggml-model-Q5_K_M.gguf` が数十MB以上あるかを確認し、ポインタのままであれば `git -C azooKeyMac/Resources/zenz-v3.1-small-gguf lfs pull` を実行してください

### pkgファイルの作成
`pkgbuild.sh`によって配布用のdmgファイルを作成できます。`build/azooKeyMac.app` としてDeveloper IDで署名済みの.appを配置してください。

### v1.0リリースに向けて
[meta: v1.0のリリースに向けたロードマップ（#181）](https://github.com/azooKey/azooKey-Desktop/issues/181)をご覧ください．

## Community Forks

### [fcitx5-hazkey](https://github.com/7ka-Hiira/fcitx5-hazkey)
@7ka-Hiira さんによるLinux系OS向けのクライアント実装です。

### [azooKey-Windows](https://github.com/fkunn1326/azooKey-Windows)
@fkunn1326 さんによるWindows向けクライアント実装です。

### [azoo-key-skkserv](https://github.com/gitusp/azoo-key-skkserv)
@gitusp さんによるSKKクライアント向けのSKKサーバ実装です。macOS向けGUIアプリケーションを含みます。

## Reference

Thanks to authors!!

* https://mzp.hatenablog.com/entry/2017/09/17/220320
* https://www.logcg.com/en/archives/2078.html
* https://stackoverflow.com/questions/27813151/how-to-develop-a-simple-input-method-for-mac-os-x-in-swift
* https://mzp.booth.pm/items/809262

## Acknowledgement
本プロジェクトは情報処理推進機構(IPA)による[2024年度未踏IT人材発掘・育成事業](https://www.ipa.go.jp/jinzai/mitou/it/2024/koubokekka.html)の支援を受けて開発を行いました。
