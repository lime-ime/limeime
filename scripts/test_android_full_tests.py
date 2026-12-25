#!/usr/bin/env python3
"""The complete Android run must not hide a missing result. Run: python3 scripts/test_android_full_tests.py"""
import io
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

import android_full_tests as full

LIST = """least unit 1
least device 6
not-run B/off switched off
split Host
time Host/h1 50
time A 20
"""


def block(name, code, test, package="org.x", stack=""):
    lines = [f"INSTRUMENTATION_STATUS: class={package}.{name}", f"INSTRUMENTATION_STATUS: test={test}"]
    return "\n".join([*lines, *([f"INSTRUMENTATION_STATUS: stack={stack}"] if stack else []), f"INSTRUMENTATION_STATUS_CODE: {code}"])


class FullTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.source("android", "A", "a1", "a2")
        self.source("android", "B", "b1", "off")
        self.source("android", "Host", "h1", "h2")
        self.source("android-unit", "U", "u1")
        self.list(LIST)
        self.results = self.root / "results"
        self.write()

    def source(self, folder, name, *tests):
        file = self.root / full.FOLDERS[folder] / "org/x" / f"{name}.java"
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(f"/* x */\npackage org.x;\nclass {name} {{ {' '.join(f'@Test public void {test}() {{}}' for test in tests)} }}")

    def list(self, text):
        file = self.root / "scripts/android_full_tests.txt"
        file.parent.mkdir(exist_ok=True)
        file.write_text(text)

    def parts(self):
        settings = full.Settings(self.root / "scripts/android_full_tests.txt")
        classes = full.source_tests(self.root, "android")
        return classes, settings, [part for _, part in full.plan(classes, settings, 2)]

    def write(self, change=lambda name, code: code, end="INSTRUMENTATION_CODE: -1", adb="ADB STATUS 0", unit="", drop=()):
        """The logs of two jobs, as if every test had run. `change` can give a test another result, or None for no result."""
        classes, settings, parts = self.parts()
        for number, part in enumerate(parts, 1):
            for run, names in enumerate(full.runs(part, classes, settings), 1):
                blocks = []
                for full_name in names:
                    name, _, test = full_name.rsplit(".", 1)[-1].partition("#")
                    for each in [test] if test else [test.split("/")[1] for test in classes[name][1]]:
                        code = change(f"{name}/{each}", "-3" if each == "off" else "0")
                        if code is not None:
                            blocks += [block(name, 1, each), block(name, code, each, stack="a\nb" if code == "-2" else "")]
                log = self.results / f"device-{number}/device-{number}-{run}.log"
                log.parent.mkdir(parents=True, exist_ok=True)
                text = "\n".join([*blocks, end, adb])
                log.write_text("".join(f"{at}.00\t{line}\n" for at, line in enumerate(text.split("\n"))))
                if number in drop:
                    log.unlink()
        (self.results / "unit").mkdir(parents=True, exist_ok=True)
        (self.results / "unit/TEST-U.xml").write_text(f'<testsuite><testcase classname="org.x.U" name="u1">{unit}</testcase></testsuite>')

    def collect(self):
        """The status and everything that was printed."""
        out = io.StringIO()
        arguments = ["x", "collect", "--root", str(self.root), "--jobs", "2", "--results", str(self.results)]
        with mock.patch.object(sys, "argv", arguments), mock.patch.dict(os.environ), redirect_stdout(out), redirect_stderr(out):
            os.environ.pop("GITHUB_STEP_SUMMARY", None)
            return full.main(), out.getvalue()

    def fails(self, *texts):
        status, out = self.collect()
        self.assertEqual(status, 1, out)
        for text in texts:
            self.assertIn(text, out)

    def test_a_complete_run_passes(self):
        status, out = self.collect()
        self.assertEqual(status, 0, out)
        self.assertIn("| **All emulators** | 6 | 5 | 0 | 1 | 0 |", out)
        self.assertIn("`B/off`: switched off", out)

    def test_every_other_result_fails(self):
        for code, text in (("-1", "Failed"), ("-2", "Failed"), ("-3", "Not run"), ("-4", "Not run"), ("7", "Unknown"), (None, "no result")):
            for test in ("A/a2", "Host/h2"):
                with self.subTest(code, test=test):
                    self.write(lambda name, good: code if name == test else good)
                    self.fails(f"{test}: ", text)

    def test_a_known_test_must_have_the_result_not_run(self):
        self.write(lambda name, good: "0" if name == "B/off" else good)
        self.fails("B/off passed. Remove it")
        self.write(lambda name, good: None if name == "B/off" else good)
        self.fails("B/off: Not run. no result")
        self.write()
        self.list(LIST + "not-run B/gone reason\n")
        self.fails("B/gone is not in the source")

    def test_a_run_that_stops_fails(self):
        for end, adb in (("INSTRUMENTATION_CODE: 0", "ADB STATUS 0"), ("INSTRUMENTATION_RESULT: shortMsg=Process crashed.\nINSTRUMENTATION_CODE: 0", "ADB STATUS 0"),
                         ("INSTRUMENTATION_FAILED: x", "ADB STATUS 1"), ("", "ADB STATUS 0"), ("INSTRUMENTATION_CODE: -1", ""),
                         (block("A", 1, "a1") + "\nINSTRUMENTATION_CODE: -1", "ADB STATUS 0")):
            with self.subTest(end, adb=adb):
                self.write(end=end, adb=adb)
                self.fails("did not end")

    def test_a_missing_job_fails(self):
        for number in (1, 2):
            with self.subTest(number):
                self.write()
                self.write(drop=(number,))
                self.fails(f"job {number}: there is no", "no result")

    def test_a_missing_or_failed_unit_test_fails(self):
        self.write(unit="<failure/>")
        self.fails("U/u1: Failed")
        self.source("android-unit", "U", "u1", "u2")
        self.write()
        self.fails("U/u2: Not run")
        (self.results / "unit/TEST-U.xml").unlink()
        self.fails("no JUnit report")

    def test_a_new_class_is_required_without_a_line(self):
        self.source("android", "New", "n1")
        self.fails("New/n1: Not run")

    def test_the_package_counts_and_not_the_folder(self):
        file = self.root / full.FOLDERS["android"] / "org/x/A.java"
        file.write_text(file.read_text().replace("org.x", "org.x.inner"))
        self.assertEqual(full.source_tests(self.root, "android")["A"][0], "org.x.inner.A")

    def test_kotlin_tests_are_not_forgotten(self):
        (self.root / full.FOLDERS["android"] / "K.kt").write_text("class K { @Test fun k() {} }")
        self.fails("K.kt")

    def test_fewer_tests_than_expected_fail(self):
        self.source("android", "A", "a1")
        self.write()
        self.fails("the source has 5 tests, the list says at least 6")

    def test_a_failure_outside_a_test_or_a_second_result_fails(self):
        log = self.results / "device-1/device-1-1.log"
        good = log.read_text()
        for extra, text in ((block("A", "-2", "null", stack="BeforeClass"), "A/null: Failed. BeforeClass"),
                            (block("Host", "0", "h1"), "it ran more than one time")):
            with self.subTest(text):
                log.write_text("".join(f"0.00\t{line}\n" for line in extra.split("\n")) + good)
                self.fails(text)

    def test_the_plan_has_every_test_once_and_the_divided_class_alone(self):
        for jobs in (1, 2, 3):
            classes = full.source_tests(self.root, "android")
            settings = full.Settings(self.root / "scripts/android_full_tests.txt")
            tests, processes = [], []
            for _, part in full.plan(classes, settings, jobs):
                tests += [test for name, some in part.items() for test in some or classes[name][1]]
                processes += full.runs(part, classes, settings)
            self.assertEqual(sorted(tests), sorted(test for _, some in classes.values() for test in some))
            for names in processes:
                self.assertIn(sum("Host#" in name for name in names), (0, len(names)))
        self.list(LIST + "together A B\n")
        classes, settings, _ = self.parts()
        self.assertIn(["org.x.A", "org.x.B"], [names for _, part in full.plan(classes, settings, 3) for names in full.runs(part, classes, settings)])

    def test_bad_lists_are_refused(self):
        for line in ("not-run A/a1", "together A", "together A Host", "together A Gone", "split Gone", "split A x", "time A", "other A 1"):
            with self.subTest(line), self.assertRaises(full.GateError):
                self.list(LIST + line + "\n")
                self.parts()

    def test_a_commit_without_a_list_uses_the_other_one(self):
        (self.root / "scripts/android_full_tests.txt").rename(self.root / "beside.txt")
        with mock.patch.object(full, "LIST", self.root / "android_full_tests.txt"):
            (self.root / "beside.txt").rename(self.root / "android_full_tests.txt")
            self.source("android", "A", "a1")
            self.write_with_other_list()
            status, out = self.collect()
            self.assertEqual(status, 0, out)
            self.assertIn("not checked", out)
            self.source("android", "A", "a1", "a3")
            self.fails("A/a3: Not run")

    def write_with_other_list(self):
        self.list((self.root / "android_full_tests.txt").read_text())
        for log in self.results.rglob("*.log"):
            log.unlink()
        self.write()
        (self.root / "scripts/android_full_tests.txt").unlink()


if __name__ == "__main__":
    unittest.main()
