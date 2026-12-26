#!/usr/bin/env python3
"""Regression tests for Database/array.limedb (行列30) and its source."""

from __future__ import annotations

import contextlib
import hashlib
import sqlite3
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

import build_array_db as builder
import test_tricode_limedb as common

ROOT = Path(__file__).resolve().parents[1]
ARCHIVE = ROOT / "Database/array.limedb"
BASESCORES = ROOT / "scripts/data/array_basescores.tsv"
SOURCE_SHA256 = "b3cd517b91a9dcecfb7d99f9379f8057be6f6f3e9ac131a17668f0b4f884f20c"
VERSION = "v2026-1.11"
ROWS = 32_851


def unpack(archive: Path, folder: str) -> Path:
    with zipfile.ZipFile(archive) as z:
        assert z.namelist() == ["array.db"], z.namelist()
        return Path(z.extract("array.db", folder))


class ArraySourceTest(unittest.TestCase):
    def test_committed_source_is_the_reviewed_file(self):
        self.assertEqual(SOURCE_SHA256, hashlib.sha256(builder.DEFAULT_SOURCE.read_bytes()).hexdigest())
        header, rows = builder.parse_source(builder.DEFAULT_SOURCE)
        self.assertEqual("ar30reg-" + VERSION, header["version"])
        self.assertEqual(ROWS, len(rows))
        # The names of the 30 keys must come out one by one, although | also separates the fields.
        self.assertEqual(len(header["imkeys"]), len(header["imkeynames"].split("|")))

    def test_damaged_row_is_refused(self):
        for row in ("ab 字", "ab\t", "\t字", "ab\t字\t1", "Ab\t字", "ab\t字 "):
            with tempfile.TemporaryDirectory() as folder, self.subTest(row=row):
                path = Path(folder) / "bad.lime"
                path.write_text(f"%chardef begin\n{row}\n%chardef end\n", encoding="utf-8")
                self.assertRaises(ValueError, builder.parse_source, path)


class ArrayArchiveTest(unittest.TestCase):
    def test_published_archive_can_be_built_again(self):
        header, rows = builder.parse_source(builder.DEFAULT_SOURCE)
        lines = BASESCORES.read_text(encoding="utf-8").splitlines()
        scores = {word: int(score) for word, score in (line.split("\t") for line in lines if not line.startswith("# "))}
        with tempfile.TemporaryDirectory() as folder:
            published = common.read_all(unpack(ARCHIVE, folder))
            date = next(row[3] for row in published["im"] if row[2] == "import")
            again = Path(folder) / "again.db"
            builder.build_inner_db(again, header, rows, scores, date)
            self.assertEqual(published, common.read_all(again))

    def test_lime_shows_the_words_in_the_order_of_the_file(self):
        with tempfile.TemporaryDirectory() as folder:
            with contextlib.closing(sqlite3.connect(unpack(ARCHIVE, folder))) as db:
                self.assertEqual("ok", db.execute("PRAGMA integrity_check").fetchone()[0])
                self.assertEqual(common.words_of_file(builder.parse_source(builder.DEFAULT_SOURCE)[1]), common.shown_words(db))
                self.assertEqual([("行列+數字列鍵盤", "arraynum")],
                                 db.execute("SELECT desc, keyboard FROM im WHERE title = 'keyboard'").fetchall())

    def test_repeated_builds_are_byte_identical(self):
        with tempfile.TemporaryDirectory() as folder:
            files = [Path(folder) / name for name in ("first.limedb", "second.limedb")]
            for file in files:
                subprocess.run([sys.executable, str(ROOT / "scripts/build_array_db.py"), "--out", str(file),
                                "--date", "2026-12-25 00:00:00 +0800"], check=True, capture_output=True)
            self.assertEqual(files[0].read_bytes(), files[1].read_bytes())


class ArrayReferencesTest(unittest.TestCase):
    def test_catalogs_match_the_common_tables(self):
        """LIME 7 loads them from Database/lime7. LIME 6 loads the older files in Database/ by name."""
        versions = dict(line.split("\t")[:2] for line in (ROOT / "Database/lime7/versions.tsv").read_text(encoding="utf-8").splitlines())
        android, ios = (path.read_text(encoding="utf-8") for path in (common.ANDROID_CATALOG, common.IOS_CATALOG))
        for table, name, rows in (("array", "老刀行列字根", ROWS), ("cj", "倉頡字根", 119_087), ("phonetic", "注音字根", 97_925)):
            with self.subTest(table):
                size = (ROOT / f"Database/lime7/{table}.limedb").stat().st_size / 1024
                self.assertIn(f'filename: "lime7/{table}.limedb"', ios)
                self.assertIn(f'recordCount: {rows:_}, compressedKB: {round(size)}, version: "{versions[table]}")', ios)
                shown = f"{round(size)} KB" if size < 1024 else f"{size / 1024:.1f} MB"
                self.assertIn(f'"{name}", "{rows:,}", "{shown}"', android)

    def test_credit_names_the_present_source(self):
        text = common.LICENSE_PATH.read_text(encoding="utf-8")
        row = next(line for line in text.splitlines() if "行列30 table (`array`)" in line)
        for part in ("廖明德", "gontera", "https://github.com/gontera/array30", VERSION, SOURCE_SHA256):
            self.assertIn(part, row)
        self.assertIn(SOURCE_SHA256, common.NOTICE_PATH.read_text(encoding="utf-8"))

    def test_both_workflows_run_this_test(self):
        for workflow in (common.PR_WORKFLOW, common.RELEASE_WORKFLOW):
            self.assertIn("python3 scripts/test_array_limedb.py", workflow.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
