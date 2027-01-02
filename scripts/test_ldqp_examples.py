#!/usr/bin/env python3
"""Checks the form of ldqp_examples.json. Format: docs/LDQP_EXAMPLES.md. Run: python3 scripts/test_ldqp_examples.py"""
import hashlib
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ACTIONS = {"keys": str, "each": list, "pick": str, "erase": int, "end": bool}
RESULTS = {"first": list, "contains": list, "within": dict, "after": dict, "same": str, "differs": str,
           "character": int, "absent": list, "taken": dict, "text": str,
           "top": int}
CASE = {"id": str, "rule": str, "data": str, "smart": bool, "steps": list, "tests": list}
OPTIONAL = {"rows": list, "related": list, "keyboard": str, "learned": list, "platforms": list, "core": dict}


def unique(pairs):
    """JSON keeps only the last one of two equal names, so an example could disappear."""
    if len(pairs) != len(dict(pairs)):
        raise ValueError(f"a name occurs twice: {[name for name, _ in pairs]}")
    return dict(pairs)


class ExamplesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        text = Path(__file__).with_name("ldqp_examples.json").read_text(encoding="utf-8")
        cls.file = json.loads(text, object_pairs_hook=unique)

    def rows(self, rows, *types):
        for row in rows:
            self.assertEqual([type(value) for value in row], list(types), row)

    def test_data(self):
        self.assertEqual(self.file["format"], 1)
        self.assertRegex(self.file["commit"], "^[0-9a-f]{40}$")
        used = {data[name] for data in self.file["data"].values() for name in ("file", "related") if name in data}
        self.assertEqual(used, set(self.file["sha256"]))
        for path, expected in self.file["sha256"].items():
            found = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(found, expected, f"{path} changed: run the examples again, then write the new SHA-256")
        for name, data in self.file["data"].items():
            self.assertEqual("file" in data, "rows" not in data, name)
            self.rows(data.get("rows", []), str, str, int, int)

    def test_cases(self):
        ids = [case["id"] for case in self.file["cases"]]
        self.assertEqual(len(ids), len(set(ids)))
        tests = {line.split()[1] for line in Path(__file__).with_name("ldqp_required_tests.txt").read_text().splitlines()
                 if line and line[0] != "#"}
        for case in self.file["cases"]:
            with self.subTest(case["id"]):
                self.assertLessEqual(CASE.keys(), case.keys())
                for name, value in case.items():
                    self.assertIs(type(value), {**CASE, **OPTIONAL}[name], name)
                self.assertIn(case["data"], self.file["data"])
                self.assertIn(case.get("keyboard", "eten"), ("eten", "hsu", "eten26"))
                self.assertLessEqual(set(case.get("platforms", [])), {"android", "ios"})
                self.assertLessEqual(set(case["tests"]), tests)
                self.rows(case.get("rows", []), str, str, int, int)
                self.rows(case.get("related", []), str, str, int, int)
                learned = case.get("learned", [])
                self.rows(learned, str, str, int)
                self.assertEqual(learned, sorted(learned))
                self.steps(case["steps"])
                if "core" in case:
                    self.assertEqual(case["core"].keys(), {"steps", "reason"})
                    self.assertIs(type(case["core"]["reason"]), str)
                    self.steps(case["core"]["steps"])

    def steps(self, steps):
        self.assertTrue(steps)
        before = ""  # The keys of the earlier steps. A pick can leave some of them, so then the check is only looser.
        for step in steps:
            self.assertEqual(len(ACTIONS.keys() & step.keys()), 1, step)
            for name, value in step.items():
                self.assertIs(type(value), {**ACTIONS, **RESULTS}[name], step)
                self.assertTrue(value or name == "text", step)
            # A result needs a list: after "end" there is none, and a text only changes with a pick or Backspace.
            self.assertFalse("end" in step and len(step) > 1, step)
            for word, keys in step.get("taken", {}).items():
                for typed in step.get("each", [before + step.get("keys", "")]):
                    self.assertLessEqual(keys, len(typed), step)
            before = "" if {"each", "end"} & step.keys() else before[:len(before) - step.get("erase", 0)] + step.get("keys", "")


if __name__ == "__main__":
    unittest.main()
