#!/usr/bin/env python3
"""Every root of every released table has a key on its keyboard, on Android, iPhone and iPad.

A root is a character that a code with a Chinese character uses. The table itself names its
keyboard. The keyboards that a user can choose instead are in OTHER_KEYBOARDS.
"""

from __future__ import annotations

import json
import re
import sqlite3
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATABASE = ROOT / "Database"
ANDROID = ROOT / "LimeStudio/app/src/main/res/xml"
IOS = ROOT / "LimeIME-iOS/LimeKeyboard/Layouts"
KEYBOARDS = ROOT / "LimeStudio/app/src/androidTest/res/raw/lime.db"

# An empty database for new users, no table of an input method.
NO_TABLE = {"lime.zip"}
# getKeyboardConfig has these two in the code on both platforms.
FIXED = {"wb": "lime_wb", "hs": "lime_hs"}
OTHER_KEYBOARDS = {
    "cj": ["lime_cj", "lime_cj_number"],
    "cj4": ["lime_cj", "lime_cj_number"],
    "cj5": ["lime_cj", "lime_cj_number"],
    "ecj": ["lime_cj", "lime_cj_number"],
    "scj": ["lime_cj", "lime_cj_number"],
    "dayi": ["lime_dayi", "lime_dayi_sym"],
    "array": ["lime_array", "lime_array_number"],
    "array10": ["phone_simple", "computer_simple"],
    "pinyin": ["lime", "lime_number"],
    "phonetic": ["lime_phonetic", "lime_et_41"],
}
# The 41 keys of 倚天 and the roots of the 注音 table behind them, as in ETEN_KEY_REMAP of LimeDB.
ETEN = dict(zip("81v2uzrc9bdxasiqoknwme,j.l7634f0p;/-yh5tg", "abcdefghijklmnopqrstuvwxyz12347890-=;',./"))
# (tables, layouts, roots, reason). A line that is not needed any more is an error.
ALLOWED = [
    (r"dayiuni", r"lime_dayi(_sym)?(_ipad_narrow)?", "=",
     "Codes with = give symbols and 13 number characters such as =0 for 十. Only the large iPad has the key."),
    (r"dayiuni", r"lime_dayi(_sym)?(_ipad.*)?", "@\\",
     "10 codes for units such as 糎, which all begin with = too."),
    (r"array\.limedb|array\.zip", r"lime_array(_ipad.*)?", "68",
     "w1 to w0 give symbols and a few units such as 糎. The default keyboard has the number row."),
    (r"pinyin", r"lime", "23456",
     "The tones need the number row, which the default keyboard has."),
]


def is_chinese(word: str) -> bool:
    return bool(word) and all(
        0x3400 <= ord(c) <= 0x9FFF or 0xF900 <= ord(c) <= 0xFAFF or 0x20000 <= ord(c) <= 0x3FFFF for c in word)


def read_table(archive: Path, folder: Path) -> tuple[str, str, set[str]]:
    """The input method, its keyboard and its roots."""
    with zipfile.ZipFile(archive) as z:
        names = [n for n in z.namelist() if n.endswith(".db")]
        assert len(names) == 1, f"{archive.name}: {names}"
        file = folder / (archive.name + ".db")
        file.write_bytes(z.read(names[0]))
    db = sqlite3.connect(file)
    try:
        code, keyboard = db.execute("select code, keyboard from im where title='keyboard'").fetchone()
        tables = [n for (n,) in db.execute("select name from sqlite_master where type='table'")]
        table = next(n for n in (code, "custom") if n in tables)
        roots: set[str] = set()
        for typed, word in db.execute(f'select code, word from "{table}"'):
            if typed and is_chinese(word):
                roots.update(typed.lower())
        return code, keyboard, roots
    finally:
        db.close()


def android_keys(layout: str) -> set[str]:
    result: set[str] = set()
    for key in ET.parse(ANDROID / f"{layout}.xml").iter("Key"):
        attributes = {name.split("}")[-1]: value for name, value in key.attrib.items()}
        result.update(chr(int(c)) for c in attributes.get("codes", "").split(",") if c.isdigit())
        popup = attributes.get("popupCharacters", "")
        if not popup.startswith("@"):
            popup = re.sub(r"\\(.)", lambda m: "\n" if m[1] == "n" else m[1], popup)
            result.update(popup.split("\n")[0])
    return result


def ios_keys(layout: str) -> set[str]:
    result: set[str] = set()
    for row in json.loads((IOS / f"{layout}.json").read_text(encoding="utf-8-sig"))["rows"]:
        for key in row["keys"]:
            result.update(chr(c) for c in (key["code"], key.get("longPressCode") or 0) if c > 0)
            result.update((key.get("popupCharacters") or "").split("\n")[0])
    return result


def layouts(base: str):
    yield "Android", base, android_keys(base)
    yield "iPhone", base, ios_keys(base)
    for suffix in ("_ipad", "_ipad_narrow"):
        # The number pads have no file for the iPad; it shows the one of the iPhone.
        if base not in ("phone_simple", "computer_simple"):
            yield "iPad", base + suffix, ios_keys(base + suffix)


class LayoutRootsTest(unittest.TestCase):
    maxDiff = None

    def test_every_root_of_every_released_table_has_a_key(self):
        archives = sorted(p for p in DATABASE.iterdir()
                          if p.suffix in (".zip", ".limedb") and p.name not in NO_TABLE)
        self.assertGreater(len(archives), 25)
        db = sqlite3.connect(f"file:{KEYBOARDS}?mode=ro", uri=True)
        base_layout = dict(db.execute("select code, imkb from keyboard")) | FIXED
        db.close()

        missing: list[str] = []
        used = set()
        with tempfile.TemporaryDirectory() as folder:
            for archive in archives:
                code, keyboard, roots = read_table(archive, Path(folder))
                self.assertTrue(roots, archive.name)
                for base in sorted({base_layout[keyboard], *OTHER_KEYBOARDS.get(code, [])}):
                    typed = {ETEN[root] for root in roots} if base == "lime_et_41" else roots
                    for platform, layout, keys in layouts(base):
                        for root in sorted(typed - keys):
                            rules = [i for i, (tables, names, allowed, _) in enumerate(ALLOWED)
                                     if re.match(tables, archive.name) and re.fullmatch(names, layout)
                                     and root in allowed]
                            used.update((i, root) for i in rules)
                            if not rules:
                                missing.append(f"{archive.name}: {root} on {layout} ({platform})")
        self.assertEqual([], missing)
        expected = {(i, root) for i, rule in enumerate(ALLOWED) for root in rule[2]}
        self.assertEqual(set(), expected - used, "allowed exceptions that are not needed any more")


if __name__ == "__main__":
    unittest.main()
