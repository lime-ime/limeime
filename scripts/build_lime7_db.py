#!/usr/bin/env python3
"""Build cj.limedb, array.limedb and phonetic.limedb of LIME 7 from the common tables of DIME and LIME.

A common table is a text file with one row in each line: code, tab, word, tab, basescore, in the order of _id.
The table old_rows has the pairs of code and word that a supplied table of LIME had before, and that the new table does not
have. With it, an update in the app can tell a row of the user from an old supplied row. The folder of --old-rows has one
file for each table: code, tab, word, sorted. scripts/list_old_rows.py makes them from the git history. The table is only
for the update and is not in lime.db.

DIME can give new scores with the same rows. Then only versions.tsv in Database/lime7 changes: table, tab, version, tab,
SHA-256 of "code tab word tab basescore line-feed". The values below stay, and they prove that the rows and the order of
_id are the same. The script stops, and writes no file, if a value differs, or if a basescore rises inside a code.
The tables have the columns of lime.db of DIME. LIME 6 loads the files in Database, so these files have their own folder.

Usage: python3 scripts/build_lime7_db.py --tables FOLDER --old-rows FOLDER
"""

from __future__ import annotations

import argparse
import contextlib
import hashlib
import re
import sqlite3
import tempfile
from dataclasses import dataclass
from pathlib import Path

import build_tricode_db as common

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_OUTPUT = ROOT / "Database/lime7"
VERSIONS = DEFAULT_OUTPUT / "versions.tsv"
# A change of the date changes the files, so it is fixed.
DATE = "2026-12-25 00:00:00 +0800"
Row = tuple[str, str, int]


@dataclass(frozen=True)
class Table:
    name: str
    source_file: str
    count: int
    words_sha256: str     # code TAB word LF, in the order of _id
    old_rows_sha256: str  # code TAB word LF
    info: tuple[tuple[str, str], ...]
    keyboard: tuple[str, str]  # name and code


TABLES = (
    Table("cj", "cangjie-common-table.tsv", 119_087,
          "f6bfcd89c945768c141e5432523d04556bc8fbc11e9b5746902bd019492827f3",
          "130fc9d692efc041bdb469124bcb001dcad5dd1e5f96f24e13936a6d8ba17e6a",
          (("source", "https://github.com/Arthurmcarthur/Cangjie3-Plus, libcangjie, Cangjie5, Unihan, CNS11643, LIME"),
           ("name", "倉頡輸入法")),
          ("倉頡輸入法鍵盤", "cj")),
    Table("array", "array-common-table.tsv", 32_851,
          "2f8b3c1e0509c29e4b65fd2316dc35134685f8acde25b63ee39da2147cb16571",
          "1fb011f154fe163b2d14b70cce27e9e99faa70cfbbe2dc5f702d16aff0b69c8d",
          (("source", "https://github.com/gontera/array30"),
           ("name", "行列30"),
           ("selkey", "1234567890"),
           ("endkey", "1234567890"),
           ("spacestyle", "2"),
           ("imkeys", "abcdefghijklmnopqrstuvwxyz./;,"),
           ("imkeynames", "1-|5⇣|3⇣|3-|3⇡|4-|5-|6-|8⇡|7-|8-|9-|7⇣|6⇣|9⇡|0⇡|1⇡|4⇡|2-|5⇡|7⇡|4⇣|2⇡|2⇣|6⇡|1⇣|9⇣|0⇣|0-|8⇣")),
          ("行列+數字列鍵盤", "arraynum")),
    Table("phonetic", "phonetic-common-table.tsv", 97_925,
          "c8bfdd1fa22f7b4452f2a0d83cb0c09a686237b333992308691a04d2939f705d",
          "496f4bcd4753c06bb6eedbe2cb1d288f9fe07dfedba3a19b07debf8e439d3645",
          (("source", "https://github.com/openvanilla/openvanilla"),
           ("name", "注音輸入法"),
           ("selkey", "123456789"),
           ("endkey", "3467'[]\\=<>?:\"{}|~!@#$%^&*()_+"),
           ("imkeys", ",-./0123456789;abcdefghijklmnopqrstuvwxyz'[]\\=<>?:\"{}|~!@#$%^&*()_+"),
           ("imkeynames", "ㄝ|ㄦ|ㄡ|ㄥ|ㄢ|ㄅ|ㄉ|ˇ|ˋ|ㄓ|ˊ|˙|ㄚ|ㄞ|ㄤ|ㄇ|ㄖ|ㄏ|ㄎ|ㄍ|ㄑ|ㄕ|ㄘ|ㄛ|ㄨ|ㄜ|ㄠ|ㄩ|ㄙ|ㄟ|ㄣ|ㄆ|ㄐ|ㄋ|ㄔ|ㄧ|ㄒ|ㄊ|ㄌ|ㄗ|ㄈ"
                          "|、|「|」|＼|＝|，|。|？|：|；|『|』|│|～|！|＠|＃|＄|％|︿|＆|＊|（|）|－|＋")),
          ("注音輸入法鍵盤", "phonetic")),
)


def sha256_of_words(rows: list[Row]) -> str:
    return hashlib.sha256("".join(f"{code}\t{word}\n" for code, word, _ in rows).encode()).hexdigest()


def sha256_of_scores(rows: list[Row]) -> str:
    return hashlib.sha256("".join(f"{code}\t{word}\t{score}\n" for code, word, score in rows).encode()).hexdigest()


def toneless(code: str) -> str:
    """The column code3r of 注音: input without tones is searched with it."""
    return re.sub("[3467 ]", "", code)


def read_versions(path: Path) -> dict[str, tuple[str, str]]:
    """The version of each table, as in DIME, and the SHA-256 with the scores."""
    lines = [line.split("\t") for line in path.read_text(encoding="utf-8").splitlines()]
    if [len(line) for line in lines] != [3] * len(TABLES) or {line[0] for line in lines} != {table.name for table in TABLES}:
        raise ValueError(f"{path.name}: not a table, a version and a SHA-256 for each table")
    return {name: (version, scores) for name, version, scores in lines}


def read_rows(path: Path, table: Table) -> list[Row]:
    rows: list[Row] = []
    for number, line in enumerate(path.read_bytes().decode("utf-8").removesuffix("\n").split("\n"), 1):
        fields = line.split("\t")
        if len(fields) != 3 or not fields[0] or not fields[1]:
            raise ValueError(f"{path.name}, line {number}: not a code, a word and a basescore")
        rows.append((fields[0], fields[1], int(fields[2])))
    if len(rows) != table.count:
        raise ValueError(f"{path.name}: {len(rows)} rows, expected {table.count}")
    if sha256_of_words(rows) != table.words_sha256:
        raise ValueError(f"{path.name}: the rows or their order differ (SHA-256 of code and word)")
    last: dict[str, int] = {}
    for code, word, score in rows:
        if score > last.get(code, score):
            raise ValueError(f"{path.name}: the basescore rises inside the code {code} at {word}")
        last[code] = score
    return rows


def read_old_rows(path: Path, table: Table) -> list[tuple[str, str]]:
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != table.old_rows_sha256:
        raise ValueError(f"{path}: the SHA-256 differs")
    return [tuple(line.split("\t")) for line in data.decode("utf-8").removesuffix("\n").split("\n")]


def build_inner_db(db_path: Path, table: Table, version: str, rows: list[Row], old_rows: list[tuple[str, str]], date: str) -> None:
    name = table.name
    with contextlib.closing(sqlite3.connect(db_path)) as db:
        db.executescript(f"""
            CREATE TABLE [{name}](_id INTEGER PRIMARY KEY AUTOINCREMENT, code text, code3r text, word text, related text, score integer, basescore integer);
            CREATE TABLE im(_id INTEGER PRIMARY KEY AUTOINCREMENT, code text, title text, desc text, keyboard TEXT,
                disable boolean, selkey TEXT, endkey TEXT, spacestyle TEXT);
            CREATE TABLE old_rows(code TEXT NOT NULL, word TEXT NOT NULL, PRIMARY KEY(code, word)) WITHOUT ROWID;
        """)
        db.executemany(
            f"INSERT INTO [{name}] (code, code3r, word, score, basescore) VALUES (?, ?, ?, 0, ?)",
            ((code, toneless(code) if name == "phonetic" else None, word, score) for code, word, score in rows))
        db.execute(f"CREATE INDEX [{name}_idx_code] ON [{name}](code)")
        if name == "phonetic":
            db.execute("CREATE INDEX phonetic_idx_code3r ON phonetic(code3r)")
        db.executemany("INSERT INTO old_rows VALUES (?, ?)", old_rows)
        info = [*table.info, ("version", version), ("amount", str(len(rows))), ("import", date)]
        db.executemany("INSERT INTO im (code, title, desc) VALUES (?, ?, ?)", ((name, *row) for row in info))
        db.execute("INSERT INTO im (code, title, desc, keyboard) VALUES (?, 'keyboard', ?, ?)", (name, *table.keyboard))
        db.commit()


def build(tables_folder: Path, old_rows_folder: Path, versions_file: Path, output: Path, date: str = DATE) -> list[Path]:
    # All files are read and checked before the first one is written.
    versions = read_versions(versions_file)
    checked = [(table, read_rows(tables_folder / table.source_file, table),
                read_old_rows(old_rows_folder / f"{table.name}.tsv", table)) for table in TABLES]
    for table, rows, _ in checked:
        if sha256_of_scores(rows) != versions[table.name][1]:
            raise ValueError(f"{table.source_file}: the SHA-256 with the basescore is {sha256_of_scores(rows)}, "
                             f"but {versions_file.name} has {versions[table.name][1]}")
    files = []
    with tempfile.TemporaryDirectory() as folder:
        for table, rows, old_rows in checked:
            db_path = Path(folder) / f"{table.name}.db"
            build_inner_db(db_path, table, versions[table.name][0], rows, old_rows, date)
            files.append(output / f"{table.name}.limedb")
            common.zip_limedb(db_path, str(files[-1]), db_path.name, date)
    return files


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--tables", type=Path, required=True, help="the folder with the three common tables")
    parser.add_argument("--old-rows", type=Path, required=True, help="the folder with the lists for old_rows")
    parser.add_argument("--versions", type=Path, default=VERSIONS)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--date", default=DATE, help="the 'import' row")
    parser.add_argument("--dime", type=Path, help="lime.db of DIME for the other input tables; else it is downloaded")
    args = parser.parse_args()
    build(args.tables, args.old_rows, args.versions, args.out, args.date)
    import add_lime7_input_tables
    add_lime7_input_tables.main([str(args.dime)] if args.dime else [], args.out)
    for path in (args.out / f"{table.name}.limedb" for table in TABLES):
        print(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}  {path.stat().st_size} bytes")


if __name__ == "__main__":
    main()
