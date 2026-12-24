#!/usr/bin/env python3
"""Build hanconvertv2.db, the 繁簡 table and the character scores of LIME, from one text file.

  build_hanconvert_db.py SOURCE.txt [--output FILE]

SOURCE is UTF-8 with three fields between tabs. Lines that begin with "# " and empty lines are ignored.

  TCSC   發   发        繁 to 簡
  SCTC   发   發        簡 to 繁
  SCORE  的   310665    how often the character is used, a whole number

The same SOURCE gives the same bytes. The app looks up one UTF-16 unit at a time, so a source character outside the
BMP can never be converted. Such a row is left out, unless it has a score. (Without a score, a row would change the base
score of the character in an import from 1 to 0.)
"""
import argparse
import os
import sqlite3
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "LimeStudio/app/src/main/res/raw/hanconvertv2.db"
USER_VERSION = 59  # DATABASE_VERSION in LimeHanConverter.java
SCHEMA = (
    ("table", "SCTC", "CREATE TABLE SCTC (code, word)"),
    ("table", "TCSC", 'CREATE TABLE "TCSC" (\r\n"code"  ,\r\n"word"  ,\r\n"score"  \r\n)'),
    ("index", "SCTC_code", "CREATE INDEX SCTC_code ON SCTC(code ASC)"),
    ("index", "TCSC_code", 'CREATE INDEX "TCSC_code"\r\nON "TCSC" ("code" ASC)'),
)
# The version of SQLite that wrote the file, at byte 96. A fixed number, so that each SQLite gives the same bytes.
WRITER = (3008006).to_bytes(4, "big")


class SourceError(Exception):
    pass


def outside_bmp(character):
    return ord(character) > 0xFFFF


def check_character(text):
    if len(text) != 1:
        raise SourceError(f"{text!r} is not one character")
    point = ord(text)
    if point < 0x80 or 0xD800 <= point <= 0xF8FF or 0xF0000 <= point or not text.isprintable():
        raise SourceError(f"U+{point:04X} is no character of a table")
    return text


def parse(lines):
    """Returns {"TCSC": {code: word}, "SCTC": {code: word}, "SCORE": {code: number}}."""
    tables = {"TCSC": {}, "SCTC": {}, "SCORE": {}}
    for number, line in enumerate(lines, 1):
        line = line.rstrip("\r\n")
        if not line or line == "#" or line.startswith("# "):
            continue
        try:
            fields = line.split("\t")
            if len(fields) != 3 or fields[0] not in tables:
                raise SourceError("a line needs TCSC, SCTC or SCORE and two fields")
            kind, code, value = fields
            check_character(code)
            if code in tables[kind]:
                raise SourceError(f"{code} is there twice")
            if kind == "SCORE":
                if not (value.isascii() and value.isdigit()) or int(value) > 0x7FFFFFFF:
                    raise SourceError(f"{value!r} is not a whole number")
                value = int(value)
            else:
                check_character(value)
                if code == value:
                    raise SourceError(f"{code} does not change")
                if outside_bmp(value) and not outside_bmp(code):
                    raise SourceError(f"{code} gives U+{ord(value):X}, which many phones cannot show")
            tables[kind][code] = value
        except SourceError as error:
            raise SourceError(f"line {number}: {error}") from None
    for kind, rows in tables.items():
        if not rows:
            raise SourceError(f"there is no {kind} line")
    return tables


def rows_of(tables):
    """The rows as in the file since 2014: TCSC by score, the highest first, SCTC by code number."""
    to_simplified, scores = tables["TCSC"], tables["SCORE"]
    codes = {code for code in to_simplified if not outside_bmp(code)} | {code for code in scores if scores[code]}
    tcsc = [(code, to_simplified.get(code, code), scores.get(code, 0))
            for code in sorted(codes, key=lambda code: (-scores.get(code, 0), code))]
    return tcsc, sorted(row for row in tables["SCTC"].items() if not outside_bmp(row[0]))


def build(tables, output):
    tcsc, sctc = rows_of(tables)
    output = Path(output)
    with tempfile.TemporaryDirectory(dir=output.parent) as folder:
        file = Path(folder) / "new.db"
        connection = sqlite3.connect(file, isolation_level=None)
        try:
            connection.execute("PRAGMA page_size = 1024")
            connection.execute("PRAGMA secure_delete = ON")  # no old bytes in the free space of a page
            connection.execute("PRAGMA auto_vacuum = FULL")
            connection.execute("PRAGMA encoding = 'UTF-8'")
            connection.execute("BEGIN")
            for _, _, sql in SCHEMA:
                connection.execute(sql)
            connection.executemany("INSERT INTO SCTC VALUES (?, ?)", sctc)
            connection.executemany("INSERT INTO TCSC VALUES (?, ?, ?)", tcsc)
            connection.execute(f"PRAGMA user_version = {USER_VERSION}")
            connection.execute("COMMIT")
        finally:
            connection.close()
        data = bytearray(file.read_bytes())
        data[96:100] = WRITER
        file.write_bytes(data)
        verify(file, tcsc, sctc)
        os.replace(file, output)
    return tcsc, sctc


def verify(file, tcsc, sctc):
    connection = sqlite3.connect(f"file:{file}?mode=ro", uri=True)
    try:
        facts = {
            "integrity": (connection.execute("PRAGMA integrity_check").fetchall(), [("ok",)]),
            "version": (connection.execute("PRAGMA user_version").fetchone()[0], USER_VERSION),
            "journal": (connection.execute("PRAGMA journal_mode").fetchone()[0], "delete"),
            "schema": (tuple(connection.execute("SELECT type, name, sql FROM sqlite_master ORDER BY rowid")), SCHEMA),
            "TCSC": (connection.execute("SELECT code, word, score FROM TCSC ORDER BY rowid").fetchall(), tcsc),
            "SCTC": (connection.execute("SELECT code, word FROM SCTC ORDER BY rowid").fetchall(), sctc),
            "scores": (connection.execute("SELECT DISTINCT typeof(score) FROM TCSC").fetchall(), [("integer",)]),
        }
    finally:
        connection.close()
    for name, (found, wanted) in facts.items():
        if found != wanted:
            raise SourceError(f"the new file is wrong: {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("source", type=Path)
    parser.add_argument("--output", type=Path, default=OUTPUT)
    options = parser.parse_args()
    try:
        with options.source.open(encoding="utf-8") as lines:
            tables = parse(lines)
        tcsc, sctc = build(tables, options.output)
    except (SourceError, UnicodeDecodeError) as error:
        sys.exit(f"{options.source}: {error}")
    # No characters and no scores here: the scores can be private.
    changed = sum(code != word for code, word, _ in tcsc)
    print(f"{options.output}: TCSC {len(tcsc)} rows, {changed} change, {sum(row[2] > 0 for row in tcsc)} have a score; "
          f"SCTC {len(sctc)} rows; left out {len(tables['TCSC']) - changed} and {len(tables['SCTC']) - len(sctc)} "
          f"with a source outside the BMP")


if __name__ == "__main__":
    main()
