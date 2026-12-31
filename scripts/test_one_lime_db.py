#!/usr/bin/env python3
"""LIME 7 has one supplied lime.db, the one of scripts/phone_database.py, and each build packages it. No network and no build."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "LimeStudio/app"


class OneLimeDb(unittest.TestCase):
    def test_the_android_app_sources_have_no_database_with_supplied_data(self):
        found = [file.relative_to(APP).as_posix() for folder in APP.glob("src/*") if folder.name not in ("test", "androidTest")
                 for file in folder.rglob("*.db")]
        # Both are empty files for the export of one table.
        self.assertEqual(sorted(found), ["src/main/res/raw/blank.db", "src/main/res/raw/blankrelated.db"])

    def test_the_android_build_always_makes_and_packages_the_model(self):
        gradle = (APP / "build.gradle").read_text(encoding="utf-8")
        self.assertIn("tasks.register('makeLimeDatabase', MakeLimeDatabase)", gradle)
        self.assertIn("addGeneratedSourceDirectory(model)", gradle)
        self.assertNotIn("lime7Model", gradle)

    def test_no_code_names_the_database_of_lime6(self):
        found = [file.name for file in APP.glob("src/main/java/**/*.java") if "R.raw.lime." in file.read_text(encoding="utf-8")
                 or "R.raw.lime)" in file.read_text(encoding="utf-8")]
        self.assertEqual(found, [])

    def test_the_iphone_does_not_take_a_database_from_the_android_resources(self):
        for name in ("LimeIME-iOS/LimeIME.xcodeproj/project.pbxproj", "LimeIME-iOS/project.yml"):
            text = (ROOT / name).read_text(encoding="utf-8")
            self.assertNotIn("res/raw}", text, name)
            self.assertNotIn("res/raw/lime.db", text, name)

    def test_the_normal_builds_take_the_tables_from_lime7(self):
        self.assertIn("buildConfigField 'String', 'TABLE_BRANCH', '\"lime7\"'", (APP / "build.gradle").read_text(encoding="utf-8"))
        self.assertIn("\nLIME_TABLE_BRANCH = lime7\n", (ROOT / "LimeIME-iOS/Version.xcconfig").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
