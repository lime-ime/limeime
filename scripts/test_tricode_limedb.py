#!/usr/bin/env python3
"""Regression tests for the source-backed Tricode downloadable database."""

from __future__ import annotations

import contextlib
import hashlib
import importlib.util
import sqlite3
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Database" / "tricode-20260816.2.cin"
ARCHIVE = ROOT / "Database" / "tricode.limedb"
HANCONVERT = ROOT / "LimeStudio/app/src/main/res/raw/hanconvertv2.db"
# The published archive keeps the scores of the hanconvertv2.db that it was built from. A newer hanconvertv2.db changes the
# scores of the next build, but not the archive that users already have. So the archive is compared with these scores.
# extract_tricode_basescores.py made the file from that hanconvertv2.db, not from the archive.
PUBLISHED_BASESCORES = ROOT / "scripts/data/tricode_basescores.tsv"
BUILDER_PATH = ROOT / "scripts" / "build_tricode_db.py"
ORDER_GATE_PATH = ROOT / "scripts" / "test_limedb_order.py"
PR_WORKFLOW = ROOT / ".github" / "workflows" / "database-integrity.yml"
RELEASE_WORKFLOW = ROOT / ".github" / "workflows" / "new_release.yml"
ANDROID_CATALOG = (
    ROOT
    / "LimeStudio/app/src/main/java/org/limeime/ui/view/ImInstallFragment.java"
)
IOS_CATALOG = ROOT / "LimeIME-iOS/LimeSettings/IMCatalog.swift"
LICENSE_PATH = ROOT / "LICENSE.md"
SOURCE_SHA256 = "9240641bc03d73f5a2ed1aa41fda65307495db181e2d3ce5aecf13e692aff478"


def load_builder():
    spec = importlib.util.spec_from_file_location("build_tricode_db", BUILDER_PATH)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Cannot load {BUILDER_PATH}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_order_gate():
    spec = importlib.util.spec_from_file_location("test_limedb_order", ORDER_GATE_PATH)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Cannot load {ORDER_GATE_PATH}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def published_basescores() -> dict[str, int]:
    lines = PUBLISHED_BASESCORES.read_text(encoding="utf-8").splitlines()
    rows = [line.split("\t") for line in lines if not line.startswith("# ")]
    return {word: int(score) for word, score in rows}


def read_all(database: Path) -> dict[str, list]:
    with contextlib.closing(sqlite3.connect(database)) as connection:
        return {
            "schema": connection.execute("SELECT type, name, sql FROM sqlite_master ORDER BY name").fetchall(),
            "custom": connection.execute("SELECT * FROM custom ORDER BY _id").fetchall(),
            "im": connection.execute("SELECT * FROM im ORDER BY _id").fetchall(),
        }


class TricodeSourceTest(unittest.TestCase):
    def test_percent_version_is_canonical(self):
        source = "#版本：v.older\n%version v.current\n%selkey 1234567890\n%keyname begin\na\tＡ\n%keyname end\n%chardef begin\na\t字\n%chardef end\n"
        with tempfile.TemporaryDirectory() as temporary_directory:
            path = Path(temporary_directory) / "version.cin"
            path.write_text(source, encoding="utf-8")
            self.assertEqual("v.current", load_builder().parse_cin(path)["version"])

    def test_committed_source_is_the_reviewed_20260816_2_table(self):
        self.assertTrue(SOURCE.is_file(), f"missing authoritative source: {SOURCE}")
        self.assertEqual(SOURCE_SHA256, hashlib.sha256(SOURCE.read_bytes()).hexdigest())

        parsed = load_builder().parse_cin(SOURCE)
        self.assertEqual("v.20260816.2", parsed["version"])
        self.assertEqual("1234567890", parsed["selkey"])
        self.assertEqual(31, len(parsed["keynames"]))
        self.assertEqual(23_359, len(parsed["rows"]))
        self.assertEqual(len(parsed["rows"]), len(set(parsed["rows"])))

    def test_order_gate_matches_builder_normalization(self):
        source = "%chardef begin\n ABC \t 字 \nabc\t字\nX Y\n# comment\n%chardef end\n"
        with tempfile.TemporaryDirectory() as temporary_directory:
            path = Path(temporary_directory) / "synthetic.cin"
            path.write_text(source, encoding="utf-8")
            self.assertEqual(
                [("abc", "字"), ("x", "Y")],
                load_order_gate().parse_tricode_cin(path),
            )


class TricodeBuildTest(unittest.TestCase):
    def build(self, output: Path) -> None:
        subprocess.run(
            [
                sys.executable,
                str(BUILDER_PATH),
                "--cin",
                str(SOURCE),
                "--out",
                str(output),
                "--date",
                "2026-08-05 00:00:00 +0800",
            ],
            cwd=ROOT,
            check=True,
            capture_output=True,
            text=True,
        )

    def test_repeated_builds_are_byte_identical(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            first = Path(temporary_directory) / "first.limedb"
            second = Path(temporary_directory) / "second.limedb"
            self.build(first)
            time.sleep(2.1)
            self.build(second)
            self.assertEqual(first.read_bytes(), second.read_bytes())

    def test_default_build_uses_the_committed_source(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            output = Path(temporary_directory) / "default-source.limedb"
            subprocess.run(
                [
                    sys.executable,
                    str(BUILDER_PATH),
                    "--out",
                    str(output),
                    "--date",
                    "2026-08-05 00:00:00 +0800",
                ],
                cwd=ROOT,
                check=True,
                capture_output=True,
                text=True,
            )
            with zipfile.ZipFile(output) as archive:
                archive.extract("tricode.db", temporary_directory)
            database = Path(temporary_directory) / "tricode.db"
            with contextlib.closing(sqlite3.connect(database)) as connection:
                rows = connection.execute(
                    "SELECT code, word FROM custom ORDER BY _id ASC"
                ).fetchall()
                basescores = connection.execute(
                    "SELECT word, basescore FROM custom ORDER BY _id ASC"
                ).fetchall()
                metadata = dict(
                    connection.execute(
                        "SELECT title, desc FROM im WHERE code = 'tricode'"
                    ).fetchall()
                )
            self.assertEqual(load_builder().parse_cin(SOURCE)["rows"], rows)
            self.assertEqual("v.20260816.2", metadata.get("version"))

            # A new build takes the scores of today, not those of the published archive.
            with contextlib.closing(sqlite3.connect(HANCONVERT)) as connection:
                today = dict(connection.execute("SELECT code, score FROM TCSC").fetchall())
            self.assertEqual([(word, today.get(word, 0)) for _, word in rows], basescores)

    def test_published_archive_can_be_built_again(self):
        """With its own scores and date, the builder gives the same schema, rows and metadata.

        The bytes can differ, because SQLite writes its own version into each file.
        """
        builder = load_builder()
        cin = builder.parse_cin(SOURCE)
        with tempfile.TemporaryDirectory() as temporary_directory:
            with zipfile.ZipFile(ARCHIVE) as archive:
                archive.extract("tricode.db", temporary_directory)
            published = read_all(Path(temporary_directory) / "tricode.db")
            date = next(row[3] for row in published["im"] if row[2] == "import")
            again = Path(temporary_directory) / "again.db"
            builder.build_inner_db(again, cin, published_basescores(), date, cin["version"])
            self.assertEqual(published, read_all(again))

    def test_committed_archive_matches_source_order_and_metadata(self):
        builder = load_builder()
        expected_rows = builder.parse_cin(SOURCE)["rows"]
        expected_basescores = published_basescores()
        self.assertEqual(set(), expected_basescores.keys() - {word for _, word in expected_rows})
        with tempfile.TemporaryDirectory() as temporary_directory:
            with zipfile.ZipFile(ARCHIVE) as archive:
                self.assertEqual(["tricode.db"], archive.namelist())
                archive.extract("tricode.db", temporary_directory)

            database = Path(temporary_directory) / "tricode.db"
            with contextlib.closing(sqlite3.connect(database)) as connection:
                self.assertEqual("ok", connection.execute("PRAGMA integrity_check").fetchone()[0])
                actual_rows = connection.execute(
                    "SELECT _id, code, code3r, word, related, score, basescore "
                    "FROM custom ORDER BY _id ASC"
                ).fetchall()
                self.assertEqual(len(expected_rows), len(actual_rows))
                for expected_id, ((expected_code, expected_word), actual) in enumerate(
                    zip(expected_rows, actual_rows), 1
                ):
                    self.assertEqual(expected_id, actual[0])
                    self.assertEqual(expected_code, actual[1])
                    self.assertEqual("", actual[2])
                    self.assertEqual(expected_word, actual[3])
                    self.assertIsNone(actual[4])
                    self.assertEqual(0, actual[5])
                    self.assertEqual(expected_basescores.get(expected_word, 0), actual[6])

                indexes = {
                    row[1]
                    for row in connection.execute("PRAGMA index_list(custom)").fetchall()
                }
                self.assertIn("custom_idx_code", indexes)

                metadata = dict(
                    connection.execute(
                        "SELECT title, desc FROM im WHERE code = 'tricode'"
                    ).fetchall()
                )
                self.assertEqual("v.20260816.2", metadata.get("version"))
                self.assertEqual("23359", metadata.get("amount"))
                self.assertEqual(
                    "https://3code-type.github.io/3code.cin", metadata.get("source")
                )
                self.assertEqual("1234567890", metadata.get("selkey"))


class TricodeWorkflowTest(unittest.TestCase):
    def test_android_catalog_matches_committed_archive(self):
        catalog = ANDROID_CATALOG.read_text(encoding="utf-8")
        self.assertIn(
            'new CloudVariant("三碼字元", "23,359", "355 KB",',
            catalog,
        )

    def test_catalog_changes_trigger_database_integrity(self):
        workflow = PR_WORKFLOW.read_text(encoding="utf-8")
        self.assertIn(
            '"LimeStudio/app/src/main/java/org/limeime/ui/view/ImInstallFragment.java"',
            workflow,
        )
        self.assertIn(
            '"LimeIME-iOS/LimeSettings/IMCatalog.swift"',
            workflow,
        )

    def test_ios_catalog_matches_committed_archive(self):
        catalog = IOS_CATALOG.read_text(encoding="utf-8")
        self.assertIn('name: "三碼字元"', catalog)
        self.assertIn("recordCount: 23_359, compressedKB: 355", catalog)

    def test_license_attribution_is_version_independent(self):
        tricode_row = next(
            line
            for line in LICENSE_PATH.read_text(encoding="utf-8").splitlines()
            if "三碼輸入法 table (`tricode`)" in line
        )
        self.assertIn("https://3code-type.github.io/", tricode_row)
        self.assertNotRegex(tricode_row, r"\bv\.\d{8}\.\d+\b")

    def test_pr_and_release_workflows_run_tricode_gate(self):
        command = "python3 scripts/test_tricode_limedb.py"
        self.assertIn(command, PR_WORKFLOW.read_text(encoding="utf-8"))
        self.assertIn(command, RELEASE_WORKFLOW.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
