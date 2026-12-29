#!/usr/bin/env python3
"""Merge reviewed names and original technical terms into the bundled LOUDS dictionary."""

from __future__ import annotations

import argparse
from collections import defaultdict
from dataclasses import dataclass
import filecmp
import hashlib
import os
from pathlib import Path
import re
import shutil
import struct
import tempfile


SHARD_SIZE = 2048
COUNT = struct.Struct("<H")
OFFSET = struct.Struct("<I")
ROW = struct.Struct("<HHHf")
LOUDS_WORD = struct.Struct("<Q")
EMPTY_GROUP = COUNT.pack(0)
NAME_FILES = {
    "姓": (11200, {"姓": (1290,), "姓・名": (1290, 1291)}),
    "名": (16271, {"名": (1291,)}),
}
# Keep the reviewed four-column name lists fixed. A changed surface could
# otherwise carry a profile or URL into both the compiled and copied resources.
NAME_SHA256 = {
    "姓": "51ecdaffd198c649968b53241f82d4f0a5f233fc2a12fd9fba6b7f1b7afc3ba4",
    "名": "e64ae6fe1e141fc07531f6a8940e17171515db3db35f30337530c2e0dee127c9",
}
LICENSE_FILES = {
    "Apache-2.0.txt", "SudachiDict-LEGAL.txt", "IPADIC-COPYING",
    "azooKey_dictionary_storage-LICENSE.txt", "出典.md", "同梱時の変更.md",
}
# These two distributed descriptions were reviewed without person-specific
# references. Recheck any edit before shipping it in the copied resource.
REVIEWED_DOCUMENT_SHA256 = {
    "出典.md": "f9d27132cd722e91848c1f975ffd18ec478d6ac843a3f77992479aed9376cc04",
    "同梱時の変更.md": "176b4415eaf120df4f55ec8aaf7a906098b4880affd645df67ccd9b8819083ff",
}
NAME_VALUES = {
    1290: (344, -12.0),
    1291: (370, -13.0),
}
HIRAGANA_TO_KATAKANA = str.maketrans(
    {code: code + 0x60 for code in range(0x3041, 0x3097)}
)


@dataclass(frozen=True)
class Name:
    ruby: bytes
    word: bytes
    path: bytes
    classes: tuple[int, ...]


@dataclass(frozen=True)
class Term:
    ruby: bytes
    word: bytes
    path: bytes
    classes: tuple[int, ...] = (1285,)
    mid: int = 45
    score: float = -11.0


def load_terms(source: Path, dictionary: Path) -> dict[str, list[Term]]:
    """Merge the reviewed term lists without changing existing dictionary weights."""
    filenames = ("control_terms.tsv", "compounds.tsv")
    if (source.is_symlink() or not source.is_dir()
        or {entry.name for entry in source.iterdir()} != set(filenames)):
        raise ValueError("Invalid TechnicalTerms resource directory")
    alphabet = (dictionary / "louds/charID.chid").read_text(encoding="utf-8")
    char_ids = {char: index for index, char in enumerate(alphabet)}
    groups: dict[str, list[Term]] = defaultdict(list)
    seen: set[tuple[str, str]] = set()
    for filename in filenames:
        file = source / filename
        if file.is_symlink() or not file.is_file():
            raise ValueError("Invalid technical vocabulary resource")
        lines = file.read_text(encoding="utf-8").splitlines()
        if not lines or lines[0] != "reading\tword":
            raise ValueError("TechnicalTerms must start with reading and word columns")
        for line_number, line in enumerate(lines[1:], 2):
            fields = line.split("\t")
            if len(fields) != 2:
                raise ValueError(f"{file.name}:{line_number}: expected two columns")
            reading, word = fields
            if (not re.fullmatch(r"[ぁ-ゖー]+", reading)
                or not re.fullmatch(r"[一-龯々ぁ-ゖァ-ヴー・]+", word)
                or (reading, word) in seen):
                raise ValueError(f"{file.name}:{line_number}: invalid or duplicate technical term")
            seen.add((reading, word))
            katakana = reading.translate(HIRAGANA_TO_KATAKANA)
            try:
                path = bytes(char_ids[char] for char in katakana)
            except KeyError as error:
                raise ValueError(f"{file.name}:{line_number}: unknown reading character {error}") from error
            utf16 = struct.iter_unpack("<H", katakana[0].encode("utf-16-le"))
            identifier = "[" + "_".join(f"{unit:04X}" for (unit,) in utf16) + "]"
            term = Term(katakana.encode("utf-8"), word.encode("utf-8"), path,
                        score=-8.0 if filename == "compounds.tsv" else -11.0)
            groups[identifier].append(term)
    if not seen:
        raise ValueError("TechnicalTerms has no entries")
    return groups


def validate_sources(source: Path) -> None:
    """Reject anything that SwiftPM's JapaneseNames resource copy would include."""
    expected_names = {f"ことのは帳・日本人名・{kind}.txt" for kind in NAME_FILES}
    expected_root = expected_names | {"出典とライセンス"}
    if {entry.name for entry in source.iterdir()} != expected_root:
        raise ValueError("Unexpected or missing JapaneseNames resource")
    licenses = source / "出典とライセンス"
    if licenses.is_symlink() or not licenses.is_dir():
        raise ValueError("Invalid JapaneseNames license directory")
    if {entry.name for entry in licenses.iterdir()} != LICENSE_FILES:
        raise ValueError("Unexpected or missing JapaneseNames license resource")
    for folder, names in ((source, expected_names), (licenses, LICENSE_FILES)):
        if any((folder / name).is_symlink() or not (folder / name).is_file() for name in names):
            raise ValueError("Invalid JapaneseNames resource file")
    for kind, digest in NAME_SHA256.items():
        file = source / f"ことのは帳・日本人名・{kind}.txt"
        if hashlib.sha256(file.read_bytes()).hexdigest() != digest:
            raise ValueError(f"{file.name}: name records differ from the reviewed source")
    for name, digest in REVIEWED_DOCUMENT_SHA256.items():
        file = licenses / name
        if hashlib.sha256(file.read_bytes()).hexdigest() != digest:
            raise ValueError(f"{name}: document differs from the reviewed source")


def load_names(source: Path, dictionary: Path) -> dict[str, list[Name]]:
    validate_sources(source)
    alphabet = (dictionary / "louds/charID.chid").read_text(encoding="utf-8")
    if len(alphabet) != len(set(alphabet)) or len(alphabet) > 256:
        raise ValueError("Invalid dictionary character ID table")
    char_ids = {char: index for index, char in enumerate(alphabet)}
    groups = defaultdict(list)
    seen = set()
    for kind, (expected_count, classes) in NAME_FILES.items():
        file = source / f"ことのは帳・日本人名・{kind}.txt"
        lines = file.read_bytes().splitlines()
        if len(lines) != expected_count:
            raise ValueError(f"{file.name}: expected {expected_count} names, found {len(lines)}")
        for line_number, line in enumerate(lines, 1):
            reading, word, category, role = line.split(b"\t")
            role = role.decode("utf-8")
            if category != "人名".encode("utf-8") or role not in classes or not word:
                raise ValueError(f"{file.name}:{line_number}: Invalid name record")
            # Keep word bytes unchanged, including ideographs such as 塚 and 塚.
            word.decode("utf-8")
            katakana = reading.decode("utf-8").translate(HIRAGANA_TO_KATAKANA)
            ruby = katakana.encode("utf-8")
            try:
                path = bytes(char_ids[char] for char in katakana)
            except KeyError as error:
                raise ValueError(f"{file.name}:{line_number}: Unknown reading character {error}") from error
            if not path or (ruby, word) in seen:
                raise ValueError(f"{file.name}:{line_number}: Empty reading or duplicate name")
            seen.add((ruby, word))
            utf16 = struct.iter_unpack("<H", katakana[0].encode("utf-16-le"))
            identifier = "[" + "_".join(f"{unit:04X}" for (unit,) in utf16) + "]"
            groups[identifier].append(Name(ruby, word, path, classes[role]))
    return groups


@dataclass
class Trie:
    labels: bytearray
    children: list[dict[int, int]]
    groups: list[bytes]

    def find(self, path: bytes) -> int | None:
        node = 1
        for label in path:
            child = self.children[node].get(label)
            if child is None:
                return None
            node = child
        return node

    def insert(self, path: bytes) -> int:
        node = 1
        for label in path:
            children = self.children[node]
            if label not in children:
                children[label] = len(self.labels)
                self.labels.append(label)
                self.children.append({})
                self.groups.append(EMPTY_GROUP)
            node = children[label]
        return node

    def paths(self) -> list[bytes]:
        paths = [b""] * len(self.labels)
        for node, children in enumerate(self.children[1:], 1):
            for label, child in children.items():
                paths[child] = paths[node] + bytes([label])
        return paths


def read_shard(file: Path) -> list[bytes]:
    data = file.read_bytes()
    header_end = COUNT.size + SHARD_SIZE * OFFSET.size
    if len(data) < header_end or COUNT.unpack_from(data)[0] != SHARD_SIZE:
        raise ValueError(f"{file.name}: invalid loudstxt3 offset table")
    offsets = [offset for (offset,) in OFFSET.iter_unpack(data[COUNT.size:header_end])]
    offsets.append(len(data))
    if offsets[0] != header_end or any(
        end - start < COUNT.size for start, end in zip(offsets, offsets[1:])
    ):
        raise ValueError(f"{file.name}: invalid loudstxt3 offsets")
    return [data[start:end] for start, end in zip(offsets, offsets[1:])]


def read_trie(folder: Path, identifier: str) -> Trie:
    labels = bytearray((folder / f"{identifier}.loudschars2").read_bytes())
    words = LOUDS_WORD.iter_unpack((folder / f"{identifier}.louds").read_bytes())
    bits = "".join(f"{word:064b}" for (word,) in words)
    degrees = bits.split("0", len(labels))
    if (
        len(degrees) != len(labels) + 1
        or len(degrees[-1]) >= 64
        or "0" in degrees[-1]
        or labels[:2] != b"\0\0"
        or degrees[0] != "1"
        or degrees[1] != "1"
    ):
        raise ValueError(f"{identifier}: invalid LOUDS header or padding")
    children = []
    next_child = 1
    for node, degree in enumerate(degrees[:-1]):
        end = next_child + len(degree)
        if node >= next_child or end > len(labels):
            raise ValueError(f"{identifier}: invalid LOUDS edge")
        edges = {labels[child]: child for child in range(next_child, end)}
        if len(edges) != len(degree):
            raise ValueError(f"{identifier}: duplicate LOUDS edge")
        children.append(edges)
        next_child = end
    if next_child != len(labels):
        raise ValueError(f"{identifier}: invalid LOUDS node count")
    groups = []
    for start in range(0, len(labels), SHARD_SIZE):
        groups.extend(read_shard(folder / f"{identifier}{start // SHARD_SIZE}.loudstxt3"))
    if any(group != EMPTY_GROUP for group in groups[len(labels):]):
        raise ValueError(f"{identifier}: payload outside the LOUDS tree")
    return Trie(labels, children, groups[:len(labels)])


def read_group(group: bytes) -> tuple[bytes, list[bytes], list[bytes]]:
    count = COUNT.unpack_from(group)[0]
    if count == 0 and group == EMPTY_GROUP:
        return b"", [], []
    text_start = COUNT.size + count * ROW.size
    ruby, *words = group[text_start:].split(b"\t")
    if not ruby or len(words) != count:
        raise ValueError("Invalid loudstxt3 candidate group")
    rows = [group[at:at + ROW.size] for at in range(COUNT.size, text_start, ROW.size)]
    return ruby, rows, words


def name_classes(ruby: bytes, rows: list[bytes], words: list[bytes]) -> dict[bytes, set[int]]:
    classes = defaultdict(set)
    for row, word in zip(rows, words):
        left, right, _, _ = ROW.unpack(row)
        if left == right:
            classes[word or ruby].add(left)
    return classes


def merge_names(trie: Trie, names: list[Name | Term]) -> tuple[int, int, int]:
    existing_words = existing_complete = added_rows = 0
    by_path = defaultdict(list)
    for name in names:
        by_path[name.path].append(name)
    for path, entries in by_path.items():
        index = trie.insert(path)
        ruby, rows, words = read_group(trie.groups[index])
        if not rows:
            ruby = entries[0].ruby
        if any(name.ruby != ruby for name in entries):
            raise ValueError(f"loudstxt3 reading does not match LOUDS path: {ruby!r}")
        classes = name_classes(ruby, rows, words)
        existing_surfaces = {word or ruby for word in words}
        for name in entries:
            existing_words += name.word in existing_surfaces
            missing = [cid for cid in name.classes if cid not in classes[name.word]]
            existing_complete += not missing
            for cid in missing:
                mid, score = (name.mid, name.score) if isinstance(name, Term) else NAME_VALUES[cid]
                rows.append(ROW.pack(cid, cid, mid, score))
                words.append(b"" if name.word == ruby else name.word)
            added_rows += len(missing)
        # Existing row metadata and surface fields retain their bytes and order.
        trie.groups[index] = COUNT.pack(len(rows)) + b"".join(rows) + b"\t".join([ruby] + words)
    return existing_words, existing_complete, added_rows


def write_trie(folder: Path, identifier: str, trie: Trie) -> None:
    # Node IDs follow breadth-first order; the fake super-root at 0 has root 1.
    order = [0]
    bits = []
    for node in order:
        children = trie.children[node]
        bits.append("1" * len(children) + "0")
        order.extend(children[label] for label in sorted(children))
    bit_string = "".join(bits)
    bit_string += "1" * (-len(bit_string) % 64)
    (folder / f"{identifier}.louds").write_bytes(b"".join(
        LOUDS_WORD.pack(int(bit_string[start:start + 64], 2))
        for start in range(0, len(bit_string), 64)
    ))
    (folder / f"{identifier}.loudschars2").write_bytes(bytes(trie.labels[node] for node in order))
    for start in range(0, len(order), SHARD_SIZE):
        groups = [trie.groups[node] for node in order[start:start + SHARD_SIZE]]
        groups.extend([EMPTY_GROUP] * (SHARD_SIZE - len(groups)))
        offset = COUNT.size + SHARD_SIZE * OFFSET.size
        header = bytearray(COUNT.pack(SHARD_SIZE))
        for group in groups:
            header.extend(OFFSET.pack(offset))
            offset += len(group)
        (folder / f"{identifier}{start // SHARD_SIZE}.loudstxt3").write_bytes(
            header + b"".join(groups)
        )


def verify_names(trie: Trie, names: list[Name | Term]) -> None:
    for name in names:
        node = trie.find(name.path)
        if node is None:
            raise ValueError(f"Missing LOUDS path: {name.ruby.decode('utf-8')}")
        ruby, rows, words = read_group(trie.groups[node])
        if ruby != name.ruby or not set(name.classes) <= name_classes(ruby, rows, words)[name.word]:
            raise ValueError(f"Missing dictionary name: {name.ruby.decode('utf-8')} {name.word.decode('utf-8')}")


def verify_original(
    original_paths: list[bytes], original_groups: list[bytes], result: Trie
) -> None:
    # Check every original node, including prefixes without candidate rows.
    for original_node, (path, previous_group) in enumerate(zip(original_paths, original_groups)):
        result_node = result.find(path) if original_node > 1 else original_node
        if result_node is None:
            raise ValueError(f"Lost an original LOUDS path: {path!r}")
        group = result.groups[result_node]
        if group == previous_group or previous_group == EMPTY_GROUP:
            continue
        old_ruby, old_rows, old_words = read_group(previous_group)
        ruby, rows, words = read_group(group)
        if ruby != old_ruby or rows[:len(old_rows)] != old_rows or words[:len(old_words)] != old_words:
            raise ValueError(f"Changed an original dictionary row: {old_ruby!r}")


def publish(stage: Path, output: Path) -> None:
    # Stage within the Xcode script's declared output directory. Replace each
    # file only after the complete dictionary has been generated and checked.
    for directory, folders, files in os.walk(stage):
        destination = output / Path(directory).relative_to(stage)
        destination.mkdir(exist_ok=True)
        for folder in folders:
            if (destination / folder).is_symlink():
                raise ValueError(f"Unexpected symlink in dictionary output: {destination / folder}")
        for file in files:
            os.replace(Path(directory) / file, destination / file)
        if destination != output:
            for stale in set(os.listdir(destination)) - set(folders) - set(files):
                path = destination / stale
                if path.is_file() or path.is_symlink():
                    path.unlink()


def build(base: Path, source: Path, output: Path, terms_source: Path | None = None) -> None:
    if any(
        output == path or path in output.parents or output in path.parents
        for path in (base, source, terms_source) if path is not None
    ):
        raise ValueError("The output dictionary must be separate from the input directories")
    names = load_names(source, base)
    terms = load_terms(terms_source, base) if terms_source is not None else {}
    entries: dict[str, list[Name | Term]] = defaultdict(list)
    for source_groups in (names, terms):
        for identifier, group in source_groups.items():
            entries[identifier].extend(group)
    output.mkdir(parents=True, exist_ok=True)
    words = complete = added = 0
    with tempfile.TemporaryDirectory(prefix=".names-", dir=output) as work:
        stage = Path(work) / "Dictionary"
        louds = base / "louds"
        # Copy everything except the actual tries and payload shards to rebuild.
        # Use literal identifier prefixes because bracketed names are glob syntax.
        rewritten = tuple(f"{identifier}." for identifier in entries)
        payloads = tuple(entries)

        def ignore(directory: str, files: list[str]) -> list[str]:
            if Path(directory) != louds:
                return []
            return [
                file for file in files if
                file.startswith(rewritten) and file.endswith((".louds", ".loudschars2"))
                or file.startswith(payloads) and file.endswith(".loudstxt3")
            ]

        shutil.copytree(base, stage, ignore=ignore)
        for directory, _, files in os.walk(base):
            original = Path(directory)
            copied = stage / original.relative_to(base)
            skipped = set(ignore(directory, files))
            for file in set(files) - skipped:
                if not filecmp.cmp(original / file, copied / file, shallow=False):
                    raise ValueError(f"Changed an original dictionary file: {original / file}")

        for identifier, group in sorted(entries.items()):
            trie = read_trie(louds, identifier)
            original_paths = trie.paths()
            original_groups = trie.groups.copy()
            word_count, complete_count, added_count = merge_names(trie, group)
            words += word_count
            complete += complete_count
            added += added_count
            write_trie(stage / "louds", identifier, trie)
            result = read_trie(stage / "louds", identifier)
            verify_names(result, group)
            verify_original(original_paths, original_groups, result)

        publish(stage, output)
    print(f"Verified {sum(map(len, names.values())):,} dictionary names in {len(names)} LOUDS tries.")
    if terms:
        print(f"Verified {sum(map(len, terms.values())):,} technical terms in {len(terms)} LOUDS tries.")
    print(f"Existing reading and spelling: {words:,} ({complete:,} with all required name classes).")
    print(f"Added reading and spelling: {sum(map(len, entries.values())) - words:,}. Added rows: {added:,}.")


def main() -> None:
    parser = argparse.ArgumentParser(
        description=__doc__,
        usage="%(prog)s [--terms TERMS] BASE NAMES OUTPUT | %(prog)s [--terms TERMS] --verify NAMES OUTPUT",
    )
    parser.add_argument("--verify", action="store_true", help="Verify all source names in an existing dictionary.")
    parser.add_argument("--terms", type=Path, help="Original technical-term resource directory.")
    parser.add_argument("paths", metavar="PATH", type=Path, nargs="+")
    args = parser.parse_args()
    if len(args.paths) != (2 if args.verify else 3):
        parser.error("Wrong number of paths")
    paths = [path.resolve() for path in args.paths]
    terms_source = args.terms.resolve() if args.terms else None
    try:
        if args.verify:
            source, output = paths
            names = load_names(source, output)
            terms = load_terms(terms_source, output) if terms_source is not None else {}
            entries: dict[str, list[Name | Term]] = defaultdict(list)
            for source_groups in (names, terms):
                for identifier, group in source_groups.items():
                    entries[identifier].extend(group)
            for identifier, group in sorted(entries.items()):
                verify_names(read_trie(output / "louds", identifier), group)
            print(f"Verified {sum(map(len, names.values())):,} dictionary names in {len(names)} LOUDS tries.")
            if terms:
                print(f"Verified {sum(map(len, terms.values())):,} technical terms in {len(terms)} LOUDS tries.")
        else:
            build(*paths, terms_source)
    except (ValueError, OSError, struct.error) as error:
        parser.exit(1, f"{parser.prog}: {error}\n")


if __name__ == "__main__":
    main()
