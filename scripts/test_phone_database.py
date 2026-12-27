#!/usr/bin/env python3
"""phone_database.py on a made-up lime.db of DIME. It needs native/lime-core. python3 scripts/test_phone_database.py"""
import shutil
import sqlite3
import subprocess
import tempfile
import unittest
from base64 import b64encode
from contextlib import closing
from hashlib import sha256
from pathlib import Path
from unittest.mock import call, patch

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
        change = patch.object(phone_database, "ROWS", 4)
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


class GitHubProvisioning(unittest.TestCase):
    def test_reads_the_blob_from_the_pinned_commit(self):
        blob, data = "c" * 40, b"fixture bytes"
        with tempfile.TemporaryDirectory() as folder, patch.object(
                phone_database.subprocess, "check_output",
                side_effect=[blob.encode() + b"\n", b64encode(data) + b"\n"]) as gh:
            file = phone_database.download_with_gh("lime.db", sha256(data).hexdigest(), Path(folder))
            self.assertEqual(file.read_bytes(), data)
        gh.assert_has_calls([
            call(["gh", "api", f"repos/{phone_database.SOURCE_REPO}/contents/installer/lime.db"
                  f"?ref={phone_database.SOURCE_REV}", "--jq", ".sha"], timeout=60),
            call(["gh", "api", f"repos/{phone_database.SOURCE_REPO}/git/blobs/{blob}",
                  "--jq", ".content"], timeout=600),
        ])

    def test_refuses_missing_malformed_or_wrong_input(self):
        blob = b"c" * 40
        for responses, message in [
            ([subprocess.CalledProcessError(1, "gh")], "GitHub CLI could not read"),
            ([b"null"], "returned no blob"),
            ([blob, b"not base64"], "GitHub CLI could not read"),
            ([blob, b64encode(b"wrong")], "another file"),
        ]:
            with self.subTest(message=message), tempfile.TemporaryDirectory() as folder, patch.object(
                    phone_database.subprocess, "check_output", side_effect=responses):
                with self.assertRaisesRegex(phone_database.Problem, message):
                    phone_database.download_with_gh("lime.db", "0" * 64, Path(folder))

    def test_checks_both_inputs_before_materializing_a_model(self):
        with tempfile.TemporaryDirectory() as folder, patch.multiple(
                phone_database, desktop=lambda: ("", []), make=unittest.mock.DEFAULT,
                write_license=unittest.mock.DEFAULT) as mocks:
            target = Path(folder) / "output"
            with patch.object(phone_database, "download_with_gh",
                              side_effect=[target / "source.db", phone_database.Problem("missing notice")]):
                with self.assertRaisesRegex(phone_database.Problem, "missing notice"):
                    phone_database.main(["--gh", str(target)])
            mocks["make"].assert_not_called()
            mocks["write_license"].assert_not_called()

    def test_reuses_the_existing_builder_and_notice_writer(self):
        with tempfile.TemporaryDirectory() as folder, patch.multiple(
                phone_database, desktop=lambda: ("", []), make=unittest.mock.DEFAULT,
                verify_pinned_model=unittest.mock.DEFAULT, write_license=unittest.mock.DEFAULT) as mocks:
            target = Path(folder) / "output"
            target.mkdir()
            (target / "lime.db").touch()
            database, notice = Path(folder) / "source.db", Path(folder) / "notice.txt"
            with patch.object(phone_database, "download_with_gh", side_effect=[database, notice]) as fetch:
                phone_database.main(["--gh", str(target)])
            self.assertEqual([item.args[:2] for item in fetch.call_args_list],
                             [phone_database.DATABASE, phone_database.LICENSE])
            mocks["make"].assert_called_once_with(database, target)
            mocks["verify_pinned_model"].assert_called_once_with(database, target / "lime.db")
            mocks["write_license"].assert_called_once_with(notice, target)


if __name__ == "__main__":
    unittest.main()
