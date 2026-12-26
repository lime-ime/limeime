#!/usr/bin/env python3
"""List the pairs of code and word that an old supplied table of LIME has and the common table has not.

The script reads all versions of the old table files from the git history, so it needs a complete clone. It writes one
file for each table: code, tab, word, sorted. The codes are in lower case. build_lime7_db.py puts them into old_rows.

Usage: python3 scripts/list_old_rows.py --tables FOLDER --out FOLDER
"""

from __future__ import annotations

import argparse
import contextlib
import io
import sqlite3
import subprocess
import zipfile
from pathlib import Path

import build_lime7_db as builder

OLD_FILES = {
    "cj": ("cj.limedb", "cj.zip", "cjbig5.limedb", "cjbig5.zip", "cjhk.limedb", "cjhk.zip", "lime7/cj.limedb"),
    "array": ("array.limedb", "array.zip", "lime7/array.limedb"),
    "phonetic": ("phonetic.limedb", "phonetic.zip", "phoneticbig5.zip", "phoneticcomplete.zip", "phoneticcompletebig5.zip",
                 "lime7/phonetic.limedb"),
}


def git(*command: str) -> bytes:
    return subprocess.run(["git", "-C", str(builder.ROOT), *command], check=True, capture_output=True).stdout


def versions(name: str) -> set[str]:
    """The blobs of all versions of a file in Database."""
    lines = git("log", "--format=", "--raw", "--no-abbrev", "--no-renames", "-m", "--", f"Database/{name}").decode().splitlines()
    blobs = {blob for line in lines if line.startswith(":") for blob in line.split()[2:4]}
    return {blob for blob in blobs if blob.strip("0")}


def pairs(archive: bytes, name: str) -> set[tuple[str, str]]:
    with zipfile.ZipFile(io.BytesIO(archive)) as files, contextlib.closing(sqlite3.connect(":memory:")) as db:
        db.deserialize(files.read(files.namelist()[0]))
        source = "custom" if db.execute("SELECT 1 FROM sqlite_master WHERE name='custom'").fetchone() else name
        rows = db.execute(f"SELECT code, word FROM [{source}] WHERE code <> '' AND word <> ''")
        return {(code.lower(), word) for code, word in rows}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--tables", type=Path, required=True, help="the folder with the three common tables")
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    for table in builder.TABLES:
        old: set[tuple[str, str]] = set()
        blobs = {blob for name in OLD_FILES[table.name] for blob in versions(name)}
        for blob in blobs:
            old |= pairs(git("cat-file", "blob", blob), table.name)
        old -= {(code.lower(), word) for code, word, _ in builder.read_rows(args.tables / table.source_file, table)}
        text = "".join(f"{code}\t{word}\n" for code, word in sorted(old))
        (args.out / f"{table.name}.tsv").write_text(text, encoding="utf-8", newline="\n")
        print(f"{table.name}: {len(old)} pairs from {len(blobs)} files")


if __name__ == "__main__":
    main()
