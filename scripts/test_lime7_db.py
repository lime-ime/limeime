#!/usr/bin/env python3
"""Test the three table files of LIME 7: cj.limedb, array.limedb and phonetic.limedb.

LIME7_TABLES names another folder with the files. DIME_LIME_DB names lime.db of DIME (installer/lime.db) with the same
table versions: then each column of each row is compared with it. Without it, the fixed values here are the proof.
"""

from __future__ import annotations

import contextlib
import hashlib
import os
import sqlite3
import tempfile
import unittest
import zipfile
from pathlib import Path

import build_lime7_db as builder

ROOT = Path(__file__).resolve().parents[1]
FOLDER = Path(os.environ.get("LIME7_TABLES", ROOT / "Database/lime7"))
DIME = os.environ.get("DIME_LIME_DB")
# The number of rows, and the SHA-256 of code TAB word LF in the order of _id. Not taken from the builder: a wrong value
# there must make this test red. New scores do not change them.
EXPECTED = {
    "cj": (119_087, "f6bfcd89c945768c141e5432523d04556bc8fbc11e9b5746902bd019492827f3"),
    "array": (32_851, "2f8b3c1e0509c29e4b65fd2316dc35134685f8acde25b63ee39da2147cb16571"),
    "phonetic": (97_925, "c8bfdd1fa22f7b4452f2a0d83cb0c09a686237b333992308691a04d2939f705d"),
}
# The version and the SHA-256 of code TAB word TAB basescore LF, from DIME
SCORES = {name: (version, scores) for name, version, scores in (
    line.split("\t") for line in (ROOT / "Database/lime7/versions.tsv").read_text(encoding="utf-8").splitlines())}
# The table old_rows: the number of rows, and the SHA-256 of code TAB word LF
OLD_ROWS = {
    "cj": (433, "130fc9d692efc041bdb469124bcb001dcad5dd1e5f96f24e13936a6d8ba17e6a"),
    "array": (1_293, "1fb011f154fe163b2d14b70cce27e9e99faa70cfbbe2dc5f702d16aff0b69c8d"),
    "phonetic": (60_501, "496f4bcd4753c06bb6eedbe2cb1d288f9fe07dfedba3a19b07debf8e439d3645"),
}
OLD_FILES = {"cj": ("cj", "cjbig5", "cjhk"), "array": ("array",),
             "phonetic": ("phonetic", "phoneticbig5", "phoneticcomplete", "phoneticcompletebig5")}
# The rule of the update in the apps. `installed` is the table of the user, main is the new file.
ROWS_OF_THE_USER = """
    SELECT code, word FROM installed AS i WHERE code <> '' AND word <> ''
    AND NOT EXISTS (SELECT 1 FROM main.[{table}] AS n WHERE n.code = lower(i.code) AND n.word = i.word)
    AND NOT EXISTS (SELECT 1 FROM main.old_rows AS o WHERE o.code = lower(i.code) AND o.word = i.word)"""
COLUMNS = ["_id", "code", "code3r", "word", "related", "score", "basescore"]


def sha256(lines) -> str:
    return hashlib.sha256("".join(lines).encode()).hexdigest()


class Lime7TablesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(folder.cleanup)
        cls.databases, cls.tables = {}, {}
        for name in EXPECTED:
            with zipfile.ZipFile(FOLDER / f"{name}.limedb") as archive:
                names = archive.namelist()
                if len(names) != 1:
                    raise AssertionError(f"{name}: the apps need one file in the ZIP, found {names}")
                path = Path(folder.name) / f"{name}.db"
                path.write_bytes(archive.read(names[0]))
            db = sqlite3.connect(path)
            cls.addClassCleanup(db.close)
            cls.databases[name] = db
            # The apps take the table 'custom' if the file has one.
            found = {row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
            cls.tables[name] = "custom" if "custom" in found else name

    def rows(self, name: str, columns: str) -> list[tuple]:
        return self.databases[name].execute(f"SELECT {columns} FROM [{self.tables[name]}] ORDER BY _id").fetchall()

    def test_number_of_rows(self) -> None:
        for name, (count, _) in EXPECTED.items():
            with self.subTest(name):
                self.assertEqual(count, len(self.rows(name, "_id")))

    def test_sha256_of_code_and_word(self) -> None:
        for name, (_, words) in EXPECTED.items():
            with self.subTest(name):
                self.assertEqual(words, sha256(f"{code}\t{word}\n" for code, word in self.rows(name, "code, word")))

    def test_sha256_of_code_word_and_basescore(self) -> None:
        for name, (_, scores) in SCORES.items():
            with self.subTest(name):
                self.assertEqual(scores, sha256(f"{code}\t{word}\t{score}\n"
                                                for code, word, score in self.rows(name, "code, word, basescore")))

    def test_basescore_never_rises_inside_a_code(self) -> None:
        for name in EXPECTED:
            with self.subTest(name):
                last: dict[str, int] = {}
                for code, score in self.rows(name, "code, basescore"):
                    self.assertLessEqual(score, last.get(code, score), code)
                    last[code] = score

    def test_basescore_is_a_frequency_and_not_the_number_of_the_row(self) -> None:
        """A list of several codes needs a score that has a meaning in all of them."""
        first = "SELECT word FROM [{0}] WHERE {1} ORDER BY score DESC, basescore DESC, _id LIMIT 1"
        for name, where, word in (("phonetic", "code3r='su'", "你"), ("phonetic", "code3r='cl'", "好"),
                                  ("phonetic", "code3r='2k'", "的"), ("array", "code>'a' AND code<'a~'", "不")):
            with self.subTest(where):
                self.assertEqual(word, self.databases[name].execute(
                    first.format(self.tables[name], where)).fetchone()[0])

    def test_old_rows(self) -> None:
        for name, (count, value) in OLD_ROWS.items():
            with self.subTest(name):
                rows = self.databases[name].execute("SELECT code, word FROM old_rows ORDER BY code, word").fetchall()
                self.assertEqual((count, value), (len(rows), sha256(f"{code}\t{word}\n" for code, word in rows)))
                self.assertFalse(set(rows) & set(self.rows(name, "code, word")))

    def test_an_update_keeps_the_rows_of_the_user_and_no_old_row(self) -> None:
        for name, families in OLD_FILES.items():
            for path in (ROOT / "Database" / (family + end) for family in families for end in (".limedb", ".zip")):
                if not path.exists():
                    continue
                with self.subTest(path.name), zipfile.ZipFile(path) as archive, \
                        contextlib.closing(sqlite3.connect(":memory:")) as old:
                    old.deserialize(archive.read(archive.namelist()[0]))
                    source = "custom" if old.execute("SELECT 1 FROM sqlite_master WHERE name='custom'").fetchone() else name
                    rows = old.execute(f"SELECT code, word FROM [{source}] ORDER BY _id").fetchall()
                    # Two rows of the user, and one supplied row with a new code
                    mine = [("zzzq", "測試"), ("a", "測試"), ("ZZZY", next(word for code, word in rows if code and word))]
                    db = self.databases[name]
                    db.execute("CREATE TEMP TABLE installed(code, word)")
                    try:
                        db.executemany("INSERT INTO installed VALUES (?, ?)", rows + mine)
                        kept = db.execute(ROWS_OF_THE_USER.format(table=self.tables[name])).fetchall()
                    finally:
                        db.rollback()  # without the rows, but the table stays
                        db.execute("DROP TABLE installed")
                    self.assertEqual(mine, kept)

    def test_code3r(self) -> None:
        for name in EXPECTED:
            with self.subTest(name):
                wrong = [(code, code3r) for code, code3r in self.rows(name, "code, code3r")
                         if code3r != ("".join(c for c in code if c not in "3467 ") if name == "phonetic" else None)]
                self.assertEqual([], wrong[:5], f"{len(wrong)} rows")

    def test_columns_are_those_of_dime(self) -> None:
        for name in EXPECTED:
            with self.subTest(name):
                self.assertEqual(COLUMNS, [row[1] for row in self.databases[name].execute(
                    f"PRAGMA table_info([{self.tables[name]}])")])
                self.assertEqual(name, self.tables[name])
                self.assertEqual({(None, 0)}, set(self.rows(name, "related, score")))

    def test_info_rows(self) -> None:
        for name, (count, _) in EXPECTED.items():
            with self.subTest(name):
                rows = self.databases[name].execute("SELECT code, title, desc, keyboard FROM im").fetchall()
                info = {title: desc for _, title, desc, _ in rows}
                self.assertEqual({name}, {row[0] for row in rows})
                self.assertEqual(len(rows), len(info), "a title is there two times")
                self.assertEqual((SCORES[name][0], str(count)), (info["version"], info["amount"]))
                self.assertTrue({"source", "name", "import", "keyboard"} <= info.keys())
                self.assertEqual({"cj": "cj", "array": "arraynum", "phonetic": "phonetic"}[name],
                                 next(row[3] for row in rows if row[1] == "keyboard"))
                if name != "cj":  # 倉頡 uses the letters, the apps know their names.
                    self.assertTrue({"selkey", "endkey", "imkeys", "imkeynames"} <= info.keys())
                    self.assertEqual(len(info["imkeys"]), len(info["imkeynames"].split("|")))
                # The credits are in LICENSE.md and on the license page only.
                self.assertNotRegex(info["source"], r"MIT|CC BY|[Ll]icen[sc]e|授權")

    @unittest.skipUnless(DIME, "DIME_LIME_DB is not set")
    def test_each_row_is_the_row_of_dime(self) -> None:
        with contextlib.closing(sqlite3.connect(f"{Path(DIME).resolve().as_uri()}?mode=ro", uri=True)) as dime:
            for name in EXPECTED:
                with self.subTest(name):
                    query = f"SELECT {', '.join(COLUMNS)} FROM [%s] ORDER BY _id"
                    theirs = dime.execute(query % name).fetchall()
                    ours = self.databases[name].execute(query % self.tables[name]).fetchall()
                    self.assertEqual(len(theirs), len(ours))
                    self.assertIsNone(next((pair for pair in zip(theirs, ours) if pair[0] != pair[1]), None))
                    self.assertEqual(
                        dime.execute("SELECT desc FROM im WHERE code=? AND title='version'", (name,)).fetchone(),
                        self.databases[name].execute("SELECT desc FROM im WHERE title='version'").fetchone())

    def test_builder_makes_the_same_rows_and_stops_at_a_difference(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            sources, output = Path(folder) / "tables", Path(folder) / "out"
            old_rows = sources / "old"
            old_rows.mkdir(parents=True)
            for table in builder.TABLES:
                (sources / table.source_file).write_text("".join(
                    f"{code}\t{word}\t{score}\n" for code, word, score in self.rows(table.name, "code, word, basescore")),
                    encoding="utf-8", newline="\n")
                (old_rows / f"{table.name}.tsv").write_text("".join(
                    f"{code}\t{word}\n" for code, word in self.databases[table.name].execute(
                        "SELECT code, word FROM old_rows ORDER BY code, word")), encoding="utf-8", newline="\n")
            versions = Path(folder) / "versions.tsv"
            versions.write_bytes(builder.VERSIONS.read_bytes())
            for path in builder.build(sources, old_rows, versions, output):
                with zipfile.ZipFile(path) as archive, contextlib.closing(sqlite3.connect(":memory:")) as db:
                    db.deserialize(archive.read(archive.namelist()[0]))
                    old = self.databases[path.stem]
                    for table in (path.stem, "im", "old_rows"):
                        query = f"SELECT * FROM [{table}] ORDER BY 1, 2"
                        self.assertEqual(old.execute(query).fetchall(), db.execute(query).fetchall())
            for table in builder.TABLES:
                path = sources / table.source_file
                good = path.read_bytes()
                lines = good.splitlines(keepends=True)
                changes = {"order": [lines[1], lines[0], *lines[2:]], "row": lines[:-1],
                           "score": [lines[0].replace(b"\n", b"1\n"), *lines[1:]]}
                for change, new in changes.items():
                    with self.subTest(table.name, change=change):
                        path.write_bytes(b"".join(new))
                        with self.assertRaises(ValueError):
                            builder.build(sources, old_rows, versions, Path(folder) / "none")
                        self.assertFalse((Path(folder) / "none").exists())
                path.write_bytes(good)
                path = old_rows / f"{table.name}.tsv"
                good = path.read_bytes()
                with self.subTest(table.name, change="old rows"):
                    path.write_bytes(b"".join(good.splitlines(keepends=True)[1:]))
                    with self.assertRaises(ValueError):
                        builder.build(sources, old_rows, versions, Path(folder) / "none")
                    self.assertFalse((Path(folder) / "none").exists())
                path.write_bytes(good)

    def test_new_scores_need_only_a_new_versions_file(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            sources, old_rows = Path(folder) / "tables", Path(folder) / "old"
            sources.mkdir()
            old_rows.mkdir()
            versions, output = Path(folder) / "versions.tsv", Path(folder) / "out"

            def write(change) -> None:
                """Write the tables with a change, and the right SHA-256 of the scores for it."""
                lines = []
                for table in builder.TABLES:
                    rows = change([(code, word, score + 1) for code, word, score in
                                   self.rows(table.name, "code, word, basescore")])
                    text = "".join(f"{code}\t{word}\t{score}\n" for code, word, score in rows)
                    (sources / table.source_file).write_text(text, encoding="utf-8", newline="\n")
                    lines.append(f"{table.name}\tnew-{table.name}\t{sha256([text])}\n")
                versions.write_text("".join(lines), encoding="utf-8", newline="\n")

            for name in OLD_ROWS:
                (old_rows / f"{name}.tsv").write_text("".join(
                    f"{code}\t{word}\n" for code, word in self.databases[name].execute(
                        "SELECT code, word FROM old_rows ORDER BY code, word")), encoding="utf-8", newline="\n")
            write(lambda rows: [rows[1], rows[0], *rows[2:]])
            with self.assertRaisesRegex(ValueError, "order"):
                builder.build(sources, old_rows, versions, output)
            write(lambda rows: [(*rows[0][:2], -9), *rows[1:]])
            with self.assertRaisesRegex(ValueError, "rises"):
                builder.build(sources, old_rows, versions, output)
            self.assertFalse(output.exists())
            write(lambda rows: rows)
            for path in builder.build(sources, old_rows, versions, output):
                with zipfile.ZipFile(path) as archive, contextlib.closing(sqlite3.connect(":memory:")) as db:
                    db.deserialize(archive.read(archive.namelist()[0]))
                    self.assertEqual((f"new-{path.stem}",), db.execute("SELECT desc FROM im WHERE title='version'").fetchone())
                    self.assertEqual([(score + 1,) for score, in self.rows(path.stem, "basescore")],
                                     db.execute(f"SELECT basescore FROM [{path.stem}] ORDER BY _id").fetchall())


class AndroidListTest(unittest.TestCase):
    SOURCES = ROOT / "LimeStudio/app/src/main/java/org/limeime"

    def test_the_list_has_these_files(self):
        text = (self.SOURCES / "ui/view/ImInstallFragment.java").read_text(encoding="utf-8")
        for name, label in (("cj", "倉頡字根"), ("array", "老刀行列字根"), ("phonetic", "注音字根")):
            size = (ROOT / f"Database/lime7/{name}.limedb").stat().st_size
            shown = f"{size / 2 ** 20:.1f} MB" if size >= 2 ** 20 else f"{round(size / 1024)} KB"
            self.assertIn(f'new CloudVariant("{label}", "{EXPECTED[name][0]:,}", "{shown}",', text)

    def test_the_app_knows_these_versions(self):
        """With another version in the file, each installed table would never or always be out of date."""
        text = (self.SOURCES / "limedb/SharedTables.java").read_text(encoding="utf-8")
        for version, _ in SCORES.values():
            self.assertIn(f'new SharedTables("{version}"', text)


if __name__ == "__main__":
    unittest.main()
