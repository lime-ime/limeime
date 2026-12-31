#!/usr/bin/env python3
"""phone_database.py on a made-up lime.db of DIME. It needs native/lime-core. python3 scripts/test_phone_database.py"""
import shutil
import sqlite3
import tempfile
import unittest
from contextlib import closing
from hashlib import sha256
from pathlib import Path
from unittest.mock import patch

import phone_database

SHIPPED = Path(__file__).parent.parent / "Database/lime.db"


@unittest.skipUnless(phone_database.CORE.joinpath("Cargo.toml").is_file(), "native/lime-core is empty")
class PhoneDatabase(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        self.source, self.target = self.root / "lime.db", self.root / "phone"
        shutil.copyfile(SHIPPED, self.source)
        self.run_sql(self.source, """
            CREATE TABLE ngram(context TEXT NOT NULL,word TEXT NOT NULL,basescore REAL,userscore INTEGER NOT NULL DEFAULT 0,customorder INTEGER,
                PRIMARY KEY(context,word)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS metadata(key TEXT PRIMARY KEY,value TEXT);
            INSERT INTO ngram(context,word,basescore) VALUES('','你',-2.2),('','你好',-2),('@su3 cl3','你好',0),('你','好',-1);
            INSERT INTO metadata VALUES('ngram_data','2');
            INSERT INTO phonetic(code,code3r,word) VALUES('su3','su','你'),('cl3','cl','好');
            INSERT INTO cj(code,word) VALUES('a','日'),('b','月');
            INSERT INTO im(code,title,desc) VALUES('cj','name','倉頡');
            DELETE FROM related;
            """)
        words = self.root / "dictionary.db"
        self.run_sql(words, """
            CREATE TABLE dictionary_data(word TEXT PRIMARY KEY,basescore INTEGER NOT NULL,version TEXT NOT NULL);
            INSERT INTO dictionary_data VALUES('he',20,'1.0'),('hello',10,'1.0');
            """)
        seed = phone_database.seed_script()
        for module, name, value in [(phone_database, "ROWS", 4), (phone_database, "WORDS", words),
                                    (seed, "WORDS_SHA256", sha256(words.read_bytes()).hexdigest()), (seed, "WORD_ROWS", 2)]:
            change = patch.object(module, name, value)
            change.start()
            self.addCleanup(change.stop)

    def run_sql(self, file, sql):
        with closing(sqlite3.connect(file)) as db:
            db.executescript(sql)

    def rows(self, sql):
        with closing(sqlite3.connect(self.target / "lime.db")) as db:
            return db.execute(sql).fetchall()

    def test_the_model_stays_and_the_rows_of_the_tables_go(self):
        phone_database.make(self.source, self.target)
        for table in ("cj", "im", "related", "emoji_data", "array40", "phonetic_symbol"):
            self.assertEqual(self.rows(f"SELECT count(*) FROM {table}"), [(0,)], table)
        self.assertEqual(self.rows("SELECT context,word,basescore FROM ngram ORDER BY 1,2"),
                         [("", "你", -2.2), ("", "你好", -2.0), ("@su3 cl3", "你好", 0.0), ("你", "好", -1.0)])
        self.assertEqual(self.rows("SELECT count(*) FROM keyboard"), [(22,)])
        self.assertEqual([file.name for file in self.target.iterdir()], ["lime.db"])

    def test_the_english_words_are_in_the_file(self):
        phone_database.make(self.source, self.target)
        self.assertEqual(self.rows("SELECT word,basescore,score FROM dictionary ORDER BY word"), [("he", 20, 0), ("hello", 10, 0)])
        self.assertEqual(self.rows("SELECT value FROM metadata WHERE key='words_data'"), [("1",)])

    def test_the_words_of_the_source_stay(self):
        self.run_sql(self.source, "INSERT INTO dictionary(word,basescore) VALUES('a',2),('b',1); INSERT INTO metadata VALUES('words_data','1')")
        phone_database.WORDS.unlink()
        phone_database.make(self.source, self.target)
        self.assertEqual(self.rows("SELECT word FROM dictionary ORDER BY word"), [("a",), ("b",)])

    def test_the_check_of_the_build_finds_each_fault(self):
        phone_database.make(self.source, self.target)
        good = self.target / "lime.db"
        phone_database.check(good)
        for sql, text in [("UPDATE metadata SET value='1' WHERE key='ngram_data'", "ngram_data"),
                          ("DELETE FROM ngram WHERE word='好'", "not complete"),
                          ("UPDATE ngram SET userscore=1 WHERE word='好'", "learned"),
                          ("DROP TABLE array40", "common schema"),
                          ("DELETE FROM quick", "快拼"),
                          ("INSERT INTO cj(code,word) VALUES('a','日')", "has rows"),
                          ("DELETE FROM dictionary WHERE word='he'", "English words"),
                          ("UPDATE dictionary SET score=1", "English words"),
                          ("DELETE FROM metadata WHERE key='words_data'", "English words"),
                          ("PRAGMA user_version=104", "user_version")]:
            bad = self.root / "bad.db"
            shutil.copyfile(good, bad)
            self.run_sql(bad, sql)
            with self.assertRaisesRegex(phone_database.Problem, text):
                phone_database.check(bad)
        with self.assertRaisesRegex(phone_database.Problem, "is missing.*Run: python3 scripts/phone_database.py"):
            phone_database.check(self.root / "none.db")
        (self.root / "text.db").write_text("no database")
        with self.assertRaises(phone_database.Problem):
            phone_database.check(self.root / "text.db")

    def test_a_wrong_model_leaves_the_old_file(self):
        phone_database.make(self.source, self.target)
        before = (self.target / "lime.db").read_bytes()
        self.run_sql(self.source, "DELETE FROM ngram WHERE word='好'")
        with self.assertRaises(phone_database.Problem):
            phone_database.make(self.source, self.target)
        self.assertEqual([(file.name, file.read_bytes() == before) for file in self.target.iterdir()], [("lime.db", True)])

    def test_a_changed_download_is_refused(self):
        with patch.object(phone_database.subprocess, "run") as run:
            run.return_value.returncode = 0
            (self.root / "x").write_text("other")
            with self.assertRaisesRegex(phone_database.Problem, "another file"):
                phone_database.download("x", "0" * 64, self.root)


if __name__ == "__main__":
    unittest.main()
