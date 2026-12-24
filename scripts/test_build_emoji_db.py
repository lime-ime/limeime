#!/usr/bin/env python3
# test_build_emoji_db.py - unit tests for the emoji.db v2 build helper.
# Usage: python3 scripts/test_build_emoji_db.py

import importlib.util
import filecmp
import hashlib
import re
import sqlite3
import tempfile
import unittest
from pathlib import Path


SCRIPT_PATH = Path(__file__).with_name("build_emoji_db.py")


def load_builder():
    spec = importlib.util.spec_from_file_location("build_emoji_db", SCRIPT_PATH)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class BuildEmojiDbTests(unittest.TestCase):
    def test_build_from_files_copies_output_to_requested_targets(self):
        builder = load_builder()
        emoji_test = """
# group: Smileys & Emotion
# subgroup: face-smiling
1F600 ; fully-qualified # 😀 E1.0 grinning face
"""
        en_json = """
[
  {"hexcode": "1F600", "label": "grinning face", "tags": ["face", "grin"], "version": 1.0}
]
"""
        tw_json = """
[
  {"hexcode": "1F600", "label": "露齒笑臉", "tags": ["笑臉"]}
]
"""

        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            emoji_test_path = root / "emoji-test.txt"
            en_path = root / "en.json"
            tw_path = root / "zh-hant.json"
            output_path = root / "Database" / "emoji.db"
            android_copy = root / "LimeStudio" / "app" / "src" / "main" / "res" / "raw" / "emoji.db"
            emoji_test_path.write_text(emoji_test, encoding="utf-8")
            en_path.write_text(en_json, encoding="utf-8")
            tw_path.write_text(tw_json, encoding="utf-8")

            builder.build_from_files(
                emoji_test_path,
                en_path,
                tw_path,
                output_path,
                "17.0",
                "2026-05-09T00:00:00Z",
                [android_copy],
            )

            self.assertTrue(output_path.exists())
            self.assertTrue(android_copy.exists())
            self.assertTrue(filecmp.cmp(output_path, android_copy, shallow=False))

    def test_build_from_files_writes_database_from_local_sources(self):
        builder = load_builder()
        emoji_test = """
# group: Flags
# subgroup: country-flag
1F1EF 1F1F5 ; fully-qualified # 🇯🇵 E0.6 flag: Japan
"""
        en_json = """
[
  {"hexcode": "1F1EF-1F1F5", "label": "flag: Japan", "tags": ["flag", "Japan"], "version": 0.6}
]
"""
        tw_json = """
[
  {"hexcode": "1F1EF-1F1F5", "label": "日本國旗", "tags": ["國旗", "日本"]}
]
"""

        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            emoji_test_path = root / "emoji-test.txt"
            en_path = root / "en.json"
            tw_path = root / "zh-hant.json"
            output_path = root / "emoji.db"
            emoji_test_path.write_text(emoji_test, encoding="utf-8")
            en_path.write_text(en_json, encoding="utf-8")
            tw_path.write_text(tw_json, encoding="utf-8")

            builder.build_from_files(
                emoji_test_path,
                en_path,
                tw_path,
                output_path,
                "17.0",
                "2026-05-09T00:00:00Z",
            )

            with sqlite3.connect(output_path) as db:
                self.assertEqual(
                    ("🇯🇵", "日本國旗", "國旗|日本|國|旗|日|本"),
                    db.execute(
                        "SELECT value, name_tw, tags_tw FROM emoji_data"
                    ).fetchone(),
                )

    def test_parse_emoji_test_keeps_qualified_rows_with_group_order(self):
        builder = load_builder()
        text = """
# group: Smileys & Emotion
# subgroup: face-smiling
1F600 ; fully-qualified # 😀 E1.0 grinning face
263A FE0F ; minimally-qualified # ☺️ E0.6 smiling face
# group: Flags
# subgroup: country-flag
1F1EF 1F1F5 ; fully-qualified # 🇯🇵 E0.6 flag: Japan
"""

        rows = builder.parse_emoji_test(text)

        self.assertEqual(["1F600", "1F1EF-1F1F5"], [row["hexcode"] for row in rows])
        self.assertEqual(["😀", "🇯🇵"], [row["value"] for row in rows])
        self.assertEqual(["Smileys & Emotion", "Flags"], [row["group_name"] for row in rows])
        self.assertEqual([1, 2], [row["sort_order"] for row in rows])

    def test_parse_emojibase_records_accepts_label_tags_and_version(self):
        builder = load_builder()
        records = [
            {
                "hexcode": "1F1EF-1F1F5",
                "label": "flag: Japan",
                "tags": ["flag", "Japan"],
                "version": 0.6,
            },
            {
                "hexcode": "1F600",
                "annotation": "grinning face",
                "shortcodes": ["grinning"],
                "emojiVersion": 1.0,
            },
        ]

        parsed = builder.parse_emojibase_records(records)

        self.assertEqual("flag: Japan", parsed["1F1EF-1F1F5"]["label"])
        self.assertEqual(["flag", "Japan"], parsed["1F1EF-1F1F5"]["tags"])
        self.assertEqual(0.6, parsed["1F1EF-1F1F5"]["version"])
        self.assertEqual("grinning face", parsed["1F600"]["label"])
        self.assertEqual(["grinning"], parsed["1F600"]["tags"])
        self.assertEqual(1.0, parsed["1F600"]["version"])

    def test_build_rows_joins_sources_and_falls_back_cleanly(self):
        builder = load_builder()
        emoji_order = [
            {
                "hexcode": "1F600",
                "value": "😀",
                "group_name": "Smileys & Emotion",
                "subgroup": "face-smiling",
                "sort_order": 1,
            },
            {
                "hexcode": "1F1EF-1F1F5",
                "value": "🇯🇵",
                "group_name": "Flags",
                "subgroup": "country-flag",
                "sort_order": 2,
            },
        ]
        en = {
            "1F600": {
                "label": "grinning face",
                "tags": ["face", "grin"],
                "version": 1.0,
            },
            "1F1EF-1F1F5": {
                "label": "flag: Japan",
                "tags": ["flag", "Japan"],
                "version": 0.6,
            },
        }
        tw = {
            "1F1EF-1F1F5": {
                "label": "日本國旗",
                "tags": ["國旗", "日本"],
            },
        }

        rows = builder.build_rows(emoji_order, en, tw)

        self.assertEqual(["😀", "🇯🇵"], [row["value"] for row in rows])
        self.assertEqual("grinning face", rows[0]["name_tw"])
        self.assertEqual(["face", "grin"], rows[0]["tags_tw"])
        self.assertEqual("1F1EF,1F1F5", rows[1]["cp"])
        self.assertEqual("日本國旗", rows[1]["name_tw"])
        self.assertEqual(["國旗", "日本"], rows[1]["tags_tw"])

    def test_write_database_creates_schema_metadata_and_cjk_tokens(self):
        builder = load_builder()
        rows = [
            {
                "value": "🇯🇵",
                "cp": "1F1EF,1F1F5",
                "group_name": "Flags",
                "subgroup": "country-flag",
                "sort_order": 1,
                "name_en": "flag: Japan",
                "name_tw": "日本國旗",
                "tags_en": ["flag", "Japan"],
                "tags_tw": ["國旗", "日本"],
                "version": 0.6,
            }
        ]

        with tempfile.TemporaryDirectory() as tmpdir:
            db_path = Path(tmpdir) / "emoji.db"
            builder.write_database(db_path, rows, "17.0-2", "2026-05-09T00:00:00Z")

            with sqlite3.connect(db_path) as db:
                tables = {
                    row[0]
                    for row in db.execute(
                        "SELECT name FROM sqlite_master WHERE type='table'"
                    )
                }
                self.assertIn("emoji_data", tables)
                self.assertIn("im", tables)
                self.assertNotIn("emoji_fts", tables)

                emoji_row = db.execute(
                    "SELECT value, tags_tw FROM emoji_data WHERE value = ?",
                    ("🇯🇵",),
                ).fetchone()
                self.assertEqual("🇯🇵", emoji_row[0])
                self.assertEqual("國旗|日本|國|旗|日|本", emoji_row[1])

                metadata = dict(
                    db.execute(
                        "SELECT title, desc FROM im WHERE code = 'emoji'"
                    ).fetchall()
                )
                self.assertEqual("17.0-2", metadata["version"])
                self.assertEqual("Emoji 17.0 Dataset", metadata["name"])
                self.assertEqual("1", metadata["amount"])


REPOSITORY = SCRIPT_PATH.parent.parent
# Without the names, which come last in tags_tw. char(57344) is their mark.
OLD_ROWS = """SELECT value||'|'||cp||'|'||group_name||'|'||subgroup||'|'||sort_order||'|'||name_en||'|'||name_tw
    ||'|'||tags_en||'|'||substr(tags_tw, 1, instr(tags_tw||'|'||char(57344), '|'||char(57344)) - 1)||'|'||CAST(ROUND(version*10) AS INTEGER) FROM emoji_data
    WHERE instr(value, char(65039)) = 0 OR instr(value, char(8205)) > 0 OR instr(value, char(8419)) > 0 ORDER BY sort_order"""


class VariationSelectorTests(unittest.TestCase):
    """emojibase writes ❤️ as 2764, emoji-test.txt as 2764 FE0F. The builder left out these emoji until LIME 6.1.38."""

    ORDER = "# group: Symbols\n# subgroup: heart\n2764 FE0F ; fully-qualified # ❤️ E0.6 red heart\n"

    def test_emoji_gets_its_record_and_keeps_its_code(self):
        builder = load_builder()
        rows = builder.build_rows(builder.parse_emoji_test(self.ORDER),
                                  {"2764": {"label": "red heart", "tags": ["love"], "version": 0.6}},
                                  {"2764": {"label": "愛心", "tags": ["心"]}})
        self.assertEqual([("❤️", "2764,FE0F", "red heart", "愛心")],
                         [(row["value"], row["cp"], row["name_en"], row["name_tw"]) for row in rows])

    def test_exact_record_comes_first(self):
        records = {"2764": {"label": "without"}, "2764-FE0F": {"label": "exact"}}
        self.assertEqual("exact", load_builder().find_record(records, "2764-FE0F")["label"])

    def test_emoji_without_a_record_stops_the_build(self):
        builder = load_builder()
        with self.assertRaisesRegex(ValueError, "2764-FE0F"):
            builder.build_rows(builder.parse_emoji_test(self.ORDER), {}, {})

    def test_skin_tones_are_left_out(self):
        order = "# group: People & Body\n# subgroup: hands\n1F44B 1F3FB ; fully-qualified # 👋🏻 E1.0 waving hand\n"
        builder = load_builder()
        self.assertEqual([], builder.build_rows(builder.parse_emoji_test(order), {}, {}))


class NamesTests(unittest.TestCase):
    """More names of an emoji. Each one counts only as the complete word."""

    def test_names_come_after_the_tags_with_the_mark_and_without_single_characters(self):
        builder = load_builder()
        row = {"value": "🇰🇷", "cp": "1F1F0,1F1F7", "group_name": "Flags", "subgroup": "country-flag", "sort_order": 1,
               "name_en": "flag: South Korea", "name_tw": "南韓國旗", "tags_en": ["flag"], "tags_tw": ["南韓"], "version": 0.6}
        builder.add_names([row], builder.parse_names("# comment\n\n韓國\t🇰🇷\n大韓民國, 🇰🇷 # another one\n"))
        with tempfile.TemporaryDirectory() as tmpdir:
            path = Path(tmpdir) / "emoji.db"
            builder.write_database(path, [row], "17.0-2", "2026-05-09T00:00:00Z")
            with sqlite3.connect(path) as db:
                self.assertEqual([("南韓|南|韓|\ue000韓國|\ue000大韓民國",)], db.execute("SELECT tags_tw FROM emoji_data").fetchall())

    def test_names_have_the_characters_of_the_search(self):
        self.assertEqual({"台灣": "🇹🇼", "秘魯": "🇵🇪"}, load_builder().parse_names("臺灣 🇹🇼\n祕魯 🇵🇪"))

    def test_wrong_names_stop_the_build(self):
        builder = load_builder()
        for text in ("韓國", "韓國 🇰🇷 🇰🇵", "韓 🇰🇷", "Korea 🇰🇷", "韓國 🇰🇷\n韓國 🇰🇵", "台灣 🇹🇼\n臺灣 🇹🇼"):
            with self.subTest(text), self.assertRaisesRegex(ValueError, "of the names"):
                builder.parse_names(text)
        with self.assertRaisesRegex(ValueError, "韓國"):
            builder.add_names([{"value": "🇯🇵"}], {"韓國": "🇰🇷"})

    def test_apps_look_for_the_same_mark_and_characters(self):
        for source, mark in (("LimeStudio/app/src/main/java/org/limeime/limedb/LimeDB.java", '"\\uE000"'),
                             ("LimeIME-iOS/Shared/Database/LimeDB.swift", '"\\u{E000}"')):
            text = (REPOSITORY / source).read_text(encoding="utf-8")
            self.assertEqual([mark], re.findall(r"EMOJI_NAME_MARK = (.*?);?\n", text), source)
        self.assertEqual("\ue000", load_builder().NAME_MARK)


class ShippedFileTests(unittest.TestCase):
    """The file in both apps."""

    def query(self, sql):
        path = REPOSITORY / "LimeStudio/app/src/main/res/raw/emoji.db"
        connection = sqlite3.connect(f"{path.as_uri()}?mode=ro", uri=True)
        self.addCleanup(connection.close)
        return connection.execute(sql).fetchall()

    def test_every_emoji_is_there_once(self):
        self.assertEqual([(1914, 1914)], self.query(
            "SELECT COUNT(*), COUNT(DISTINCT replace(value, char(65039), '')) FROM emoji_data"))
        self.assertEqual({"❤️": "愛心", "☀️": "太陽", "✈️": "飛機"}, dict(self.query(
            "SELECT value, name_tw FROM emoji_data WHERE value IN ('❤️', '☀️', '✈️')")))

    def test_the_search_may_change_the_typed_characters(self):
        """The apps look for 台 and 秘 if somebody types 臺 and 祕. An emoji with 臺 or 祕 would never be found."""
        self.assertEqual([], self.query("SELECT value FROM emoji_data WHERE name_tw||tags_tw LIKE '%臺%' OR name_tw||tags_tw LIKE '%祕%'"))

    def test_file_has_the_names_of_the_list(self):
        """Somebody who changes the list must also build the file."""
        builder = load_builder()
        names = builder.parse_names((REPOSITORY / "scripts/emoji_names.txt").read_text(encoding="utf-8-sig"))
        self.assertTrue(names)
        found = {}
        for value, tags in self.query("SELECT value, tags_tw FROM emoji_data"):
            found.update((tag[1:], value) for tag in tags.split("|") if tag.startswith(builder.NAME_MARK))
        self.assertEqual(names, found)

    def test_rows_of_lime_6_1_38_are_unchanged(self):
        rows = [row[0] for row in self.query(OLD_ROWS)]
        self.assertEqual(1707, len(rows))
        self.assertEqual("542556c39cabbc3e2b0149c563e2c76236f8c59d69d301bfc2ae2d5692ccea7c",
                         hashlib.sha256("\n".join(rows).encode()).hexdigest())

    def test_apps_expect_the_version_of_the_file(self):
        """With another text, LIME would never copy the file, or copy it each time."""
        self.assertEqual([(load_builder().DATA_VERSION,)],
                         self.query("SELECT desc FROM im WHERE code = 'emoji' AND title = 'version'"))
        for source in ("LimeStudio/app/src/main/java/org/limeime/limedb/LimeDB.java",
                       "LimeIME-iOS/Shared/Database/LimeDB.swift"):
            text = (REPOSITORY / source).read_text(encoding="utf-8")
            self.assertEqual([load_builder().DATA_VERSION], re.findall(r'EMOJI_DATA_VERSION = "(.*?)"', text), source)


if __name__ == "__main__":
    unittest.main()
