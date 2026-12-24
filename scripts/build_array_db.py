#!/usr/bin/env python3
"""Build Database/array.limedb (行列30) from the .lime file of https://github.com/gontera/array30, folder LIME.

The rows keep the order of the file. The scores come from hanconvertv2.db, limited for each code as in build_tricode_db.py.

Usage: python3 scripts/build_array_db.py --date "2026-12-25 00:00:00 +0800"
"""

from __future__ import annotations

import argparse
import contextlib
import csv
import sqlite3
import tempfile
from pathlib import Path

import build_tricode_db as common

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SOURCE = ROOT / "Database/array30-regular-2026-1.11.lime"
DEFAULT_OUTPUT = ROOT / "Database/array.limedb"
HANCONVERT = ROOT / "LimeStudio/app/src/main/res/raw/hanconvertv2.db"
IM_SOURCE = f"廖明德 (行列輸入法), gontera (碼表), https://github.com/gontera/array30; {common.SCORE_CREDIT}"
# As in the other download files. The apps read the columns by name.
SCHEMA = """
    CREATE TABLE custom (
        _id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT, code3r TEXT, word TEXT, related TEXT,
        score INTEGER DEFAULT 0, basescore INTEGER DEFAULT 0
    );
    CREATE INDEX custom_idx_code ON custom(code);
    CREATE TABLE im (
        _id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT, title TEXT, desc TEXT, keyboard TEXT, disable BOOLEAN,
        selkey TEXT, endkey TEXT, spacestyle TEXT
    );
"""


def parse_source(path: Path) -> tuple[dict[str, str], list[tuple[str, str]]]:
    """The header has the lime-text-v2 form @name@|value, the rows are code, tab, word."""
    header: dict[str, str] = {}
    rows: list[tuple[str, str]] = []
    in_chardef = False
    for number, line in enumerate(path.read_text(encoding="utf-8-sig").splitlines(), 1):
        if line in ("%chardef begin", "%chardef end"):
            in_chardef = line.endswith("begin")
        elif not line or line.startswith("#"):
            continue
        elif in_chardef:
            fields = line.split("\t")
            if len(fields) != 2 or not all(fields) or line != line.strip() or fields[0] != fields[0].lower():
                raise ValueError(f"Line {number}: not a code, a tab and a word")
            rows.append((fields[0], fields[1]))
        else:
            name, value = next(csv.reader([line], delimiter="|", escapechar="\\", quoting=csv.QUOTE_NONE))
            header[name.strip("@")] = value
    if len(set(rows)) != len(rows):
        raise ValueError("The file has the same row two times")
    return header, rows


def build_inner_db(db_path: Path, header: dict[str, str], rows: list[tuple[str, str]], scores: dict[str, int],
                   date: str) -> None:
    metadata = [
        ("source", IM_SOURCE),
        ("version", header["version"]),
        ("name", header["cname"]),
        ("amount", str(len(rows))),
        ("import", date),
        *((title, header[title]) for title in ("selkey", "endkey", "spacestyle", "imkeys", "imkeynames")),
    ]
    with contextlib.closing(sqlite3.connect(db_path)) as db:
        db.executescript(SCHEMA)
        db.executemany(
            "INSERT INTO custom (code, code3r, word, basescore) VALUES (?, '', ?, ?)",
            [(code, word, score) for (code, word), score in zip(rows, common.ordered_basescores(rows, scores))])
        db.executemany("INSERT INTO im (code, title, desc) VALUES ('array', ?, ?)", metadata)
        db.execute("INSERT INTO im (code, title, desc, keyboard) VALUES ('array', 'keyboard', '行列+數字列鍵盤', 'arraynum')")
        db.commit()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--hanconvert-db", type=Path, default=HANCONVERT)
    parser.add_argument("--date", required=True, help="the 'import' row, for example '2026-12-25 00:00:00 +0800'")
    args = parser.parse_args()
    header, rows = parse_source(args.source)
    scores = common.lookup_basescores(rows, args.hanconvert_db)
    with tempfile.TemporaryDirectory() as folder:
        db_path = Path(folder) / "array.db"
        build_inner_db(db_path, header, rows, scores, args.date)
        common.zip_limedb(db_path, str(args.out), "array.db", args.date)
    print(f"Built {args.out}: {len(rows)} rows, {args.out.stat().st_size} bytes")


if __name__ == "__main__":
    main()
