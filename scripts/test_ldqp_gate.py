#!/usr/bin/env python3
"""The LD/QP gate must fail closed. Run: python3 scripts/test_ldqp_gate.py"""
import io
import json
import shutil
import subprocess
import tempfile
import time
import unittest
from contextlib import nullcontext, redirect_stdout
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

    def start(self, *answers, services="77\t0\tUIKitApplication:org.limeime[ab][rb-legacy]", hangs=()):
        """Runs start_app. An answer is the output of one `simctl launch`, or None if it takes too long."""
        answers, hangs, self.steps = list(answers), list(hangs), []

        def run(command, **options):
            step = command[2]
            self.steps.append(step)
            answer = {"terminate": "", "spawn": services}.get(step)
            if step == "launch":
                self.assertEqual(command[3:], ["--terminate-running-process", "DEVICE", "org.limeime"])
                answer = answers.pop(0)
            if answer is None or step in hangs:
                if step in hangs:
                    hangs.remove(step)
                raise subprocess.TimeoutExpired(command, options["timeout"])
            return subprocess.CompletedProcess(command, 0, answer)

        with mock.patch.object(gate.subprocess, "run", run), mock.patch.object(gate.time, "sleep"), \
                redirect_stdout(io.StringIO()) as self.printed:
            gate.start_app("DEVICE", "org.limeime")

    def test_only_a_start_that_did_not_happen_is_repeated(self):
        self.start("org.limeime: 77\n")
        self.assertEqual(self.steps, ["launch", "spawn", "terminate"])
        self.start(None, "An error was encountered", "org.limeime: 77\n")
        self.assertEqual(self.steps, ["launch", "launch", "terminate", "launch", "spawn", "terminate"])
        self.assertIn("no answer to launch in", self.printed.getvalue())
        self.assertIn("An error was encountered", self.printed.getvalue())
        for step in ("spawn", "terminate"):
            self.start("org.limeime: 77\n", "org.limeime: 77\n", hangs=[step])
            self.assertEqual(self.steps.count("launch"), 2)

    def test_a_start_that_never_works_is_a_problem_of_the_machine(self):
        with self.assertRaisesRegex(gate.GateError, "did not start org.limeime in 3 tries. This is a problem of the machine"):
            self.start(None, None, None, "org.limeime: 77\n")
        self.assertEqual(self.steps, ["launch"] * 3)

    def test_an_app_that_ends_again_is_not_started_again(self):
        for services in ("", "-\t0\tUIKitApplication:org.limeime[ab]", "78\t0\tUIKitApplication:org.limeime[ab]",
                         "77\t0\tUIKitApplication:org.limeime.ldqphost[ab]"):
            with self.subTest(services), self.assertRaisesRegex(gate.GateError, "started and ended again"):
                self.start("org.limeime: 77\n", "org.limeime: 77\n", services=services)
            self.assertEqual(self.steps, ["launch", "spawn"])

    # The first failed test of five runs in December 2026, as xcresulttool gives the message
    RUN_322 = "Failed to terminate org.limeime.ldqphost:29347: Failed to terminate org.limeime.ldqphost:0"
    RUN_339 = "Failed to terminate org.limeime.ldqphost:35170: Failed to terminate org.limeime.ldqphost:0"
    RUN_341 = "org.limeime crashed"
    RUN_344 = ("Failed to get matching snapshots: Lost connection to the application (pid 36256). (Underlying Error: Couldn’t "
               "communicate with a helper application. Try your operation again. If that fails, quit and relaunch the application "
               "and try again. The connection to service created from an endpoint was invalidated: Failed to check-in, peer may "
               "have been unloaded: mach_error=10000003.)")
    RUN_348 = "Application 'org.limeime.ldqphost' does not have a process ID"
    # Two later tests of 344
    LAUNCHES = ("Failed to launch <XCUIApplicationImpl: 0x109601140 org.limeime at /Users/runner/work/_temp/DerivedData/Build/"
                "Products/Debug-iphonesimulator/LimeIME.app> via Xcode: Timed out while launching application via Xcode.",
                "Failed to launch org.limeime.ldqphost: Timed out attempting to launch app.")
    # A later test of 341. LIME had no keyboard.
    NO_KEYBOARD = ("XCTAssertTrue failed - no keyboard:\nAttributes: Application, 0x11537d400, pid: 49534, label: 'LDQPHost'\n"
                   "Query chain:\n →Find: Application 'org.limeime.ldqphost'")

    def test_only_a_failure_of_xcuitest_itself_may_be_repeated(self):
        for message in (self.RUN_322, self.RUN_339, self.RUN_344, self.RUN_348, *self.LAUNCHES):
            self.assertTrue(gate.failed_by_xcuitest([message]), message)
        for message in (self.RUN_341, self.NO_KEYBOARD,
                        'XCTAssertEqual failed: ("你cl") is not equal to ("你")',
                        'XCTAssertTrue failed - ["一", "五"]',
                        "XCTAssertEqual failed: (\"[]\") is not equal to (\"[sc/你好/1, sucl/你好/1]\")",
                        "XCTAssertNotNil failed - LIME has no process",
                        "Failed to terminate org.limeime:123: Failed to terminate org.limeime:0",
                        "Application 'org.limeime' does not have a process ID",
                        f"XCTAssertTrue failed - {self.RUN_348}",
                        f"{self.RUN_348}, but the text is wrong"):
            self.assertFalse(gate.failed_by_xcuitest([message]), message)
            self.assertFalse(gate.failed_by_xcuitest([self.RUN_348, message]), message)
        self.assertFalse(gate.failed_by_xcuitest([]))

    def host(self, *runs, whole=False, crash=None):
        """Runs the warm-up, or with `whole` the keyboard tests A/one and A/two. Each run is what one xcodebuild does: a dictionary
        with the failure messages of its tests (an empty list is a pass), or an exception."""
        runs, self.steps, gate.notes[:] = list(runs), [], []
        required = ["A/one", "A/two"]

        def xcodebuild(result, names, log, seconds=None):
            self.steps.append(names)
            answer = runs.pop(0)
            if isinstance(answer, Exception):
                raise answer
            Path(result).write_text(json.dumps(answer))
            if any(answer.values()):
                raise subprocess.CalledProcessError(65, "xcodebuild")

        def report(path):
            return [(name, "Failed" if messages else "Passed", messages) for name, messages in json.loads(path.read_text()).items()]

        for old in self.folder.glob("*.xcresult"):
            old.unlink()
        self.list.write_text("ios-host A/one\nios-host A/two\n")
        with mock.patch.multiple(gate, run_xcode_tests=xcodebuild, xcresult_tests=report, selection=lambda _: required,
                                 required=lambda *_: list(required), whole_classes=lambda *_: [],
                                 crash_of_lime=lambda *_: crash), \
                redirect_stdout(io.StringIO()) as self.printed:
            return (gate.run_host_tests if whole else gate.warm_up)("DEVICE", self.folder, lambda result, names: (result, names))

    def warm(self, *messages):
        return {gate.WARM_UP: list(messages)}

    def test_the_warm_up_must_pass_twice_in_a_row(self):
        self.assertIsNone(self.host(self.warm(), self.warm()))
        self.assertEqual((self.steps, gate.notes), ([[gate.WARM_UP]] * 2, []))
        self.assertIn("ready after 2 warm-ups", self.printed.getvalue())
        for lost in (*map(self.warm, (self.RUN_322, self.RUN_339, self.RUN_344, self.RUN_348, *self.LAUNCHES)), {},
                     subprocess.TimeoutExpired("xcodebuild", 600), subprocess.CalledProcessError(70, "xcodebuild")):
            with self.subTest(lost):
                self.assertIsNone(self.host(self.warm(), lost, self.warm(), self.warm()))
                self.assertEqual((len(self.steps), len(gate.notes)), (4, 1))

    def test_a_warm_up_that_never_passes_is_a_problem_of_the_machine(self):
        for runs in ([self.warm(self.RUN_348)] * 9, [self.warm(), self.warm(self.RUN_348)] * 5):
            with self.assertRaisesRegex(gate.GateError, "two warm-ups in a row. This is a problem of the machine.*process ID"):
                self.host(*runs)
            self.assertEqual(len(self.steps), gate.WARM_UP_ROUNDS)
        with mock.patch.object(gate, "WARM_UP_SECONDS", -1), self.assertRaises(gate.GateError):
            self.host()

    def test_a_fault_of_lime_in_the_warm_up_is_not_repeated(self):
        """341: LIME crashed in its first import. The warm-up must not hide that."""
        for message in (self.RUN_341, self.NO_KEYBOARD):
            self.assertIn("LIME failed in warm-up 1", self.host(self.warm(message)))
            self.assertEqual(len(self.steps), 1)
        self.assertIn("LIME crashed in warm-up 1", self.host(self.warm(self.RUN_344), crash="LimeIME-1.ips"))

    def test_a_test_that_xcuitest_failed_runs_once_more(self):
        for message in (self.RUN_322, self.RUN_339, self.RUN_344, self.RUN_348, *self.LAUNCHES):
            with self.subTest(message):
                self.assertIsNone(self.host({"A/one": [message], "A/two": []}, {"A/one": []}, whole=True))
                self.assertEqual(self.steps, [["A/one", "A/two"], ["A/one"]])
                self.assertEqual(len(gate.notes), 1)
                self.assertIn(message[:60], gate.notes[0])
        self.assertIsNone(self.host({"A/one": [], "A/two": []}, whole=True))
        self.assertEqual((len(self.steps), gate.notes), (1, []))

    def test_the_second_run_decides_and_there_is_no_third(self):
        for second in ({"A/one": [self.RUN_348]}, {"A/one": ["XCTAssertEqual failed"]}, {},
                       subprocess.TimeoutExpired("xcodebuild", 600), subprocess.CalledProcessError(70, "xcodebuild")):
            with self.subTest(second):
                self.assertIn("A/one: ", self.host({"A/one": [self.RUN_348], "A/two": []}, second, whole=True))
                self.assertEqual(len(self.steps), 2)

    def test_a_failed_check_of_lime_never_runs_again(self):
        for message in (self.RUN_341, self.NO_KEYBOARD, 'XCTAssertEqual failed: ("你cl") is not equal to ("你")'):
            self.assertIn("A/one: Failed", self.host({"A/one": [message], "A/two": []}, whole=True))
            self.assertEqual(len(self.steps), 1)
        # A repeat of one test does not save the other one.
        problem = self.host({"A/one": [self.RUN_348], "A/two": ["XCTAssertTrue failed"]}, {"A/one": []}, whole=True)
        self.assertIn("A/two: Failed", problem)
        self.assertNotIn("A/one", problem)
        self.assertEqual(self.steps[1:], [["A/one"]])

    def test_nothing_runs_again_after_a_crash_of_lime_or_too_many_failures(self):
        lost = {"A/one": [self.RUN_344], "A/two": []}
        self.assertIn("A/one: Failed", self.host(lost, whole=True, crash="LimeKeyboard-1.ips"))
        self.assertEqual(len(self.steps), 1)
        with mock.patch.object(gate, "MOST_REPEATS", 0):
            self.assertIn("A/one: Failed", self.host(lost, whole=True))
        self.assertEqual(len(self.steps), 1)

    def test_a_missing_test_or_another_status_stays_red(self):
        self.assertIn("A/two: not run", self.host({"A/one": [self.RUN_348]}, {"A/one": []}, whole=True))
        self.assertIn("status 70", self.host(subprocess.CalledProcessError(70, "xcodebuild"), whole=True))

    def test_only_a_new_crash_report_of_lime_on_this_simulator_counts(self):
        path = r'"procPath" : "\/Users\/USER\/Library\/Developer\/CoreSimulator\/Devices\/%s\/data"'
        with mock.patch.multiple(gate, CRASH_REPORTS=self.folder, CRASH_REPORT_SECONDS=0), mock.patch.object(gate.time, "sleep"):
            for name, device in (("LimeUITests-Runner-1.ips", "DEVICE"), ("searchd-1.ips", "DEVICE"), ("LimeIME-1.ips", "OTHER")):
                (self.folder / name).write_text(path % device)
            self.assertIsNone(gate.crash_of_lime("DEVICE", 0))
            for name in ("LimeIME-2026-12-24-062252.ips", "LimeKeyboard-2026-12-24-062252.ips"):
                (self.folder / name).write_text(path % "DEVICE")
                self.assertEqual(gate.crash_of_lime("DEVICE", 0), name)
                self.assertIsNone(gate.crash_of_lime("DEVICE", time.time() + 60))
                (self.folder / name).unlink()

    def test_the_warm_up_exists_and_does_not_count(self):
        source = (gate.ROOT / "LimeIME-iOS/LimeUITests/LDQPHostUITest.swift").read_text()
        self.assertIn(f"func {gate.WARM_UP.split('/')[1]}() throws", source)
        self.assertNotIn(gate.WARM_UP, gate.selection("ios-host"))

    def test_the_host_tests_need_a_start_and_a_warm_up(self):
        """The apps start before the keyboard tests. A failed start or warm-up keeps the unit result."""
        for broken, failing in ((None, None), ("org.limeime", None), ("warm-up", None), (None, "ios-host"), (None, "warm-up"),
                                ("org.limeime", "ios-unit")):
            steps = []

            def step(name):
                steps.append(name)
                if name == broken:
                    raise gate.GateError("a problem of the machine")
                return f"{name} is red" if name == failing else None

            args = mock.Mock(out=self.folder / "out", derived=self.folder, device="DEVICE", only=None, full=False,
                             xcode=[f"LIME7_MODEL={self.prepared().parent}"])
            with self.subTest(broken=broken, failing=failing), mock.patch.multiple(
                    gate, run=mock.DEFAULT, build_client=mock.DEFAULT, prepare_simulator=mock.DEFAULT,
                    start_app=lambda device, app: step(app), warm_up=lambda *_: step("warm-up"),
                    run_host_tests=lambda *_: step("ios-host"), run_and_check=lambda suite, *_, **__: step(suite),
                    check_app_database=lambda *_: None,
                    system_log=lambda *_: nullcontext()), \
                    redirect_stdout(io.StringIO()):
                problems = [problem for problem in gate.ios(args) if problem]
                everything = ["ios-unit", gate.CLIENT, "org.limeime", "warm-up", "ios-host"]
                self.assertEqual(steps, everything[:everything.index(broken) + 1] if broken else everything)
                self.assertEqual(problems, ([f"{failing} is red"] if failing else [])
                                 + (["ios-host: a problem of the machine"] if broken else []))

    LAUNCHER = "Window #3 Window{a6b1dad u0 Application Not Responding: com.android.launcher3}:"

    def emulator(self, *windows, setting="null", inside=lambda: None):
        """Runs no_error_dialogs. Each text in windows is what the emulator shows at one look, and the last one stays."""
        windows, self.steps = list(windows), []

        def run(command, **_):
            self.assertEqual(command[:2], ["adb", "shell"])
            step = " ".join(command[2:])
            self.steps.append(step)
            answer = ""
            if step == "settings get global hide_error_dialogs":
                answer = setting + "\n"
            elif step == "dumpsys window windows":
                answer = windows.pop(0) if len(windows) > 1 else windows[0]
            return subprocess.CompletedProcess(command, 0, answer)

        with mock.patch.object(gate.subprocess, "run", run), mock.patch.object(gate.time, "sleep"), \
                redirect_stdout(io.StringIO()) as self.printed, gate.no_error_dialogs("adb"):
            self.steps.append("tests")
            inside()

    def test_no_dialog_of_the_system_is_open_during_the_android_tests(self):
        read, hide, look, home, reset = ("settings get global hide_error_dialogs", "settings put global hide_error_dialogs 1",
                                         "dumpsys window windows", "input keyevent KEYCODE_HOME",
                                         "settings delete global hide_error_dialogs")
        self.emulator("Window{1 u0 NotificationShade}")
        self.assertEqual(self.steps, [read, hide, look, "tests", reset])
        self.assertEqual(self.printed.getvalue(), "")
        self.emulator(self.LAUNCHER, self.LAUNCHER, "")
        self.assertEqual(self.steps, [read, hide, look, home, look, home, look, "tests", reset])
        self.assertIn("Application Not Responding: com.android.launcher3", self.printed.getvalue())
        self.emulator("", setting="0")
        self.assertEqual(self.steps[-1], "settings put global hide_error_dialogs 0")

    def test_a_dialog_that_stays_is_a_problem_of_the_machine(self):
        with self.assertRaisesRegex(gate.GateError, "stays open: Application Error: com.x. This is a problem of the machine"):
            self.emulator("Window{1 u0 Application Error: com.x}")
        self.assertNotIn("tests", self.steps)
        self.assertEqual(self.steps[-1], "settings delete global hide_error_dialogs")

    def test_the_setting_goes_back_after_an_error(self):
        with self.assertRaises(SystemExit):
            self.emulator("", inside=lambda: gate.sys.exit(143))
        self.assertEqual(self.steps[-1], "settings delete global hide_error_dialogs")

    def test_android_tests_run_once_and_only_without_a_dialog(self):
        suites = ["android-unit", "android-search", "android-host"]
        for broken, failing, only in ((False, None, None), (True, None, None), (False, "android-search", None),
                                      (True, None, "android-unit")):
            steps = []

            @gate.contextmanager
            def dialogs(_):
                if broken:
                    raise gate.GateError("a problem of the machine")
                yield

            def test(suite, *_):
                steps.append(suite)
                return f"{suite} is red" if suite == failing else None

            args = mock.Mock(out=self.folder / "out", gradle=None, only=only, full=False)
            with self.subTest(broken=broken, failing=failing, only=only), mock.patch.multiple(
                    gate, ROOT=self.folder, no_error_dialogs=dialogs, run_and_check=test, selection=lambda _: ["A/one"],
                    java_class=lambda _, test: test), \
                    mock.patch.object(gate.subprocess, "run"):
                problems = [problem for problem in gate.android(args) if problem]
                self.assertEqual(steps, suites[:1] if broken else suites)
                self.assertEqual(problems, ([f"{failing} is red"] if failing else [])
                                 + (["android emulator: a problem of the machine"] if broken and not only else []))

    def test_the_system_log_is_written_until_the_tests_end(self):
        popen, log = subprocess.Popen, self.folder / "system.log"
        with mock.patch.object(gate.subprocess, "Popen", side_effect=lambda command, **options: popen(
                ["sh", "-c", "echo a message; exec sleep 60"], **options)) as start:
            with self.assertRaises(gate.GateError), gate.system_log("DEVICE", log):
                for _ in range(100):
                    if log.read_text():
                        break
                    time.sleep(0.05)
                raise gate.GateError("red")
        self.assertEqual(log.read_text(), "a message\n")
        self.assertIn("DEVICE", start.call_args.args[0])

    def prepared(self):
        file = self.folder / "Model/lime.db"
        file.parent.mkdir(exist_ok=True)
        file.write_bytes(b"SQLite format 3\0prepared")
        return file

    def test_the_ios_gate_needs_the_prepared_database(self):
        file = self.prepared()
        self.assertEqual(gate.prepared_database(["X=1", f"LIME7_MODEL={file.parent}"]), file)
        for arguments in (None, [], ["X=1"], ["LIME7_MODEL="], ["LIME7_MODEL=Model"],
                          [f"LIME7_MODEL={file}"], [f"LIME7_MODEL={file.parent}", f"LIME7_MODEL={self.folder}"]):
            with self.subTest(arguments=arguments), self.assertRaises(gate.GateError):
                gate.prepared_database(arguments)

    def test_the_app_must_have_exactly_the_prepared_database(self):
        prepared, app = self.prepared(), self.folder / "LimeIME.app"
        expected = gate.digest(prepared)

        def verify(files, fault=None):
            shutil.rmtree(app, ignore_errors=True)
            app.mkdir()
            for name, content in files.items():
                (app / name).parent.mkdir(parents=True, exist_ok=True)
                (app / name).write_bytes(content)
            with mock.patch.object(gate.phone_database, "check", side_effect=fault) as content, redirect_stdout(io.StringIO()):
                gate.check_app_database(app, expected)
            content.assert_called_once_with(app / "lime.db")

        good = prepared.read_bytes()
        verify({"lime.db": good, "other.bin": b"data"})
        for label, files, fault, text in (
                ("no database", {}, None, "It has: none"),
                ("a second database", {"lime.db": good, "PlugIns/K.appex/old.db": b""}, None, "old.db"),
                ("a database with another name", {"lime.db": good, "learning": good}, None, "learning"),
                ("another place", {"PlugIns/lime.db": good}, None, "PlugIns/lime.db"),
                ("another file", {"lime.db": good + b"x"}, None, "not the prepared file"),
                ("a wrong model", {"lime.db": good}, gate.phone_database.Problem("the model is not complete"), "not complete")):
            with self.subTest(label), self.assertRaisesRegex(gate.GateError, text):
                verify(files, fault)

    def test_a_wrong_database_in_the_app_stops_before_the_tests(self):
        args = mock.Mock(out=self.folder / "out", derived=self.folder, device="DEVICE", only=None, full=False,
                         xcode=[f"LIME7_MODEL={self.prepared().parent}"])
        with mock.patch.multiple(gate, run=mock.DEFAULT, run_and_check=mock.DEFAULT, run_host_tests=mock.DEFAULT,
                                 check_app_database=mock.Mock(side_effect=gate.GateError("wrong database"))) as fake, \
                redirect_stdout(io.StringIO()):
            self.assertEqual(gate.ios(args), ["ios-unit: wrong database"])
        fake["run_and_check"].assert_not_called()
        fake["run_host_tests"].assert_not_called()

    def test_every_required_ios_test_is_in_the_sources(self):
        for suite, folder in (("ios-unit", "ios-unit"), ("ios-host", "ios-ui")):
            names = {test for file in (gate.ROOT / gate.FOLDERS[folder]).rglob("*.swift") for test in gate.test_names(file)}
            self.assertEqual([test for test in gate.required(suite) if test not in names], [], suite)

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
