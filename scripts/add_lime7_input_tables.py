#!/usr/bin/env python3
"""Add the other input tables of 行列 and 注音 to array.limedb and phonetic.limedb of LIME 7 (issue 443).

The rows come from lime.db of DIME, the same pinned file as in phone_database.py. The statements of the tables come from
native/lime-core/src/common/desktop.sql. The rows of the present file stay as they are.

The information about the added tables is in the table extra_im and not in im: an import of an older LIME moves each row
of im to the main table of the file.

Usage: python3 scripts/add_lime7_input_tables.py [lime.db of DIME]
"""

from __future__ import annotations

import contextlib
import sqlite3
import sys
import tempfile
import zipfile
from pathlib import Path

import build_lime7_db as builder
import phone_database as phone

# The main table of a file and the tables that go with it
EXTRA = {"array": ("array_shortcode", "array_special", "array_phrase"), "phonetic": ("phonetic_symbol",)}


def add(folder: Path, dime: Path) -> None:
    """Add the tables to the two files in `folder`. A second run gives the same files."""
    statements = [s for s in phone.desktop()[0].split(";") if "CREATE TABLE" in s]
    with contextlib.closing(sqlite3.connect(f"{dime.resolve().as_uri()}?mode=ro", uri=True)) as source, \
            tempfile.TemporaryDirectory() as work:
        for name, tables in EXTRA.items():
            file = folder / f"{name}.limedb"
            with zipfile.ZipFile(file) as archive:
                inner = archive.namelist()[0]
                path = Path(work) / f"{name}.db"
                path.write_bytes(archive.read(inner))
            with contextlib.closing(sqlite3.connect(path)) as db:
                db.execute("DROP TABLE IF EXISTS extra_im")
                db.execute("CREATE TABLE extra_im(code TEXT, title TEXT, desc TEXT)")
                for table in tables:
                    db.execute(f"DROP TABLE IF EXISTS [{table}]")
                    db.execute(next(s for s in statements if f"[{table}](" in s))
                    rows = source.execute(f"SELECT _id, code, position, word FROM [{table}] ORDER BY _id").fetchall()
                    if not rows:
                        raise ValueError(f"{dime.name}: {table} has no rows")
                    db.executemany(f"INSERT INTO [{table}] VALUES (?, ?, ?, ?)", rows)
                    db.executemany("INSERT INTO extra_im VALUES (?, ?, ?)", source.execute(
                        "SELECT code, title, desc FROM im WHERE code=? ORDER BY _id", (table,)))
                db.commit()
                db.execute("VACUUM")
            builder.common.zip_limedb(path, str(file), inner, builder.DATE)


def main(arguments: list[str], output: Path = builder.DEFAULT_OUTPUT) -> None:
    with tempfile.TemporaryDirectory() as folder:
        dime = Path(arguments[0]) if arguments else phone.download(*phone.DATABASE, Path(folder))
        add(output, dime)


if __name__ == "__main__":
    main(sys.argv[1:])
