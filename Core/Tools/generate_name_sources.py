#!/usr/bin/env python3
"""Generate standalone Japanese surname and given-name sources from two dictionaries.

Run this script with SudachiPy 0.7.0. The two input SHA-256 values pin the
specific SudachiDict Full and IPADIC name files reviewed for this generator.
No existing name list, user data, or application dictionary is an input.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
from importlib.metadata import version
from pathlib import Path
import unicodedata

from sudachipy import Dictionary


SUDACHI_SHA256 = "7c797531dea76f06b629fad39cb3a5bdb3a9e54c67ef3d9a869e61418426a7d1"
IPADIC_SHA256 = "792040c47410b60235af15ba84eb2771f035434e18bd3e22e84fa0968fbf2084"
EXPECTED_SUDACHIPY = "0.7.0"
ROLES = frozenset(("姓", "名"))
KATAKANA_START = ord("ァ")
KATAKANA_END = ord("ヶ")

# These exact reading/surface/role exceptions were requested for inclusion.
# An exception is emitted only when the same entry exists in SudachiDict.
REQUESTED = {
    ("さいとう", "斉藤", "姓"), ("さいとう", "斎藤", "姓"),
    ("さいとう", "齊藤", "姓"), ("さいとう", "齋藤", "姓"),
    ("たかはし", "高橋", "姓"), ("たかはし", "髙橋", "姓"),
    ("わたなべ", "渡辺", "姓"), ("わたなべ", "渡邊", "姓"),
    ("わたなべ", "渡邉", "姓"), ("たかなし", "小鳥遊", "姓"),
    ("ゆうき", "優希", "名"), ("ゆうき", "祐樹", "名"),
    ("ゆうき", "勇輝", "名"), ("あい", "愛", "姓"),
    ("あい", "愛", "名"), ("あい", "藍", "姓"),
    ("あい", "藍", "名"), ("あきさわ", "秋澤", "姓"),
    ("あいさか", "逢坂", "姓"),
}


def checked_file(path: Path, digest: str) -> Path:
    if not path.is_absolute():
        raise ValueError(f"Expected an absolute dictionary file: {path}")
    path = path.expanduser().resolve(strict=True)
    if not path.is_file():
        raise ValueError(f"Expected an absolute dictionary file: {path}")
    with path.open("rb") as stream:
        actual = hashlib.file_digest(stream, "sha256").hexdigest()
    if actual != digest:
        raise ValueError(f"Dictionary SHA-256 mismatch: {path} ({actual})")
    return path


def hiragana(reading: str) -> str | None:
    """Accept only full-width katakana letters and convert them literally."""
    if not reading or any(not KATAKANA_START <= ord(c) <= KATAKANA_END for c in reading):
        return None
    return "".join(chr(ord(c) - 0x60) for c in reading)


def is_name_surface(surface: str) -> bool:
    if not surface:
        return False
    has_kanji = False
    for char in surface:
        name = unicodedata.name(char, "")
        if name.startswith(("CJK UNIFIED IDEOGRAPH", "CJK COMPATIBILITY IDEOGRAPH")):
            has_kanji = True
        elif char in "々ヶヵノ" or "ぁ" <= char <= "ゖ" or "ゝ" <= char <= "ゟ":
            continue
        else:
            return False
    return has_kanji


def load_ipadic(path: Path) -> set[tuple[str, str, str]]:
    names: set[tuple[str, str, str]] = set()
    with path.open("r", encoding="euc_jp", newline="") as stream:
        for row in csv.reader(stream):
            if len(row) != 13 or row[4:7] != ["名詞", "固有名詞", "人名"]:
                continue
            role = row[7]
            reading = hiragana(row[11])
            surface = row[0]
            if role in ROLES and reading and is_name_surface(surface) and row[10] == surface:
                names.add((reading, surface, role))
    return names


def load_sudachi(path: Path, ipadic_names: set[tuple[str, str, str]]) -> tuple[set[tuple[str, str, str]], set[tuple[str, str, str]]]:
    common: set[tuple[str, str, str]] = set()
    requested: set[tuple[str, str, str]] = set()
    for entry in Dictionary(dict=str(path)).entries():
        pos = entry.part_of_speech()
        if pos[:3] != ("名詞", "固有名詞", "人名") or pos[3] not in ROLES:
            continue
        surface = entry.surface()
        reading = hiragana(entry.reading_form())
        if not reading or not is_name_surface(surface) or entry.dictionary_form() != surface:
            continue
        key = (reading, surface, pos[3])
        if key in ipadic_names:
            common.add(key)
        if key in REQUESTED:
            requested.add(key)
    return common, requested


def write_sources(output_dir: Path, names: set[tuple[str, str, str]]) -> tuple[int, int]:
    grouped: dict[tuple[str, str], set[str]] = {}
    for reading, surface, role in names:
        grouped.setdefault((reading, surface), set()).add(role)
    lines: dict[str, list[str]] = {"姓": [], "名": []}
    for (reading, surface), roles in sorted(grouped.items()):
        if roles == ROLES:
            kind, role = "姓", "姓・名"
        else:
            kind = role = next(iter(roles))
        lines[kind].append(f"{reading}\t{surface}\t人名\t{role}\n")
    output_dir.mkdir(parents=True, exist_ok=True)
    for kind in ("姓", "名"):
        (output_dir / f"ことのは帳・日本人名・{kind}.txt").write_text(
            "".join(lines[kind]), encoding="utf-8", newline=""
        )
    return len(lines["姓"]), len(lines["名"])


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sudachi-dic", required=True, type=Path, help="SudachiDict Full system.dic file")
    parser.add_argument("--ipadic-names", required=True, type=Path, help="IPADIC Noun.name.csv file in EUC-JP")
    parser.add_argument("--output-dir", required=True, type=Path, help="Directory for the two generated UTF-8 text files")
    args = parser.parse_args()
    if version("SudachiPy") != EXPECTED_SUDACHIPY:
        parser.error(f"SudachiPy {EXPECTED_SUDACHIPY} is required")
    try:
        sudachi = checked_file(args.sudachi_dic, SUDACHI_SHA256)
        ipadic = checked_file(args.ipadic_names, IPADIC_SHA256)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    ipadic_names = load_ipadic(ipadic)
    common, requested = load_sudachi(sudachi, ipadic_names)
    missing = REQUESTED - requested
    if missing:
        parser.error(f"Requested Sudachi entries are missing: {sorted(missing)}")
    surname_count, given_count = write_sources(args.output_dir, common | requested)
    print(
        f"IPADIC names: {len(ipadic_names)}; exact matches: {len(common)}; "
        f"requested entries: {len(requested)} ({len(requested - common)} additional)"
    )
    print(f"Generated surnames: {surname_count}; given names: {given_count}")


if __name__ == "__main__":
    main()
