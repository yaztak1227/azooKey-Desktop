#!/usr/bin/env python3
"""Classify each long-sentence conversion mismatch from the fixture and Swift TSV."""

import argparse
import csv
from collections import Counter
from dataclasses import dataclass
from difflib import SequenceMatcher
from pathlib import Path
import re
import unicodedata


ROOT = Path(__file__).resolve().parents[1]
RUN_DIR = ROOT / "build/longcases"
ANALYSIS_DIR = RUN_DIR / "analysis"
FIXTURE_COLUMNS = ("ID", "分類", "入力", "期待文", "重点表記", "重点読み", "読み開始位置", "回帰基準")
RUN_COLUMNS = ("ID", "全文一致", "重点一致", "選択可能", "初回変換", "確定結果", "文節")
METRICS = RUN_COLUMNS[1:4]
EVALUATION_FIELDS = ("入力", "期待文", "重点表記", "重点読み", "読み開始位置")

FIXTURE_ERROR = "テストデータの読み誤り"
BOUNDARY = "文節・語境界の誤認"
PARTICLE = "助詞の脱落・混入"
COUNTER = "数値・助数詞の誤認"
LATIN = "想定外の英字・固有名"
HOMOPHONE = "同音異義語・漢字の選択"
PHRASE = "定型句・複合語の認識"
KANA_CONVERSION = "かなの語認識・漢字化"
NUMBER = "同じ数値の数字表記"
ORTHOGRAPHY = "同語の表記・送り仮名"
KANA_SCRIPT = "ひらがな・カタカナ表記"
SYMBOL = "文字幅・記号"
OTHER = "原因未特定"

# This order chooses a primary label within a row after examining the focus span.
ACTIONS = {
    FIXTURE_ERROR: "入力と重点読みを正しい読みに修正し、修正後の評価文を再測定する",
    BOUNDARY: "助詞と前後語を含む読み境界を再現し、分割候補と優先順位を確認する",
    PARTICLE: "入力中の助詞と候補の読み範囲を照合して、助詞を省く候補の適用条件を確認する",
    COUNTER: "数詞・助数詞経路と語彙候補を照合し、数値化する文脈を限定する",
    LATIN: "候補の読みと文字種を確認し、和文脈での英字・固有名の順位を検証する",
    PHRASE: "読みから句全体の候補を確認し、辞書収録と分割・順位を切り分ける",
    HOMOPHONE: "前後の係り受けと語の組み合わせを使い、競合する同音候補の順位を検証する",
    KANA_CONVERSION: "当該読みの漢字候補と活用を確認し、かなのまま出す経路を切り分ける",
    OTHER: "出力文節と辞書候補の読み範囲を採取し、候補欠落・順位・境界を切り分ける",
    NUMBER: "文脈や設定に応じた漢数字表記を候補に用意し、厳密採点上の優先表記を確認する",
    ORTHOGRAPHY: "既定表記と許容表記を確認し、候補順または評価上の扱いを決める",
    KANA_SCRIPT: "語や用途に応じたひらがな・カタカナ候補の順位を確認する",
    SYMBOL: "句読点と文字幅の厳密比較を確認する",
}
PRIORITY = {label: index for index, label in enumerate(ACTIONS)}
SURFACE_KINDS = {NUMBER, ORTHOGRAPHY, KANA_SCRIPT, SYMBOL}

# Whole forms distinguish orthographic variants from such pairs as 子 → 市.
# The rule applies in either direction and only where the differing span belongs to both forms.
VARIANT_GROUPS = (
    "石鹸 石けん せっけん", "子供 子ども こども", "大勢 おおぜい", "たくさん 沢山",
    "あくび 欠伸", "うちわ 団扇", "はさみ ハサミ 鋏", "さじ 匙", "さじ加減 匙加減",
    "箸 はし", "薬缶 やかん", "お椀 おわん", "茶碗 茶わん", "さら 皿", "ふた 蓋",
    "ひも 紐", "かかと 踵", "しずく 雫", "まぶた 瞼", "ほお 頬", "ほこり 埃",
    "つめ 爪", "くぎ 釘", "すきま 隙間", "たな 棚", "戸棚 とだな",
    "岩かげ 岩陰", "葉かげ 葉陰", "ぬれる 濡れる", "ぬれ 濡れ", "おおわれ 覆われ",
    "つなが 繋が", "つなぐ 繋ぐ", "しまう 仕舞う", "しまい 仕舞い", "かくれ 隠れ",
    "わかる 分かる", "わかっ 分かっ", "わかり 分かり", "わから 分から",
    "よく 良く", "よい 良い", "よかった 良かった", "よけれ 良けれ", "まったく 全く",
    "すべて 全て", "でき 出来", "いう 言う", "いえ 言え", "いっ 言っ",
    "とき 時", "ところ 所", "こと 事", "もの 物", "ほう 方", "よう 様", "さま 様",
    "あと 後", "まえ 前", "ころ 頃", "あたり 辺り", "あいだ 間",
    "そば 側", "わき 脇", "そと 外", "なか 中", "うち 内", "まわり 周り",
    "ずつ 宛", "そろ 揃", "かかる 掛かる", "たび 度", "また 又", "すでに 既に",
    "はじめ 初め", "すぐ 直ぐ", "とお 通", "おそ 恐", "こわ 怖", "くら 暗", "あか 明",
    "なるべく 成るべく", "おも 思", "うれ 嬉", "むずか 難", "いくら 幾ら", "なぜ 何故",
    "まっさき 真っ先", "いちいち 一々", "ゆうゆう 悠々", "じゅうぶん 十分 充分",
    "入口 入り口", "突き当り 突き当たり", "入江 入り江",
    "見積 見積もり 見積り", "売上 売り上げ 売上げ", "支払 支払い", "組み 組",
    "染の 染めの", "巻尺 巻き尺", "手当 手当て", "焼印 焼き印",
    "寄せ植 寄せ植え", "積荷 積み荷", "問合せ 問い合せ 問い合わせ",
    "申込 申し込み 申込み", "仕入先 仕入れ先", "引込 引っ込み", "肩書 肩書き",
    "付け つけ", "付く つく", "付い つい", "味付け 味つけ",
    "貼り替 張り替", "まつり 祭り", "お祭 お祭り", "ほおかむり 頬かむり 頬被り 頬カムリ",
    "受取 受け取り", "受渡 受け渡し", "引越 引っ越し", "取扱 取り扱い",
    "行う おこなう", "行っ おこなっ", "お知らせ おしらせ", "カギ 鍵", "かぎ 鍵",
    "かばん カバン 鞄", "サイフ 財布", "コマ 駒", "ごみ ゴミ 塵", "タバコ たばこ 煙草",
    "ほうき ホウキ 箒", "日付け 日付", "色合 色合い",
    "か月 カ月 ヶ月 ケ月 箇月", "か所 カ所 ヶ所 ケ所 箇所", "時々 ときどき", "咄嗟 とっさ",
    "賑 にぎ", "隣 となり", "隣合 隣り合", "はずれ 外れ", "早め はやめ",
    "着く つく", "着い つい", "着き つき", "底 そこ", "湯 ゆ", "敷い しい",
    "入れ いれ", "入り はいり", "降り おり", "降る ふる", "降り ふり", "折っ おっ",
    "掛か かか", "掴 つか", "鳴く なく", "鳴い ない", "鳴っ なっ", "置い おい",
    "寄っ よっ", "行く いく", "折り おり", "会っ あっ", "閉ま しま", "飛ん とん",
    "案山子 カカシ かかし", "霧 きり キリ", "鶏 にわとり ニワトリ", "怪我 けが",
    "海苔 のり ノリ", "語り かたり", "砂 すな スナ", "角 かど カド", "栞 しおり",
    "貯め ため", "被っ かぶっ", "ひと息 一息", "台詞 セリフ せりふ", "図 ズ",
    "かかり 係", "振れ フレ", "背 セ", "戸 ト", "切りくず きりくず 切りクズ きりクズ", "週の初 週の初め",
)
VARIANTS = {}
for group in VARIANT_GROUPS:
    forms = group.split()
    for source in forms:
        VARIANTS.setdefault(source, set()).update(set(forms) - {source})

# Checked contrast cases. The actual and expected strings must still be present in
# the same difference on later runs before a diagnosis is reused.
FOCUS_CASES = {
    "H028": ("は血", "蜂", BOUNDARY, "「何匹もの」の後に続く「はち」を助詞「は」と「血」に分けている"),
    "H035": ("マルイ無し", "丸い梨", HOMOPHONE, "果物を買って冷やして分ける文脈で「梨」を「無し」と読んでいる"),
    "H090": ("公認閉館", "後任へ移管", BOUNDARY, "「へ」が「閉」に取り込まれ、「後任」と「移管」も連動して変わる"),
    "H149": ("包丁", "防鳥", HOMOPHONE, "果樹園で枝にかける網の用途と合わない"),
    "H211": ("花見", "は波", BOUNDARY, "「浜は｜波」の助詞「は」を「花見」に取り込んでいる"),
    "H218": ("der解体", "で赤い鯛", LATIN, "「そばで」の助詞から魚名までが英字と別語に変わる"),
    "H225": ("聴", "徴", HOMOPHONE, "前半の意見は「聴取」、後半の税金は「徴取」が必要"),
    "H247": ("か", "駆", KANA_CONVERSION, "犬は庭を「駆ける」、相手には声を「掛ける」。二箇所の異なる動作をかなのままにしている"),
    "H249": ("日", "灯", HOMOPHONE, "山小屋の「灯」と太陽の「日」を同じ表記にしている"),
    "B001": ("は着", "履", BOUNDARY, "「ここで｜履物」と「ここでは｜着物」の境界が逆。B002 では後者が正しい"),
    "B008": ("協会", "今日買い", BOUNDARY, "時間語「今日」と目的「買いに」を「協会に」の一語にしている"),
    "B014": ("戒", "今締", BOUNDARY, "時間語「今」と掛け金を「締めた」を一つの動詞にしている"),
    "B015": ("意思", "石", HOMOPHONE, "岸辺に並ぶ物体を抽象語の「意思」に置き換えている"),
    "B017": ("カラス", "から酢", BOUNDARY, "「今から｜酢が」の末尾を「カラス」に取り込んでいる"),
    "B036": ("機能", "昨日", HOMOPHONE, "過去の時点「昨日」が「機能」に置き換わっている"),
    "B038": ("は言", "入", BOUNDARY, "「入った」の先頭を「昨日は」の助詞に取っている"),
    "B049": ("はたけ", "畑", BOUNDARY, "「昔｜畑で」と「昔は｜たけで」で「は」の所属が異なる"),
    "B095": ("もん", "紋", KANA_CONVERSION, "うちわに描かれた図柄の「紋」がかなのまま"),
    "B101": ("危機", "聞き", HOMOPHONE, "講師に質問するために「聞きに行った」が「危機にいった」になる"),
    "B127": ("張", "貼", ORTHOGRAPHY, "壁紙に使う「張り替える」「貼り替える」の表記差。重点表記では後者を要求する"),
    "B166": ("四肢", "私史", HOMOPHONE, "資料に加える個人の記録が身体部位になる"),
    "B170": ("か", "欠", KANA_CONVERSION, "靴のかかとの破損を示す「欠けて」に漢字化されない"),
    "B171": ("踵訪", "可かと尋", BOUNDARY, "許可の可否と引用を表す「可かと」が「踵」にまとまる"),
    "B176": ("は死をハサミ", "端をはさみ", BOUNDARY, "「から｜端を」の先頭を「からは」に取り込み、後続を「死を」とする"),
    "B182": ("生", "映", HOMOPHONE, "赤い縞が目立つ文脈で「映える」が発生を指す「生える」になる"),
    "B184": ("いちいちさ", "一々指", KANA_CONVERSION, "指し示す「指して」および「一々」がかなのまま"),
    "B195": ("さじ", "匙", ORTHOGRAPHY, "同じ道具のかな表記と漢字表記。重点表記では漢字を要求する"),
    "B198": ("お", "折", KANA_CONVERSION, "布の操作「折り直す」の語幹がかなのまま"),
    "B202": ("線", "選", HOMOPHONE, "応募の選考結果を示す「選に漏れた」が「線に漏れた」になる"),
    "B230": ("皇帝", "校庭", HOMOPHONE, "見学会で人が並ぶ場所が「校庭」でなく「皇帝」になる"),
    "B246": ("ガさん", "が酸", BOUNDARY, "主格の「が」と化学物質の「酸」を「ガさん」にまとめている"),
    "C086": ("制", "静", HOMOPHONE, "漏れの測定対象である専門語「静圧」を「制圧」に置き換えている"),
    "C128": ("規", "既", HOMOPHONE, "設定値を表す「既定値」が「規定地」になる"),
    "C136": ("蘭たん", "ランタン", PHRASE, "照明器具名を「蘭」と「たん」で表し、後続の「点灯」も誤る"),
    "C247": ("並", "波", HOMOPHONE, "海辺に寄せる「波」が「並」になり、測る「間隔」も「感覚」になる"),
    "E061": ("は質", "二十歳", BOUNDARY, "年齢を表す語を「今年は」の助詞と「質」に分けている"),
    "E083": ("全", "膳", COUNTER, "箸を数える「膳」が「全」になり、数と助数詞が分かれている"),
    "E088": ("界", "階", COUNTER, "建物の階数を数える「階」が「界」に置き換わっている"),
    "E100": ("生", "升", COUNTER, "瓶に入る容量の単位「升」が「一生」になる"),
    "I033": ("型低谷", "が立て板に", BOUNDARY, "主格の「が」から慣用句の前半を「型｜低谷」に分割している"),
    "I039": ("頬カムリ", "ほおかむり", PHRASE, "慣用句の読みを「頬｜カムリ」と分けている。句としての認識と表記を確認する"),
}

# These fixture-specific contrasts have more particular interpretations even
# when they are not the focus or can be corrected by selecting a candidate.
REVIEWED_CHANGES = {
    ("2", "荷"): (COUNTER, "「荷台」を数詞と「台」の組み合わせにしている"),
    ("危機", "機器"): (HOMOPHONE, "機械や装置を表す「機器」が「危機」になる"),
    ("街", "町"): (ORTHOGRAPHY, "両表記の語義が重なる場所を指す。固有名や語義の違いは別途確認する"),
    ("町", "街"): (ORTHOGRAPHY, "両表記の語義が重なる場所を指す。固有名や語義の違いは別途確認する"),
    ("ママ", "まま"): (KANA_SCRIPT, "かなの文字種だけが異なる"),
    ("記し", "印"): (HOMOPHONE, "符号や目印を指す表記との使い分けを確認する"),
    ("メモリ", "目盛り"): (HOMOPHONE, "測定器の刻みを示す表記との使い分けを確認する"),
    ("除", "のぞ"): (HOMOPHONE, "見る動作を期待する箇所で除外の意味の漢字が出ている"),
    ("内容", "ないよう"): (BOUNDARY, "否定の「ない」と形式語の「よう」を名詞の「内容」にまとめている"),
    ("野みね", "の峰"): (BOUNDARY, "格助詞「の」が前の方角の語に取り込まれている"),
    ("配置", "は一"): (BOUNDARY, "係助詞「は」と数詞の「一」を「配置」にまとめている"),
}

REVIEWED_BOUNDARIES = {
    ("H020", "で", "出"): "「干したまま｜出かけた」の「で」が前の文節に入っている",
    ("H073", "ふる意", "古い"): "「古い」の「い」が後ろの「意表」に取り込まれている",
    ("H076", "特", "と区"): "「支出と区別」の助詞と語頭が「特別」にまとまっている",
    ("H105", "吐", "と"): "「場面と｜息を」の接続助詞が「吐息」に取り込まれている",
    ("H113", "はたけ", "畑"): "「日には｜たけの」と分けて「畑」の先頭を助詞にしている",
    ("H174", "はこ", "箱"): "「書いては｜この」と分けて「箱」の先頭を助詞にしている",
    ("H201", "二", "に"): "「委員に｜次回」の助詞が数詞として後ろの「二次会」に入っている",
    ("H237", "はや", "早"): "「一日｜早めて」の先頭が「1日は｜やめて」の助詞に取り込まれている",
    ("B228", "出入", "で入り"): "接続の「で」が後続名詞の「出入口」の語頭に取り込まれている",
    ("P030", "和", "より"): "比較を示す「より」が前の「日」と結合して「日和」になっている",
}

MIXED_CHANGES = {
    ("B176", "は死をハサミ", "端をはさみ"): (KANA_SCRIPT, "「ハサミ／はさみ」の文字種差もある"),
    ("B184", "いちいちさ", "一々指"): (ORTHOGRAPHY, "「いちいち／一々」の表記差もある"),
    ("I039", "頬カムリ", "ほおかむり"): (ORTHOGRAPHY, "「頬カムリ／ほおかむり」の表記差もある"),
}


@dataclass(frozen=True)
class Delta:
    before_start: int
    before_end: int
    after_start: int
    after_end: int


@dataclass(frozen=True)
class Finding:
    delta: Delta
    kind: str
    certainty: str
    detail: str
    focus: bool
    additional: tuple[tuple[str, str], ...]


@dataclass
class Case:
    fixture: dict[str, str]
    run: dict[str, str]
    findings: list[Finding]

    @property
    def primary(self):
        if not self.findings:
            return None
        return min(self.findings, key=lambda finding: (
            self.run["重点一致"] == "0" and not finding.focus,
            PRIORITY[finding.kind],
            not finding.certainty.startswith(("差分確認", "確認済み")),
        ))

    @property
    def tier(self):
        return next((index for index, key in enumerate(METRICS) if self.run[key] == "1"), len(METRICS))

    @property
    def group(self):
        return ("全文一致", "重点初回一致・全文差分", "重点は選択で到達", "重点は選択でも未達")[self.tier]

    @property
    def kinds(self):
        return {
            kind for finding in self.findings
            for kind in (finding.kind, *(kind for kind, _ in finding.additional))
        }


def load_tsv(path, columns):
    with path.open(encoding="utf-8-sig", newline="") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        if not set(columns).issubset(reader.fieldnames or ()):
            raise ValueError(f"{path}: 必須列がありません: {', '.join(columns)}")
        rows = {}
        for row in reader:
            case_id = row["ID"]
            if None in row or not case_id or any(row[key] is None for key in columns):
                raise ValueError(f"{path}:{reader.line_num}: TSV 列数または ID が不正です")
            if case_id in rows:
                raise ValueError(f"{path}:{reader.line_num}: ID が重複しています: {case_id}")
            rows[case_id] = row
    if not rows:
        raise ValueError(f"{path}: データ行がありません")
    return rows


def diff(before, after):
    deltas = []
    for op, i, j, k, l in SequenceMatcher(None, before, after, autojunk=False).get_opcodes():
        if op == "equal":
            continue
        current = Delta(i, j, k, l)
        # A common character can be part of a changed word: 危機 → 機器.
        # Merge around it if at least one side of an edit would otherwise be empty.
        if deltas:
            previous = deltas[-1]
            touches_empty = (
                i == j or k == l
                or previous.before_start == previous.before_end
                or previous.after_start == previous.after_end
            )
            if touches_empty and i - previous.before_end == k - previous.after_end == 1:
                deltas[-1] = Delta(previous.before_start, j, previous.after_start, l)
                continue
        deltas.append(current)
    return deltas


def focus_ranges(fixture):
    expected = fixture["期待文"]
    reading_length = len(fixture["入力"])
    starts = [int(start) for start in fixture["読み開始位置"].split("／")]
    words = fixture["重点表記"].split("／")
    if len(starts) != len(words) or any(not word for word in words):
        raise ValueError(f"{fixture['ID']}: 重点表記と読み開始位置が対応しません")
    # Keep enough expected text to fit the later focus spans in the same order.
    latest_starts = []
    next_end = len(expected)
    for word in reversed(words):
        next_end = expected.rfind(word, 0, next_end)
        if next_end < 0:
            raise ValueError(f"{fixture['ID']}: 期待文中に重点表記「{word}」がありません")
        latest_starts.append(next_end)
    ranges = []
    next_start = 0
    for word, reading_start, latest in zip(words, starts, reversed(latest_starts)):
        matches = list(re.finditer(re.escape(word), expected[next_start:latest + len(word)]))
        if not matches:
            raise ValueError(f"{fixture['ID']}: 期待文中に重点表記「{word}」がありません")
        start = min(
            (next_start + match.start() for match in matches),
            key=lambda index: abs(index * reading_length - reading_start * len(expected)),
        )
        next_start = start + len(word)
        ranges.append((start, next_start))
    return ranges


def overlaps_focus(delta, ranges):
    left, right = delta.after_start, delta.after_end
    if left == right:
        return any(start < left < end for start, end in ranges)
    return any(left < end and right > start for start, end in ranges)


def covers(text, form, start, end):
    first = max(0, end - len(form))
    return any(text.startswith(form, index) for index in range(first, start + 1))


def variant_forms(before, after, delta):
    start, end = delta.before_start, delta.before_end
    for form, alternatives in VARIANTS.items():
        if not covers(before, form, start, end):
            continue
        for alternative in sorted(alternatives):
            if covers(after, alternative, delta.after_start, delta.after_end):
                return form, alternative
    return None


DIGITS = dict(zip("〇一二三四五六七八九", range(10)))
DIGITS["零"] = 0
UNITS = {"十": 10, "百": 100, "千": 1000, "万": 10000}
NUMBER_CHARS = "0-9０-９" + "".join(DIGITS) + "".join(UNITS)
KANJI = re.compile(r"[一-龯々]")
KANA = re.compile(r"[ぁ-ゖァ-ヺー]+\Z")
ASCII_DIGIT = re.compile(r"[0-9０-９]")
NUMBER_PREFIX = re.compile(f"[{NUMBER_CHARS}]+")
LATIN_LETTER = re.compile(r"[A-Za-zＡ-Ｚａ-ｚ]")


def leading_number(text):
    match = NUMBER_PREFIX.match(text)
    if not match:
        return None, text
    part = unicodedata.normalize("NFKC", match[0])
    rest = text[len(match[0]):]
    if part.isdecimal():
        return int(part), rest
    if all(char in DIGITS for char in part):
        return int("".join(str(DIGITS[char]) for char in part)), rest
    if any(char not in DIGITS and char not in UNITS for char in part):
        return None, text
    total = section = digit = 0
    for char in part:
        if char in DIGITS:
            digit = DIGITS[char]
        elif char == "万":
            total += (section + digit or 1) * 10000
            section = digit = 0
        else:
            section += (digit or 1) * UNITS[char]
            digit = 0
    return total + section + digit, rest


def as_hiragana(text):
    return "".join(chr(ord(char) - 96) if "ァ" <= char <= "ヶ" else char for char in text)


def classify(fixture, before, after, delta, in_focus, clause_boundaries):
    case_id = fixture["ID"]
    old = before[delta.before_start:delta.before_end]
    new = after[delta.after_start:delta.after_end]
    if case_id == "H232" and "／ていさい" in fixture["重点読み"] and (old, new) == ("体", "制") and in_focus:
        return FIXTURE_ERROR, "確認済み", "正しい「制裁」の読みは「せいさい」。入力と重点読みが「ていさい」になっている"
    if case_id == "H133" and (old, new) == ("", "の") and "だいのうえ" in fixture["入力"]:
        return PARTICLE, "差分確認", "入力「だいのうえ」に助詞「の」があるが、出力「台上」では脱落している"

    review = FOCUS_CASES.get(case_id)
    if review and old == review[0] and new == review[1] and in_focus:
        return review[2], "差分確認・内部要因は推定", review[3]

    if detail := REVIEWED_BOUNDARIES.get((case_id, old, new)):
        return BOUNDARY, "差分確認・内部要因は推定", detail

    if (old, new) in REVIEWED_CHANGES:
        label, detail = REVIEWED_CHANGES[old, new]
        return label, "差分確認" if label == COUNTER else "推定", detail

    if ASCII_DIGIT.search(old) or ASCII_DIGIT.search(new):
        old_number, old_rest = leading_number(old)
        new_number, new_rest = leading_number(new)
        if old_number is not None and old_number == new_number and not (old_rest or new_rest):
            return NUMBER, "差分確認", f"数値 {old_number} の表記だけが異なる"
        if old_number is not None and old_number == new_number and old_rest and new_rest:
            detail = f"同じ数値 {old_number} の表記差に加え、後続の「{old_rest}」と「{new_rest}」が異なる"
            return COUNTER, "差分確認・内部要因は推定", detail
        return COUNTER, "推定", "数字を含むが、同値の漢数字への置換だけでは期待表記に戻らない"

    if LATIN_LETTER.search(old) and not LATIN_LETTER.search(new):
        return LATIN, "差分確認", "期待表記にない英字が出力されている"

    if old and new and unicodedata.normalize("NFKC", old) == unicodedata.normalize("NFKC", new):
        return SYMBOL, "差分確認", "Unicode の互換正規化で同じ文字になる"

    if KANA.fullmatch(old) and KANA.fullmatch(new) and as_hiragana(old) == as_hiragana(new):
        return KANA_SCRIPT, "差分確認", "ひらがなとカタカナの違いだけがある"

    if forms := variant_forms(before, after, delta):
        return ORTHOGRAPHY, "表記差の推定", f"「{forms[0]}」と「{forms[1]}」の表記差に該当する"

    if (not old and len(new) == 1 and new in "はがをにでとのへも"
            or not new and len(old) == 1 and old in "はがをにでとのへも"):
        particle = new or old
        change = "脱落" if new else "混入"
        return PARTICLE, "差分確認・助詞の帰属は推定", f"出力上で「{particle}」が{change}している"

    if any(delta.before_start < boundary < delta.before_end for boundary in clause_boundaries):
        return BOUNDARY, "推定", "差分が初回の文節境界をまたぐ。前後語も含めて読み範囲を確認する"

    if not (old and new):
        return OTHER, "要確認", "文字の挿入・脱落。送り仮名か読み境界の変化かを差分だけでは判別できない"

    if in_focus and fixture["分類"] in ("慣用句", "ことわざ") and (len(old) >= 3 or len(new) >= 3):
        return PHRASE, "推定", "定型句内の複数文字が異なるため、句全体の候補を確認する"

    if (KANA.fullmatch(old) and KANJI.search(new)) or (KANA.fullmatch(new) and KANJI.search(old)):
        return KANA_CONVERSION, "推定", "かなと漢字を含む表記の差。語の誤認か読みやすさの表記差かを確認する"

    if KANJI.search(old) and KANJI.search(new):
        return HOMOPHONE, "推定", "同じ入力の異なる漢字候補。語義、活用または漢字表記の選択を確認する"

    return OTHER, "要確認", "表記差から内部要因を特定できない"


def additional_causes(case_id, before, after, delta, kind):
    old = before[delta.before_start:delta.before_end]
    new = after[delta.after_start:delta.after_end]
    if review := MIXED_CHANGES.get((case_id, old, new)):
        return (review,)
    if kind == COUNTER and (ASCII_DIGIT.search(old) or ASCII_DIGIT.search(new)):
        old_number, old_rest = leading_number(old)
        new_number, new_rest = leading_number(new)
        if old_number is not None and old_number == new_number and old_rest and new_rest:
            return ((NUMBER, f"先頭の数値 {old_number} には同値の数字表記差もある"),)
    return ()


def analyze(fixtures, results, path):
    if results.keys() != fixtures.keys():
        missing = ", ".join(sorted(fixtures.keys() - results.keys()))
        extra = ", ".join(sorted(results.keys() - fixtures.keys()))
        raise ValueError(f"{path}: ID が対応しません (実測に欠落: {missing or 'なし'} / 余分: {extra or 'なし'})")

    cases = {}
    for case_id, fixture in fixtures.items():
        run = results[case_id]
        before, after = run["初回変換"], fixture["期待文"]
        exact, focus, reachable = (run[key] for key in METRICS)
        if (any(flag not in ("0", "1") for flag in (exact, focus, reachable))
                or focus > reachable or (exact == "1") != (before == after)):
            raise ValueError(f"{path}: {case_id} の一致フラグと出力に矛盾があります")
        clauses = run["文節"].split("｜")
        if "".join(clauses) != before:
            raise ValueError(f"{path}: {case_id} の初回変換と文節出力が一致しません")
        clause_boundaries = set()
        position = 0
        for clause in clauses[:-1]:
            position += len(clause)
            clause_boundaries.add(position)
        ranges = focus_ranges(fixture)
        findings = []
        for delta in diff(before, after):
            in_focus = overlaps_focus(delta, ranges)
            kind, certainty, detail = classify(fixture, before, after, delta, in_focus, clause_boundaries)
            additional = additional_causes(case_id, before, after, delta, kind)
            findings.append(Finding(delta, kind, certainty, detail, in_focus, additional))
        cases[case_id] = Case(fixture, run, findings)
    return cases


def excerpt(text, start, end):
    return f"{text[max(0, start - 4):start]}［{text[start:end] or '∅'}］{text[end:end + 4]}"


def evidence(case, finding):
    delta = finding.delta
    before = excerpt(case.run["初回変換"], delta.before_start, delta.before_end)
    after = excerpt(case.fixture["期待文"], delta.after_start, delta.after_end)
    return f"{before} → {after}"


def write_tsv(path, columns, rows):
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.writer(handle, delimiter="\t", lineterminator="\n")
        writer.writerow(columns)
        writer.writerows(rows)


def case_row(case):
    fixture, run = case.fixture, case.run
    primary = case.primary
    secondary = sorted(case.kinds - {primary.kind}, key=PRIORITY.get)
    all_findings = []
    for finding in case.findings:
        description = f"{evidence(case, finding)}（{finding.kind}・{finding.certainty}） {finding.detail}"
        if finding.additional:
            description += "。" + "。".join(f"{kind}（{detail}）" for kind, detail in finding.additional)
        all_findings.append(description)
    return (
        fixture["ID"], fixture["分類"], case.group, run["全文一致"], run["重点一致"],
        run["選択可能"], fixture["重点表記"], fixture["重点読み"], fixture["読み開始位置"], fixture["回帰基準"],
        primary.kind, primary.certainty, evidence(case, primary), primary.detail,
        "／".join(secondary), len(case.findings), " ／ ".join(all_findings),
        " ／ ".join(ACTIONS[kind] for kind in [primary.kind, *secondary]),
        run["初回変換"], fixture["期待文"], run["確定結果"], run["文節"], fixture["入力"],
    )


def write_cases(path, cases):
    columns = (
        "ID", "原分類", "到達段階", *METRICS, "重点表記", "重点読み", "重点読み開始位置", "回帰基準",
        "主因", "判定", "主因の実測差分", "根拠", "副因", "差分数", "全差分と根拠", "対処方針",
        "初回変換", "期待文", "確定結果", "初回文節", "入力",
    )
    write_tsv(path, columns, (case_row(case) for case in cases.values() if case.findings))


def format_sample(case):
    primary = case.primary
    return f"`{case.fixture['ID']}` {evidence(case, primary)}"


def write_summary(path, cases, source, details_name):
    unmatched = [case for case in cases.values() if case.findings]
    groups = Counter(case.group for case in cases.values())
    lines = [
        "# 長文変換の不一致分析", "",
        f"実測 `{source.name}` の {len(cases)} 件中、初回全文一致は {groups['全文一致']} 件、"
        f"不一致は {len(unmatched)} 件。全IDの主因・副因・実測差分・対処方針は [{details_name}]({details_name})。", "",
        "| 到達段階 | 件数 |", "| --- | ---: |",
    ]
    lines.extend(f"| {group} | {groups[group]} |" for group in (
        "全文一致", "重点初回一致・全文差分", "重点は選択で到達", "重点は選択でも未達",
    ))
    exact_without_focus = sum(case.tier == 0 and case.run["重点一致"] == "0" for case in cases.values())
    if exact_without_focus:
        lines.extend(("", f"全文一致のうち {exact_without_focus} 件で初回重点の読み範囲判定が不一致。"))
    lines += [
        "", "## 原因別の件数", "",
        "| 主因 | 合計 | 重点初回一致 | 重点は選択で到達 | 重点は選択でも未達 | 副因に現れた件数 | 代表例 |",
        "| --- | ---: | ---: | ---: | ---: | ---: | --- |",
    ]
    primary_kinds = Counter(case.primary.kind for case in unmatched)
    secondary_kinds = Counter(
        kind for case in unmatched for kind in case.kinds - {case.primary.kind}
    )
    for kind, _ in primary_kinds.most_common():
        selected = [case for case in unmatched if case.primary.kind == kind]
        tiers = Counter(case.tier for case in selected)
        samples = sorted(selected, key=lambda case: -case.tier)[:3]
        examples = " ／ ".join(format_sample(case).replace("|", "\\|") for case in samples)
        lines.append(f"| {kind} | {len(selected)} | {tiers[1]} | {tiers[2]} | {tiers[3]} | "
                     f"{secondary_kinds[kind]} | {examples} |")
    for kind in sorted(secondary_kinds.keys() - primary_kinds.keys(), key=PRIORITY.get):
        lines.append(f"| {kind} | 0 | 0 | 0 | 0 | {secondary_kinds[kind]} |  |")
    multiple = sum(len(case.kinds) > 1 for case in unmatched)
    multi_deltas = sum(len(case.findings) > 1 for case in unmatched)
    surface_only = sum(case.kinds <= SURFACE_KINDS for case in unmatched)
    surface_mixed = sum(bool(case.kinds & SURFACE_KINDS) and not case.kinds <= SURFACE_KINDS for case in unmatched)
    lines += [
        "",
        f"異なる原因分類を含む文は {multiple} 件、差分箇所が複数ある文は {multi_deltas} 件。",
        f"数字やかな・漢字の使い分けなど表記差だけに分類した文は {surface_only} 件、"
        f"表記差と他の変換要因が重なる文は {surface_mixed} 件。",
        "文ごとに主因を一つ集計し、同じ副因は一文で一回数えた。初回の重点が不一致なら重点表記と重なる差分を優先した。",
        "「差分確認」は文字列から観察できる事実。「推定」「要確認」は候補の読み範囲・辞書・順位付けの検証を要する。",
        "重点表記との重なりは期待文での文字範囲から推定し、到達段階は実測TSVのフラグを使った。",
        "「選択でも未達」は実測が自動文節を維持して選び直した範囲を指す。",
        "",
        "## 自動文節を維持した候補選択でも重点未達", "",
        "| ID | 重点表記 | 主因 | 実測差分 |", "| --- | --- | --- | --- |",
    ]
    for case in unmatched:
        if case.tier == 3:
            primary = case.primary
            actual = evidence(case, primary).replace("|", "\\|")
            lines.append(f"| {case.fixture['ID']} | {case.fixture['重点表記']} | {primary.kind} | {actual} |")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def edit_distance(actual, expected):
    """Number of character insertions, deletions and substitutions to exact match."""
    previous = list(range(len(expected) + 1))
    for i, char in enumerate(actual):
        row = [i + 1]
        for j, target in enumerate(expected):
            row.append(min(previous[j] + (char != target), previous[j + 1] + 1, row[j] + 1))
        previous = row
    return previous[-1]


def write_comparison(output_dir, baseline, current, baseline_name, current_name):
    columns = (
        "ID", "評価条件の変更", "差分状態", "到達段階の変化", "改善指標", "悪化指標",
        "基準時の段階", "新実測の段階",
        "基準時の主因", "新実測の主因", "基準時の差分", "新実測の差分", "初回変換の実測差分",
        "新実測の文節", "新実測の確定結果", "編集距離の減少",
    )
    rows = []
    transitions = Counter()
    metric_changes = Counter()
    fixture_metric_changes = Counter()
    fixture_changed = 0
    changed_but_same_score = 0
    groups = {}
    for case_id, old in baseline.items():
        new = current[case_id]
        improved = [metric for metric in METRICS if old.run[metric] == "0" and new.run[metric] == "1"]
        worsened = [metric for metric in METRICS if old.run[metric] == "1" and new.run[metric] == "0"]
        changed_fields = [field for field in EVALUATION_FIELDS if old.fixture[field] != new.fixture[field]]
        fixture_changed += bool(changed_fields)
        counts = fixture_metric_changes if changed_fields else metric_changes
        counts.update((metric, "改善") for metric in improved)
        counts.update((metric, "悪化") for metric in worsened)
        status = {
            (False, False): "一致維持",
            (True, False): "全文一致に改善",
            (False, True): "新規不一致",
            (True, True): "不一致継続",
        }[bool(old.findings), bool(new.findings)]
        transitions[status] += 1
        tier_change = "改善" if new.tier < old.tier else "悪化" if new.tier > old.tier else "変化なし"
        before, after = old.run["初回変換"], new.run["初回変換"]
        reduction = 0
        if changed_fields:
            reduction = ""
        elif before != after:
            expected = old.fixture["期待文"]
            reduction = edit_distance(before, expected) - edit_distance(after, expected)
        if old.primary:
            counts = groups.setdefault(old.primary.kind, Counter())
            counts["total"] += 1
            if changed_fields:
                counts["changed"] += 1
            elif not new.primary:
                counts["exact"] += 1
            elif reduction > 0:
                counts["closer"] += 1
            elif reduction < 0:
                counts["further"] += 1
            else:
                counts["same"] += 1
        observed = " ／ ".join(
            f"{excerpt(before, delta.before_start, delta.before_end)} → "
            f"{excerpt(after, delta.after_start, delta.after_end)}" for delta in diff(before, after)
        )
        if not improved and not worsened and any(old.run[key] != new.run[key] for key in RUN_COLUMNS[4:]):
            changed_but_same_score += 1
        rows.append((
            case_id, "／".join(changed_fields), status, tier_change, "／".join(improved), "／".join(worsened),
            old.group, new.group,
            old.primary.kind if old.primary else "", new.primary.kind if new.primary else "",
            evidence(old, old.primary) if old.primary else "", evidence(new, new.primary) if new.primary else "",
            observed, new.run["文節"], new.run["確定結果"], reduction,
        ))
    write_tsv(output_dir / "comparison.tsv", columns, rows)

    lines = [
        "# 基準と新実測の比較", "", f"`{baseline_name}` と `{current_name}` を同じIDで比較した。",
        "各IDの到達段階、初回変換の変化、基準と新実測の主因は [comparison.tsv](comparison.tsv)。", "",
        "| 指標 | 基準時の一致 | 新実測の一致 | 同一条件の改善 | 同一条件の悪化 | 条件変更行の改善 | 条件変更行の悪化 |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for metric in METRICS:
        old_hits = sum(case.run[metric] == "1" for case in baseline.values())
        new_hits = sum(case.run[metric] == "1" for case in current.values())
        lines.append(f"| {metric} | {old_hits} | {new_hits} | {metric_changes[metric, '改善']} | "
                     f"{metric_changes[metric, '悪化']} | {fixture_metric_changes[metric, '改善']} | "
                     f"{fixture_metric_changes[metric, '悪化']} |")
    remaining = sum(bool(case.findings) for case in current.values())
    lines.extend((
        "",
        f"全文不一致の残件は {remaining} 件（継続 {transitions['不一致継続']} 件、新規 {transitions['新規不一致']} 件）。"
        f"全文一致になった文は {transitions['全文一致に改善']} 件。",
        f"入力、期待文、重点表記、重点読みまたは読み開始位置が変わった文は {fixture_changed} 件。",
        f"三指標が同じで、初回変換・確定結果・初回文節のいずれかが変わった文は {changed_but_same_score} 件。",
        "「選択可能」の悪化は自動文節を維持した実測での変化を示す。",
    ))
    lines.extend((
        "", "## 改修前の主因ごとの追跡", "",
        "同じIDの文を追跡し、再分類で主因だけが変わった文を全文一致に含めない。"
        "編集距離は期待文までの文字の追加・削除・置換の最小回数で、語義の正しさを直接示すものではない。"
        "全文一致と評価条件の変更はそれぞれ別に集計し、残りを編集距離で比較する。", "",
        "| 改修前の主因 | 対象 | 全文一致 | 距離減少 | 同じ距離 | 距離増加 | 条件変更 |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: |",
    ))
    for kind, counts in sorted(groups.items(), key=lambda entry: -entry[1]["total"]):
        lines.append(f"| {kind} | {counts['total']} | {counts['exact']} | {counts['closer']} | "
                     f"{counts['same']} | {counts['further']} | {counts['changed']} |")
    (output_dir / "comparison.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixtures", type=Path, default=ROOT / "Core/Tests/Fixtures/LongSentences.tsv",
                        help="fixture used for the current result and as a fallback for the baseline")
    parser.add_argument("--baseline", type=Path, default=ROOT / "build/long-sentences.tsv")
    parser.add_argument("--baseline-fixtures", type=Path, help="fixture revision used with the baseline")
    parser.add_argument("--current", type=Path, help="TSV from a new long-sentence measurement")
    parser.add_argument("--output-dir", type=Path, default=ANALYSIS_DIR)
    args = parser.parse_args()
    output_dir = args.output_dir.resolve()
    try:
        fixture = load_tsv(args.fixtures, FIXTURE_COLUMNS)
        baseline_fixture_path = args.baseline_fixtures
        baseline_fixture = load_tsv(baseline_fixture_path, FIXTURE_COLUMNS) if baseline_fixture_path else fixture
        baseline = analyze(baseline_fixture, load_tsv(args.baseline, RUN_COLUMNS), args.baseline)
        current = analyze(fixture, load_tsv(args.current, RUN_COLUMNS), args.current) if args.current else None
        if current is not None and baseline.keys() != current.keys():
            raise ValueError("基準と新実測のフィクスチャで ID の集合が一致しません")
        outputs = ("baseline-cases.tsv", "baseline-summary.md")
        if current:
            outputs += ("current-cases.tsv", "current-summary.md", "comparison.tsv", "comparison.md")
        input_paths = {path.resolve() for path in (args.fixtures, baseline_fixture_path, args.baseline, args.current) if path}
        if any((output_dir / name).resolve() in input_paths for name in outputs):
            raise ValueError("入力TSVと出力先が重なっています")
        output_dir.mkdir(parents=True, exist_ok=True)
        write_cases(output_dir / "baseline-cases.tsv", baseline)
        write_summary(output_dir / "baseline-summary.md", baseline, args.baseline, "baseline-cases.tsv")
        if current:
            write_cases(output_dir / "current-cases.tsv", current)
            write_summary(output_dir / "current-summary.md", current, args.current, "current-cases.tsv")
            write_comparison(output_dir, baseline, current, args.baseline.name, args.current.name)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(output_dir)


if __name__ == "__main__":
    main()
