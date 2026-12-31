#!/usr/bin/env python3
"""Test the other input tables of 行列 and 注音 in array.limedb and phonetic.limedb of LIME 7 (issue 443)."""

import contextlib
import sqlite3
import unittest
import zipfile
from pathlib import Path

FOLDER = Path(__file__).resolve().parents[1] / "Database/lime7"
ROWS = {"array": {"array_shortcode": 9_300, "array_special": 394, "array_phrase": 60_368},
        "phonetic": {"phonetic_symbol": 1_141}}


class InputTablesTest(unittest.TestCase):
    def test_tables_and_their_information(self):
        for name, tables in ROWS.items():
            with self.subTest(name), zipfile.ZipFile(FOLDER / f"{name}.limedb") as archive, \
                    contextlib.closing(sqlite3.connect(":memory:")) as db:
                self.assertEqual(1, len(archive.namelist()))
                db.deserialize(archive.read(archive.namelist()[0]))
                for table, count in tables.items():
                    self.assertEqual(count, db.execute(f"SELECT count(*) FROM [{table}]").fetchone()[0])
                    info = dict(db.execute("SELECT title, desc FROM extra_im WHERE code=?", (table,)))
                    self.assertTrue(info["version"].startswith("lime-core-"))
                    self.assertEqual(str(count), info["amount"])
                # An import of an older LIME moves each row of im to the main table.
                self.assertEqual([(name,)], db.execute("SELECT DISTINCT code FROM im").fetchall())


if __name__ == "__main__":
    unittest.main()
