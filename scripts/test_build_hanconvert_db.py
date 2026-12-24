#!/usr/bin/env python3
"""The builder of hanconvertv2.db, and the file that LIME ships. Run: python3 scripts/test_build_hanconvert_db.py"""
import sqlite3
import tempfile
import unittest
from pathlib import Path

import build_hanconvert_db as builder

SOURCE = """# 繁 to 簡
TCSC\t發\t发
TCSC\t髮\t发
TCSC\t𡞵\t㛟
SCTC\t发\t發
SCTC\t𠀾\t樖
SCORE\t的\t310665
SCORE\t發\t900
SCORE\t𠮷\t7
SCORE\t㐀\t0
"""

# 簡 to 繁. Today's words of LIME before this table were wrong for all of them, except 与 and 爱.
TO_TRADITIONAL = {"发": "發", "个": "個", "别": "別", "团": "團", "复": "復", "并": "並", "干": "乾", "烟": "煙",
                  "签": "簽", "获": "獲", "钟": "鐘", "与": "與", "爱": "愛", "台": "台", "里": "裡"}
TO_SIMPLIFIED = {"發": "发", "檔": "档", "剎": "刹", "疊": "叠", "瀋": "沈", "纔": "才", "愛": "爱", "著": "着", "砲": "炮",
                 "佘": "佘", "𫫇": "𫫇"}
# The words of the corrections of 24 December 2026
WORDS_TO_TRADITIONAL = {"岳父": "岳父", "占卜": "占卜", "吉凶": "吉凶", "虱目魚": "虱目魚", "伙食": "伙食", "哗啦": "嘩啦", "凄凉": "淒涼"}
WORDS_TO_SIMPLIFIED = {"復甦": "复苏", "糢糊": "模糊", "車伕": "车夫"}
# Normal 繁 characters. 簡 to 繁 must not change them. LIME did.
TRADITIONAL_TEXT = "出只台面系回球管表合考向板吃制念舍演曲照千效須注局佛克志核模夫致翻周幸背松欲彩欣升呆布秋巨"


def parse(text):
    return builder.parse(text.splitlines(keepends=True))


class BuildTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.output = Path(folder.name) / "hanconvertv2.db"

    def query(self, sql):
        connection = sqlite3.connect(self.output)
        self.addCleanup(connection.close)
        return connection.execute(sql).fetchall()

    def test_rows_and_their_order(self):
        builder.build(parse(SOURCE), self.output)
        self.assertEqual([("的", "的", 310665), ("發", "发", 900), ("𠮷", "𠮷", 7), ("髮", "发", 0)],
                         self.query("SELECT * FROM TCSC ORDER BY rowid"))
        self.assertEqual([("发", "發")], self.query("SELECT * FROM SCTC"))
        self.assertEqual([(59,)], self.query("PRAGMA user_version"))

    def test_same_source_gives_same_bytes(self):
        builder.build(parse(SOURCE), self.output)
        first = self.output.read_bytes()
        lines = SOURCE.splitlines(keepends=True)
        builder.build(builder.parse(reversed(lines)), self.output)
        self.assertEqual(first, self.output.read_bytes())

    def test_wrong_lines_are_refused(self):
        for line, reason in (("TCSC\t頭髮\t头", "not one character"), ("TCSC\t頭\t头发", "not one character"),
                             ("TCSC\t頭\t", "not one character"), ("TCSC\t綪\t𬘬", "cannot show"),
                             ("SCTC\t头\t头", "does not change"), ("TCSC\t發\t発", "twice"),
                             ("SCORE\t是\t1.5", "whole number"), ("SCORE\t是\t-1", "whole number"),
                             ("SCORE\t是\t99999999999", "whole number"), ("SCORE\t是\t", "whole number"),
                             ("TCSC\t\ue000\t头", "no character"), ("TCSC 頭 头", "two fields"),
                             ("XXXX\t頭\t头", "two fields")):
            with self.subTest(line), self.assertRaisesRegex(builder.SourceError, f"line 11: .*{reason}"):
                parse(SOURCE + line + "\n")

    def test_missing_part_is_refused(self):
        for kind in ("TCSC", "SCTC", "SCORE"):
            text = "".join(line for line in SOURCE.splitlines(keepends=True) if not line.startswith(kind))
            with self.subTest(kind), self.assertRaisesRegex(builder.SourceError, f"no {kind} line"):
                parse(text)

    def test_failed_build_keeps_the_old_file(self):
        self.output.write_bytes(b"old")
        tables = parse(SOURCE)
        tables["SCORE"]["的"] = 310665.5
        with self.assertRaisesRegex(builder.SourceError, "scores"):
            builder.build(tables, self.output)
        self.assertEqual(b"old", self.output.read_bytes())


class ShippedFileTests(unittest.TestCase):
    """LIME reads this file on Android (all of it) and on the iPhone (only the scores)."""

    @classmethod
    def setUpClass(cls):
        connection = sqlite3.connect(f"file:{builder.OUTPUT}?mode=ro", uri=True)
        cls.schema = tuple(connection.execute("SELECT type, name, sql FROM sqlite_master ORDER BY rowid"))
        cls.version = connection.execute("PRAGMA user_version").fetchone()[0]
        cls.tcsc = connection.execute("SELECT code, word, score FROM TCSC").fetchall()
        cls.sctc = connection.execute("SELECT code, word FROM SCTC").fetchall()
        connection.close()

    def convert(self, text, rows):
        table = {row[0]: row[1] for row in rows}
        return "".join(table.get(character, character) for character in text)

    def test_schema(self):
        self.assertEqual(builder.SCHEMA, self.schema)
        self.assertEqual(builder.USER_VERSION, self.version)

    def test_each_row(self):
        for name, rows in (("TCSC", self.tcsc), ("SCTC", self.sctc)):
            self.assertGreater(len(rows), 2500)
            self.assertEqual(len(rows), len({row[0] for row in rows}), f"{name}: a character is there twice")
            for row in rows:
                self.assertEqual((1, 1), (len(row[0]), len(row[1])), f"{name}: {row[:2]}")
                self.assertFalse(ord(row[0]) <= 0xFFFF < ord(row[1]), f"{name}: {row[:2]}")

    def test_scores_are_whole_numbers(self):
        self.assertEqual({int}, {type(row[2]) for row in self.tcsc})
        self.assertGreaterEqual(min(row[2] for row in self.tcsc), 0)
        self.assertGreater(sum(row[2] > 0 for row in self.tcsc), 6000)

    def test_conversion(self):
        for wanted, rows in ((TO_TRADITIONAL, self.sctc), (TO_SIMPLIFIED, self.tcsc),
                             (WORDS_TO_TRADITIONAL, self.sctc), (WORDS_TO_SIMPLIFIED, self.tcsc)):
            self.assertEqual(wanted, {code: self.convert(code, rows) for code in wanted})

    def test_traditional_text_stays(self):
        self.assertEqual(TRADITIONAL_TEXT, self.convert(TRADITIONAL_TEXT, self.sctc))


if __name__ == "__main__":
    unittest.main()
