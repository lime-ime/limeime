#!/usr/bin/env python3
"""The LD/QP gate must fail closed. Run: python3 scripts/test_ldqp_gate.py"""
import io
import tempfile
import time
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

    def test_a_whole_class_needs_every_test_of_its_source(self):
        source = self.folder / gate.FOLDERS["android-unit"] / "x/A.java"
        source.parent.mkdir(parents=True)
        source.write_text("class A { @Test public void one() {} @Test public void two() {} void help() {} }")
        required = gate.required
        with mock.patch.object(gate, "required", lambda suite, path: required(suite, path, self.folder)):
            for least, body, good in ((2, self.ONE + self.TWO, True), (1, self.ONE + self.TWO, True),
                                      (3, self.ONE + self.TWO, False), (2, self.ONE, False),
                                      (2, self.ONE + '<testcase classname="A" name="two"><skipped/></testcase>', False),
                                      (2, self.ONE + self.TWO + '<testcase classname="A" name="x"><skipped/></testcase>', False)):
                self.list.write_text(f"android-unit A/* {least}\n")
                with self.subTest(body, least=least):
                    if good:
                        self.check(self.junit(body))
                    else:
                        with self.assertRaises(gate.GateError):
                            self.check(self.junit(body))
            for text in ("android-unit A/*\n", "android-unit A/* x\n", "android-unit B/* 1\n", "android-unit A/* 1\nandroid-unit A/* 1\n"):
                self.list.write_text(text)
                with self.subTest(text), self.assertRaises(gate.GateError):
                    self.check(self.junit(self.ONE + self.TWO))

    def test_the_command_runs_a_whole_class_once(self):
        source = self.folder / "LimeStudio/app/src/test/java/A.java"
        source.parent.mkdir(parents=True)
        source.write_text("class A { @Test public void one() {} @Test public void two() {} }")
        self.list.write_text("android-unit A/one\nandroid-unit A/* 2\nandroid-unit B/one\n")
        self.assertEqual(gate.selection("android-unit", self.list, self.folder), ["A", "B/one"])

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

    def test_xcode_results_are_printed_and_the_log_is_complete(self):
        lines = ["Test Case '-[T.A one]' started.", "    t = 1.00s Tap", "    t = 1.50s LDQP note: again",
                 "/x/A.swift:3: error: -[T.A one] : XCTAssertEqual failed", "Test Case '-[T.A one]' failed (2.0 seconds)."]
        log = self.folder / "tests.log"
        for status in (0, 65):
            command = ["sh", "-c", 'printf "%s\\n" "$@"; exit ' + str(status), "sh", *lines]
            printed = io.StringIO()
            with self.subTest(status), mock.patch.object(gate, "check"), redirect_stdout(printed):
                problem = gate.run_and_check("ios-host", [], command, log=log)
                self.assertEqual(problem, f"ios-host: the test command failed with status {status}" if status else None)
            self.assertEqual(printed.getvalue().splitlines()[-3:], lines[2:])
            self.assertEqual(log.read_text().splitlines(), lines)

    def test_a_stop_request_ends_the_test_command(self):
        def stop(*_):
            raise SystemExit(143)
        before = gate.signal.signal(gate.signal.SIGALRM, stop)
        self.addCleanup(gate.signal.signal, gate.signal.SIGALRM, before)
        start = time.monotonic()
        gate.signal.setitimer(gate.signal.ITIMER_REAL, 0.5)
        with redirect_stdout(io.StringIO()), self.assertRaises(SystemExit):
            gate.run_xcode_tests("sleep", "20", log=self.folder / "tests.log")
        self.assertLess(time.monotonic() - start, 10)


if __name__ == "__main__":
    unittest.main()
