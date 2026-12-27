#!/usr/bin/env python3
"""Make the lime.db of LIME 7 for a phone, with the language model of DIME. LIME does not keep this file in its repository.

  python3 scripts/phone_database.py                 downloads lime.db of DIME and writes LimeIME-iOS/Model
  python3 scripts/phone_database.py FILE FOLDER     the same from a downloaded lime.db of DIME, into another folder
  python3 scripts/phone_database.py --gh FOLDER   reads the pinned inputs with gh and writes a model for CI
  python3 scripts/phone_database.py --check FILE    the build asks if the file is complete

It needs only what a Mac with Xcode has, and native/lime-core. The model stays as it is. The index of 快拼 comes from lime-core. The
input tables and the related words go, because LIME downloads or imports its tables. The emoji go too, because lime-core has them. The
tables of the desktop programs belong to the common schema of lime-core, so they stay without rows.
"""
import re
import sqlite3
import subprocess
import sys
import tempfile
from base64 import b64decode
from contextlib import closing
from hashlib import sha256
from itertools import zip_longest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CORE = ROOT / "native/lime-core"
MODEL = ROOT / "LimeIME-iOS/Model"
SOURCE_REPO = "jrywu/DIME"
SOURCE_REV = "c21db6d6e91aea43372fd87425cff67cb5082f1e"
SOURCE = f"https://raw.githubusercontent.com/{SOURCE_REPO}/{SOURCE_REV}/installer/"
# The name there, its SHA-256
DATABASE = "lime.db", "a404b44eb1b8058a0efcc4899f5e103444a9c2f5090e2644a8fe4d850f7c912e"
LICENSE = "Phrase-LICENSE.txt", "12ece5cddd6694b8bad75825920880818a7c748e638fedefa2cd4cb2c7633960"
# `metadata` and the number of rows of this model. Another SQLite can write other bytes, so the finished file has no fixed SHA-256.
NUMBER, ROWS = "2", 603_758
CHANGES = """LIME 的修改說明：LIME 7 的 lime.db 取自 DIME 專案的「DIME 智慧選字詞庫」（lime.db）。
LIME 移除輸入法字根、關聯字和表情符號的資料列，並加上快拼索引。保留的詞和分數未經修改。以下是 DIME 的完整授權及來源聲明。

"""


class Problem(Exception):
    """A message for the developer. No stack trace is necessary."""


def tables(db):
    """The input tables, by their columns."""
    names = [name for name, in db.execute("SELECT name FROM sqlite_master WHERE type='table' ORDER BY name")]
    return [name for name in names if {"code", "code3r", "word", "score", "basescore"} <= {row[1] for row in db.execute(f"PRAGMA table_info([{name}])")}]


def desktop():
    """The statements of lime-core for the tables of the desktop programs, and the names of these tables"""
    file = CORE / "src/common/desktop.sql"
    if not file.is_file():
        raise Problem("native/lime-core is empty. Run: git submodule update --init native/lime-core")
    text = file.read_text(encoding="utf-8-sig")
    return text, re.findall(r"^CREATE TABLE IF NOT EXISTS \[(\w+)\]", text, re.MULTILINE)


def model_of(db):
    return db.execute("SELECT count(basescore), total(basescore), count(*) FROM ngram").fetchone()


def make(source: Path, target: Path) -> None:
    """`source` is a supplied lime.db without the index of 快拼."""
    statements, names = desktop()
    target.mkdir(parents=True, exist_ok=True)
    work = target / "lime.db.new"
    try:
        subprocess.run([sys.executable, "-I", str(CORE / "scripts/build_quick_index.py"), "--without-related", str(source), str(source), str(work)], check=True)
        with closing(sqlite3.connect(str(work), isolation_level=None)) as db:
            model = model_of(db)
            db.executescript(statements)
            for name in sorted({*tables(db), *names}):
                db.execute(f"DELETE FROM [{name}]")
                db.execute("DELETE FROM im WHERE code=?", (name,))
            db.execute("DELETE FROM emoji_data")
            db.execute("INSERT INTO emoji_fts(emoji_fts) VALUES('rebuild')")
            db.execute("DELETE FROM sqlite_sequence")
            db.execute("VACUUM")
            if model != model_of(db) or db.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
                raise Problem("the result is not correct")
        check(work)
        work.replace(target / "lime.db")
    finally:
        work.unlink(missing_ok=True)


def check(file: Path) -> None:
    """The content of the finished file"""
    if not file.is_file():
        raise Problem(f"{file} is missing. LIME 7 needs it. Run: python3 scripts/phone_database.py")
    names = desktop()[1]
    try:
        with closing(sqlite3.connect(f"{file.resolve().as_uri()}?mode=ro&immutable=1", uri=True)) as db:
            present = {name for name, in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
            number, values = db.execute("PRAGMA user_version").fetchone()[0], dict(db.execute("SELECT key,value FROM metadata"))
            wrong = [text for text, is_right in [
                (f"user_version is {number}", number == 105),
                (f"ngram_data is {values.get('ngram_data')}", values.get("ngram_data") == NUMBER),
                ("the model is not complete", model_of(db)[::2] == (ROWS, ROWS)),
                ("the model has learned words", not db.execute("SELECT 1 FROM ngram WHERE userscore<>0 OR customorder IS NOT NULL LIMIT 1").fetchone()),
                ("the index of 快拼 is missing", values.get("quick") == "1" and all(db.execute(f"SELECT 1 FROM {name} LIMIT 1").fetchone() for name in ("quick", "quick_keys"))),
                ("tables of the common schema are missing", present >= set(names)),
                ("an input table has rows", not any(db.execute(f"SELECT 1 FROM [{name}] LIMIT 1").fetchone() for name in {*tables(db), *names, "related", "im"} & present)),
            ] if not is_right]
    except sqlite3.Error as error:
        wrong = [str(error)]
    if wrong:
        raise Problem(f"{file} is not the lime.db of this LIME 7: {', '.join(wrong)}. Run: python3 scripts/phone_database.py")


def download(name: str, digest: str, folder: Path) -> Path:
    file = folder / name
    print(f"Downloading {SOURCE}{name}", flush=True)
    result = subprocess.run(["/usr/bin/curl", "--fail", "--location", "--silent", "--show-error", "--retry", "3", "--max-time", "600", "--output", str(file), SOURCE + name])
    if result.returncode:
        raise Problem("the download failed")
    return checked_download(file, digest)


def checked_download(file: Path, digest: str) -> Path:
    if sha256(file.read_bytes()).hexdigest() != digest:
        raise Problem(f"the downloaded {file.name} is another file than expected")
    return file


def download_with_gh(name: str, digest: str, folder: Path) -> Path:
    path = f"repos/{SOURCE_REPO}/contents/installer/{name}?ref={SOURCE_REV}"
    try:
        blob = subprocess.check_output(["gh", "api", path, "--jq", ".sha"], timeout=60).decode("ascii").strip()
        if not re.fullmatch(r"[0-9a-f]{40}", blob):
            raise Problem(f"GitHub CLI returned no blob for {name}")
        # The JSON blob endpoint can return binary data that the CLI cannot write as a raw response.
        content = subprocess.check_output(
            ["gh", "api", f"repos/{SOURCE_REPO}/git/blobs/{blob}", "--jq", ".content"], timeout=600)
        data = b64decode(content.replace(b"\n", b""), validate=True)
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        raise Problem(f"GitHub CLI could not read the pinned {name}: {error}") from error
    file = folder / name
    file.write_bytes(data)
    checked_download(file, digest)
    print(f"{name}: SHA-256 {digest} verified at {SOURCE_REV}", flush=True)
    return file


def verify_pinned_model(source: Path, prepared: Path) -> None:
    query = "SELECT context,word,basescore,userscore,customorder FROM ngram ORDER BY context,word"
    source_uri = f"{source.resolve().as_uri()}?mode=ro&immutable=1"
    prepared_uri = f"{prepared.resolve().as_uri()}?mode=ro&immutable=1"
    with closing(sqlite3.connect(source_uri, uri=True)) as original, closing(sqlite3.connect(prepared_uri, uri=True)) as result:
        for db in (original, result):
            versions = dict(db.execute("SELECT key,value FROM metadata"))
            if (db.execute("PRAGMA user_version").fetchone() != (105,)
                    or (versions.get("ngram_schema"), versions.get("ngram_data")) != ("3", NUMBER)):
                raise Problem("the database does not have the pinned common model schema")
        if any(left != right for left, right in zip_longest(original.execute(query), result.execute(query))):
            raise Problem("the prepared model rows differ from the pinned source")
        count = result.execute("SELECT count(*) FROM ngram").fetchone()[0]
    print(f"All {count:,} ngram rows and scores match the pinned source", flush=True)


def write_license(source: Path, target: Path) -> None:
    folder = target / "licenses"
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "ld_model.txt").write_text(CHANGES + source.read_text(encoding="utf-8-sig"), encoding="utf-8")


def main(arguments) -> None:
    if arguments[:1] == ["--check"] and len(arguments) == 2:
        return check(Path(arguments[1]))
    via_gh = arguments[:1] == ["--gh"]
    if len(arguments) not in (0, 2) or arguments[:1] == ["--check"]:
        raise Problem(__doc__)
    desktop()
    fetch = download_with_gh if via_gh else download
    target = Path(arguments[1]) if arguments else MODEL
    with tempfile.TemporaryDirectory() as folder:
        scratch = Path(folder)
        source = Path(arguments[0]) if arguments and not via_gh else fetch(*DATABASE, scratch)
        notice = fetch(*LICENSE, scratch)
        make(source, target)
        if via_gh:
            verify_pinned_model(source, target / "lime.db")
        write_license(notice, target)
    print(f"{target / 'lime.db'}: {(target / 'lime.db').stat().st_size:,} bytes, {ROWS:,} rows of the model")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Problem as problem:
        # Xcode shows a line with "error:" in its list.
        sys.exit(f"error: LIME 7: {problem}")
    except subprocess.CalledProcessError as problem:
        sys.exit(f"error: LIME 7: {Path(problem.cmd[2]).name} failed")
