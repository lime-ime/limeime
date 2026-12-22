#!/usr/bin/env python3
"""The LD/QP gate must fail closed. Run: python3 scripts/test_ldqp_gate.py"""
import io
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

import ldqp_gate as gate


class GateTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.list = self.folder / "required.txt"
        self.list.write_text("# comment\nandroid-unit A/one\nandroid-unit A/two # note\n")

    def junit(self, body, name="TEST-A.xml"):
        reports = self.folder / "reports"
        reports.mkdir(exist_ok=True)
        (reports / name).write_text(f"<testsuite>{body}</testsuite>")
        return reports

    def check(self, *reports, suite="android-unit"):
        with redirect_stdout(io.StringIO()):
            gate.check(suite, reports, self.list)

    ONE = '<testcase classname="org.x.A" name="one"/>'
    TWO = '<testcase classname="org.x.A" name="two"/>'

    def test_all_required_tests_passed(self):
        self.check(self.junit(self.ONE + self.TWO))

    def test_every_other_outcome_fails(self):
        def second(tag):
            return f'<testcase classname="org.x.A" name="two"><{tag}/></testcase>'
        for label, body in {
            "missing": self.ONE,
            "skipped": self.ONE + second("skipped"),
            "failure": self.ONE + second("failure"),
            "error": self.ONE + second("error"),
            "passed on retry": self.ONE + second("failure") + self.TWO,
            "unlisted failure": self.ONE + self.TWO + '<testcase classname="A" name="x"><failure/></testcase>',
            "empty": "",
        }.items():
            with self.subTest(label), self.assertRaises(gate.GateError):
                self.check(self.junit(body))

    def test_missing_or_broken_reports_fail(self):
        (self.folder / "none").mkdir()
        for path in ("absent", "absent.xcresult", "none"):
            with self.subTest(path), self.assertRaises(gate.GateError):
                self.check(self.folder / path)
        with self.assertRaises(gate.ET.ParseError):
            broken = self.junit("")
            (broken / "TEST-A.xml").write_text("<testsuite>")
            self.check(broken)

    def test_bad_lists_fail(self):
        for text in ("", "android-unit A/one\nandroid-unit A/one\n", "android-unti A/one\n", "android-unit A\n"):
            self.list.write_text(text)
            with self.subTest(text), self.assertRaises(gate.GateError):
                self.check(self.junit(self.ONE + self.TWO))

    def test_every_suite_has_required_tests(self):
        for suite in gate.SUITES:
            self.assertTrue(gate.required(suite))

    def test_xcresult_outcomes(self):
        self.list.write_text("ios-unit A/one\n")
        path = self.folder / "a.xcresult"
        path.mkdir()
        for result in ("Passed", "Failed", "Skipped", "Expected Failure"):
            data = ('{"testNodes":[{"nodeType":"Test Plan","children":[{"nodeType":"Test Case",'
                    f'"nodeIdentifier":"A/one()","result":"{result}"}}]}}]}}').encode()
            with self.subTest(result), mock.patch.object(gate.subprocess, "run", return_value=mock.Mock(stdout=data)):
                if result == "Passed":
                    self.check(path, suite="ios-unit")
                else:
                    with self.assertRaises(gate.GateError):
                        self.check(path, suite="ios-unit")

    def test_failed_command_fails_even_with_good_reports(self):
        with mock.patch.object(gate, "check"), redirect_stdout(io.StringIO()):
            self.assertIn("status 1", gate.run_and_check("android-unit", [], ["false"]))
            self.assertIsNone(gate.run_and_check("android-unit", [], ["true"]))


if __name__ == "__main__":
    unittest.main()
