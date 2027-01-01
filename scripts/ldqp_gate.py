#!/usr/bin/env python3
"""LD/QP regression gate. Coverage map: docs/LDQP_REGRESSION_GATE.md

  ldqp_gate.py ios --xcode LIME7_MODEL=FOLDER [--device UDID] [--out DIR]
                                     needs a Mac with Xcode and the FOLDER that phone_database.py wrote (LimeIME-iOS/Model)
  ldqp_gate.py android [--out DIR]                 needs one connected emulator (ANDROID_SERIAL)
  ldqp_gate.py check SUITE REPORT...               checks reports only

Every test in ldqp_required_tests.txt must run and pass. A line with Class/* means every
test in that file. A missing, skipped, failed or repeated-with-failure test, an empty report and a failed command all fail the gate.
One exception: an iOS keyboard test that failed only because XCUITest itself failed runs once more, and the end of the log says so.
"""
import argparse
import contextlib
import hashlib
import json
import os
import platform
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from contextlib import contextmanager
from pathlib import Path

import phone_database
from check_tests import FOLDERS, test_names

ROOT = Path(__file__).resolve().parent.parent
REQUIRED = Path(__file__).with_name("ldqp_required_tests.txt")
SUITES = ("android-unit", "android-search", "android-host", "ios-unit", "ios-host")
CLIENT = "org.limeime.ldqphost"
KEYBOARD = "org.limeime.keyboard"
START_TRIES, START_SECONDS = 3, 120
WARM_UP = "LDQPHostUITest/testWarmUp"
WARM_UP_ROUNDS, WARM_UP_SECONDS, ROUND_SECONDS = 6, 25 * 60, 10 * 60
MOST_REPEATS = 3
CRASH_REPORTS = Path.home() / "Library/Logs/DiagnosticReports"
CRASH_REPORT_SECONDS = 60
# The complete message of a failure when XCUITest itself failed. Every other message is about LIME and must stay red, also
# "org.limeime crashed" and an end of LIME: only the test app and Settings may be lost here.
OTHER_APP = r"(?:org\.limeime\.ldqphost|com\.apple\.Preferences)"
XCUITEST_FAILURE = re.compile("|".join((
    r"Failed to launch .+: Timed out (?:while launching application via Xcode|attempting to launch app)\.",
    rf"Application '{OTHER_APP}' does not have a process ID",
    rf"Failed to terminate {OTHER_APP}:\d+: Failed to terminate {OTHER_APP}:\d+",
    r"Failed to get matching snapshots?: Lost connection to the application \(pid \d+\)\..*",
)))
notes = []
DIALOG_TRIES = 10
XCODE_RESULT = re.compile(r"Test Case '.*' (passed|failed|skipped)|.*: error: -\[|.*LDQP note: ")


class GateError(Exception):
    pass


def required(suite, path=REQUIRED, root=ROOT):
    """Lines are `suite Class/test` or `suite Class/* LEAST`; blank lines and # comments are ignored.
    The second form requires every test in the source file of the class. If it has fewer than LEAST tests,
    some were removed, and the gate fails."""
    tests, classes = [], {}
    for number, line in enumerate(path.read_text().splitlines(), 1):
        fields = line.split("#")[0].split()
        if not fields:
            continue
        whole = len(fields) == 3 and fields[1].endswith("/*") and fields[2].isdigit()
        if not (whole or len(fields) == 2 and "*" not in fields[1]) or fields[0] not in SUITES or fields[1].count("/") != 1:
            raise GateError(f"{path.name}:{number}: bad line")
        if fields[0] != suite:
            continue
        name = fields[1].split("/")[0]
        if whole and name in classes:
            raise GateError(f"{suite}: {name} is listed twice")
        if whole:
            classes[name] = int(fields[2])
        else:
            tests.append(fields[1])
    if len(tests) != len(set(tests)):
        raise GateError(f"{suite}: a required test is listed twice")
    for name, least in classes.items():
        folder = root / FOLDERS[{"android-unit": "android-unit", "ios-unit": "ios-unit", "ios-host": "ios-ui"}.get(suite, "android")]
        files = [file for file in folder.rglob(f"{name}.*") if file.suffix in (".java", ".swift")]
        found = [test for file in files for test in test_names(file) if test.startswith(f"{name}/")]
        if len(files) != 1 or len(found) < least:
            raise GateError(f"{suite}: {name} has {len(found)} tests in {len(files)} files, the list says at least {least}")
        tests = [test for test in tests if test not in found] + found
    if not tests:
        raise GateError(f"{suite}: no required tests are listed")
    return tests


def whole_classes(suite, path=REQUIRED):
    """The classes that run completely."""
    lines = [line.split("#")[0].split() for line in path.read_text().splitlines()]
    return [fields[1][:-2] for fields in lines if len(fields) == 3 and fields[0] == suite]


def selection(suite, path=REQUIRED, root=ROOT):
    """What the test command must run, as Class or Class/test. A whole class needs no list of its tests."""
    classes = whole_classes(suite, path)
    return classes + [test for test in required(suite, path, root) if test.split("/")[0] not in classes]


def java_class(folder, test):
    """The complete name for Gradle: not every test class is in org.limeime itself."""
    name = test.split("/")[0]
    source = next((ROOT / FOLDERS[folder]).rglob(f"{name}.java")).read_text()
    return re.search(r"^package (.+);", source, re.MULTILINE).group(1) + "." + test


def junit_results(path):
    files = sorted(path.rglob("TEST-*.xml")) if path.is_dir() else [path]
    if not files:
        raise GateError(f"no JUnit report in {path}")
    for file in files:
        for case in ET.parse(file).getroot().iter("testcase"):
            status = "Passed"
            for tag, name in (("skipped", "Skipped"), ("failure", "Failed"), ("error", "Failed")):
                if case.find(tag) is not None:
                    status = name
            yield f"{case.get('classname').rsplit('.', 1)[-1]}/{case.get('name')}", status


def note(text):
    """For the log now, and for the summary at the end."""
    print(f"GATE NOTE: {text}", flush=True)
    notes.append(text)


def xcresult_tests(path):
    """Name, result and failure messages of each test"""
    text = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(path)],
                          check=True, stdout=subprocess.PIPE).stdout

    def visit(node):
        if node.get("nodeType") == "Test Case":
            # Only a clean pass counts: an expected failure is not one.
            yield (node["nodeIdentifier"].removesuffix("()"), node.get("result", "Unknown"),
                   [part["name"] for part in node.get("children", []) if part.get("nodeType") == "Failure Message"])
        for child in node.get("children", []):
            yield from visit(child)

    for node in json.loads(text)["testNodes"]:
        yield from visit(node)


def xcresult_results(path):
    return ((name, status) for name, status, _ in xcresult_tests(path))


def check(suite, reports, path=REQUIRED, repeated=None):
    """`repeated` has the second result of the tests that XCUITest itself had failed."""
    wanted = required(suite, path)
    found = {}
    for report in map(Path, reports):
        if not report.exists():
            raise GateError(f"{suite}: missing report {report}")
        parse = xcresult_results if report.suffix == ".xcresult" else junit_results
        for name, status in parse(report):
            found.setdefault(name, []).append(status)
    found.update(repeated or {})
    if not found:
        raise GateError(f"{suite}: the reports contain no tests")
    # A test of a whole class that only the report knows, for example an inherited one, must pass too.
    whole = whole_classes(suite, path)
    wanted += [name for name in found if name.split("/")[0] in whole and name not in wanted]
    problems = [f"{name}: {', '.join(found.get(name, ['not run']))}" for name in wanted
                if set(found.get(name, [])) != {"Passed"}]
    counts = {}
    for statuses in found.values():
        for status in statuses:
            counts[status] = counts.get(status, 0) + 1
    print(f"{suite}: {len(wanted) - len(problems)} of {len(wanted)} required tests passed; "
          f"reported {dict(sorted(counts.items()))}", flush=True)
    others = [name for name, statuses in found.items() if "Failed" in statuses and name not in wanted]
    if problems or others:
        raise GateError("\n  ".join([f"{suite}:"] + problems + [f"{name}: Failed" for name in others]))


def run(*command, **options):
    print("+", " ".join(map(str, command)), flush=True)
    return subprocess.run([str(part) for part in command], check=True, **options)


def run_xcode_tests(*command, log, seconds=None):
    """The complete output goes to the log file. The result of each test is also printed when it ends."""
    last = time.monotonic() + seconds if seconds else None
    print("+", " ".join(map(str, command)), flush=True)
    # Not a pipe: a helper process that outlives xcodebuild would keep it open.
    with log.open("w") as file, log.open(encoding="utf-8", errors="replace") as reader, \
            subprocess.Popen([str(part) for part in command], stdout=file) as process:
        try:
            rest, ended = "", False
            while not ended:
                ended = process.poll() is not None
                *lines, rest = (rest + reader.read()).split("\n")
                for line in filter(XCODE_RESULT.match, lines):
                    print(line, flush=True)
                if not ended:
                    if last and time.monotonic() > last:
                        raise subprocess.TimeoutExpired(command, seconds)
                    time.sleep(0.5)
        except BaseException:
            process.kill()  # Like subprocess.run, so that a stop request does not wait for the tests.
            raise
    if process.returncode:
        raise subprocess.CalledProcessError(process.returncode, command)


def output(*command):
    return subprocess.run([str(part) for part in command], check=True, text=True,
                          stdout=subprocess.PIPE).stdout.strip()


def run_and_check(suite, reports, command, log=None):
    """Reports even when the test command failed, so that the log names the broken tests."""
    failure = None
    try:
        if log:
            run_xcode_tests(*command, log=log)
        else:
            run(*command)
    except subprocess.CalledProcessError as error:
        failure = f"{suite}: the test command failed with status {error.returncode}"
    try:
        check(suite, reports)
    except (GateError, OSError, ValueError, KeyError, ET.ParseError, subprocess.CalledProcessError) as error:
        return "\n".join(filter(None, [failure, str(error)]))
    return failure


# iOS

def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def prepared_database(arguments):
    """The lime.db that the build must package: the one in the folder of the last LIME7_MODEL argument of xcodebuild.
    Without it the build takes the checked-in lime.db, which has no language model."""
    folders = [argument.partition("=")[2] for argument in arguments or [] if argument.startswith("LIME7_MODEL=")]
    if not folders or not Path(folders[-1]).is_absolute():
        raise GateError("the iOS gate needs --xcode LIME7_MODEL=FOLDER with the absolute folder of scripts/phone_database.py")
    file = Path(folders[-1]) / "lime.db"
    if not file.is_file():
        raise GateError(f"{file} is missing. Run: python3 scripts/phone_database.py")
    return file


def check_app_database(app, expected):
    """The built app has one database, lime.db. Its model is complete and it is the prepared file, byte for byte."""
    def is_database(file):
        with file.open("rb") as stream:
            return file.suffix == ".db" or stream.read(16) == b"SQLite format 3\0"

    found = sorted(str(file.relative_to(app)) for file in app.rglob("*") if file.is_file() and is_database(file))
    if found != ["lime.db"]:
        raise GateError(f"{app.name} must have one database, lime.db. It has: {', '.join(found) or 'none'}")
    try:
        phone_database.check(app / "lime.db")  # user_version, the version of the model and its rows
    except phone_database.Problem as problem:
        raise GateError(f"{app.name}: {problem}") from problem
    if digest(app / "lime.db") != expected:
        raise GateError(f"the lime.db in {app.name} is not the prepared file")
    print(f"{app.name} has one database, the prepared lime.db, SHA-256 {expected}", flush=True)


def build_client(folder, minimum="16.0"):
    source = ROOT / "LimeIME-iOS/LimeUITestHost"
    app = folder / "LDQPHost.app"
    app.mkdir(parents=True)
    info = plistlib.loads((source / "Info.plist").read_bytes())
    sdk = output("xcrun", "--sdk", "iphonesimulator", "--show-sdk-path")
    run("xcrun", "--sdk", "iphonesimulator", "swiftc", "-parse-as-library", "-sdk", sdk, "-target",
        f"{platform.machine()}-apple-ios{minimum}-simulator", source / "Host.swift",
        "-o", app / info["CFBundleExecutable"])
    shutil.copy(source / "Info.plist", app)
    run("codesign", "--force", "--sign", "-", app)
    return app


def create_simulator():
    phone = "com.apple.CoreSimulator.SimDeviceType.iPhone-17"
    runtimes = [r for r in json.loads(output("xcrun", "simctl", "list", "-j", "runtimes", "available"))["runtimes"]
                if r["platform"] == "iOS" and phone in [t["identifier"] for t in r["supportedDeviceTypes"]]]
    if not runtimes:
        raise GateError("no iOS runtime for iPhone 17")
    runtime = max(runtimes, key=lambda r: [int(part) for part in r["version"].split(".")])
    return output("xcrun", "simctl", "create", "LDQP-Gate", phone, runtime["identifier"])


def prepare_simulator(device, apps, created):
    """The host suite itself switches LIME on in Settings when the device is new."""
    if created:
        # English Settings, and no region keyboards between the system keyboard and LIME.
        for key, *value in (("AppleLanguages", "-array", "en-US"), ("AppleLocale", "-string", "en_US"),
                            ("AppleKeyboards", "-array", "en_US@sw=QWERTY;hw=Automatic")):
            run("xcrun", "simctl", "spawn", device, "defaults", "write", "-g", key, *value)
        run("xcrun", "simctl", "shutdown", device)  # The running system keeps the old values.
        run("xcrun", "simctl", "bootstatus", device, "-b")
    for app in apps:
        run("xcrun", "simctl", "install", device, app)


def start_app(device, app):
    """Starts an app one time before the tests. A slow machine can need minutes for the first start on a new simulator,
    and then XCUITest gives up. Only a start that did not happen is repeated. An app that started and ended again
    can be a fault of the app, so that is reported at once."""
    def simctl(*command):
        result = subprocess.run(["xcrun", "simctl", *command], text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=START_SECONDS)
        return result.stdout.strip() or f"status {result.returncode}"

    for number in range(1, START_TRIES + 1):
        print(f"first start of {app}, try {number} of {START_TRIES}", flush=True)
        try:
            answer = simctl("launch", "--terminate-running-process", device, app)
            started = re.search(rf"^{re.escape(app)}: (\d+)$", answer, re.M)
            if started:
                time.sleep(5)
                services = simctl("spawn", device, "launchctl", "list")
                if not re.search(rf"^{started[1]}\s.*UIKitApplication:{re.escape(app)}\[", services, re.M):
                    raise GateError(f"{app} started and ended again before the first test. No keyboard test ran.")
            # The next try, or the first test, begins with a new start.
            simctl("terminate", device, app)
            if started:
                print(f"{app} runs", flush=True)
                return
        except subprocess.TimeoutExpired as error:
            answer = f"no answer to {error.cmd[2]} in {START_SECONDS} seconds"
        print(f"it did not start: {answer}", flush=True)
    raise GateError(f"the simulator did not start {app} in {START_TRIES} tries. This is a problem of the machine, not a "
                    f"failed test. No keyboard test ran. Last answer: {answer}")


def crash_of_lime(device, since):
    """The name of a new crash report of LIME or its keyboard on this simulator. macOS writes it up to a minute later."""
    end = time.monotonic() + CRASH_REPORT_SECONDS
    while True:
        for report in sorted(CRASH_REPORTS.glob("Lime[IK]*.ips")):
            if report.stat().st_mtime >= since and device in report.read_text(errors="replace"):
                return report.name
        if time.monotonic() > end:
            return None
        time.sleep(5)


def failed_by_xcuitest(messages):
    return bool(messages) and all(XCUITEST_FAILURE.fullmatch(message.strip()) for message in messages)


def run_one_test(name, result, command):
    """Status and failure messages. Without a clean end of the command the test has not passed."""
    failed = False
    try:
        run_xcode_tests(*command(result, [name]), log=result.with_suffix(".log"), seconds=ROUND_SECONDS)
    except subprocess.CalledProcessError:
        failed = True  # The report tells why.
    except subprocess.TimeoutExpired:
        return f"no end in {ROUND_SECONDS // 60} minutes", []
    try:
        ran = [(status, messages) for test, status, messages in xcresult_tests(result) if test == name]
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError):
        return "no report", []
    status, messages = ran[0] if len(ran) == 1 else ("not run", [])
    return ("the test command failed", []) if failed and status == "Passed" else (status, messages)


def first_line(text):
    return text.strip().splitlines()[0][:300]


def warm_up(device, out, command):
    """The first keyboard test on a new simulator did all slow work: Settings, the import of the table, the first keyboard. There
    XCUITest often failed. Now a test that does not count does this work, until it has passed twice in a row.
    Returns the problem if LIME itself fails. That is not repeated, and the counted tests still run."""
    begin, passed, answer = time.monotonic(), 0, ""
    for number in range(1, WARM_UP_ROUNDS + 1):
        if time.monotonic() - begin > WARM_UP_SECONDS:
            break
        print(f"warm-up {number}", flush=True)
        since = time.time()
        status, messages = run_one_test(WARM_UP, out / f"ios-warm-up-{number}.xcresult", command)
        if status == "Passed":
            passed += 1
            if passed == 2:
                minutes = (time.monotonic() - begin) / 60
                print(f"the simulator is ready after {number} warm-ups and {minutes:.1f} minutes", flush=True)
                return None
            continue
        passed, answer = 0, first_line(messages[0] if messages else status)
        if status in ("Failed", "Skipped") and not failed_by_xcuitest(messages):
            return f"LIME failed in warm-up {number}, before the counted tests: {answer}"
        crash = crash_of_lime(device, since)
        if crash:
            return f"LIME crashed in warm-up {number}, before the counted tests ({crash}): {answer}"
        note(f"warm-up {number} failed because of XCUITest or the machine: {answer}")
    raise GateError(f"the simulator did not pass two warm-ups in a row. This is a problem of the machine, not a failed test. "
                    f"No counted keyboard test ran. Last answer: {answer or 'passed only once'}")


def run_host_tests(device, out, command):
    """Runs the keyboard tests. Only a test that XCUITest itself failed runs once more."""
    suite, since, failure, repeated = "ios-host", time.time(), None, {}
    result = out / f"{suite}.xcresult"
    try:
        run_xcode_tests(*command(result, selection(suite)), log=out / f"{suite}.log")
    except subprocess.CalledProcessError as error:
        failure = f"{suite}: the test command failed with status {error.returncode}"
    try:
        tests = list(xcresult_tests(result))
        names = [name for name, _, _ in tests]
        failed = {name: messages for name, status, messages in tests if status != "Passed"}
        lost = [name for name, messages in failed.items() if names.count(name) == 1 and failed_by_xcuitest(messages)]
        crash = crash_of_lime(device, since) if lost else None
        if crash:
            note(f"XCUITest failed in {len(lost)} tests, but LIME crashed too ({crash}). No test runs again.")
        elif len(lost) > MOST_REPEATS:
            note(f"XCUITest failed in {len(lost)} tests. That is a problem of the machine, and too many to run them again.")
        else:
            for number, name in enumerate(lost, 1):
                print(f"once more: {name}", flush=True)
                since = time.time()
                status, messages = run_one_test(name, out / f"{suite}-again-{number}.xcresult", command)
                crash = crash_of_lime(device, since) if status != "Passed" else None
                repeated[name] = [status]
                note(f"{name} ran twice, because XCUITest failed: {first_line(failed[name][0])} Second run: {status}"
                     + "".join(f", {first_line(message)}" for message in messages) + (f", LIME crashed: {crash}" if crash else ""))
            if failed and failed.keys() == repeated.keys() and failure and failure.endswith(" 65"):
                failure = None  # Status 65 says only that tests failed. Now their second result decides.
        check(suite, [result], repeated=repeated)
    except (GateError, OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        return "\n".join(filter(None, [failure, str(error)]))
    return failure


@contextlib.contextmanager
def system_log(device, path):
    """Writes down what LIME and iOS say about LIME during the tests. Afterwards the simulator has already forgotten it."""
    messages = ('process BEGINSWITH "Lime" AND (sender BEGINSWITH "Lime" OR sender == "libsqlite3.dylib" '
                'OR messageType == error OR messageType == fault) '
                f'OR process == "runningboardd" AND eventMessage CONTAINS "{KEYBOARD}"')
    with path.open("w") as file:
        process = subprocess.Popen(["xcrun", "simctl", "spawn", str(device), "log", "stream", "--style", "compact",
                                    "--predicate", messages], stdout=file, stderr=subprocess.STDOUT)
        try:
            yield
        finally:
            process.terminate()
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()


def ios(args):
    out = args.out / "ios"
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    derived = args.derived or out / "DerivedData"
    expected = digest(prepared_database(args.xcode))  # Before the long work.
    lime = derived / "Build/Products/Debug-iphonesimulator/LimeIME.app"
    device = args.device
    problems = []
    try:
        device = device or create_simulator()
        print(f"simulator {device}", flush=True)
        run("xcrun", "simctl", "bootstatus", device, "-b")

        def xcodebuild(action, scheme, *extra):
            return ["xcodebuild", action, "-project", ROOT / "LimeIME-iOS/LimeIME.xcodeproj", "-scheme", scheme,
                    "-destination", f"id={device}", "-derivedDataPath", derived,
                    "-parallel-testing-enabled", "NO", *(args.xcode or []), *extra]

        for suite, scheme, target in (("ios-unit", "LimeIME", "LimeTests"), ("ios-host", "LimeUITests", "LimeUITests")):
            if args.only and suite != args.only:
                continue
            run(*xcodebuild("build-for-testing", scheme), stdout=(out / f"{suite}-build.log").open("w"))
            try:
                check_app_database(lime, expected)
            except GateError as error:
                problems.append(f"{suite}: {error}")
                break
            if suite == "ios-host":
                with tempfile.TemporaryDirectory() as folder:
                    # Install LIME too: on a new device only the unit suite would have done it.
                    prepare_simulator(device, [lime, build_client(Path(folder))], not args.device)
                try:
                    for app in (CLIENT, "org.limeime"):
                        start_app(device, app)
                except GateError as error:
                    problems.append(f"{suite}: {error}")  # Keep the result of the unit tests.
                    break

            def tests(result, names):
                only = [f"-only-testing:{target}/{name}" for name in names]
                return xcodebuild("test-without-building", scheme, "-resultBundlePath", result, *only)

            if suite == "ios-host":
                with system_log(device, out / f"{suite}-system.log"):
                    try:
                        problems.append(warm_up(device, out, tests))
                    except GateError as error:
                        problems.append(f"{suite}: {error}")
                        break
                    problems.append(run_host_tests(device, out, tests))
                continue
            result = out / f"{suite}.xcresult"
            command = tests(result, selection(suite))
            if args.full:
                command = xcodebuild("test-without-building", scheme, "-resultBundlePath", result, f"-only-testing:{target}")
            with system_log(device, out / f"{suite}-system.log"):
                problems.append(run_and_check(suite, [result], command, log=out / f"{suite}.log"))
    finally:
        # Only the device that this run created, also after a failure or a signal.
        if device and not args.device:
            for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
                signal.signal(number, signal.SIG_IGN)
            subprocess.run(["xcrun", "simctl", "shutdown", device], check=False, stderr=subprocess.DEVNULL)
            run("xcrun", "simctl", "delete", device)
    return problems


# Android

ERROR_DIALOG = re.compile(r"(?:Application Not Responding|Application Error): [\w.:]+")


@contextmanager
def no_error_dialogs(adb):
    """An app of a slow new emulator, such as its launcher, can stop answering. The dialog about it then stays open and keeps
    the focus, so a test that needs the focus fails. Android ends such an app without a question while the setting is on.
    This does not hide a fault of LIME: the tests run in its process, so they end with it and the gate fails."""
    def shell(*command):
        return subprocess.run([str(adb), "shell", *command], check=True, text=True, stdout=subprocess.PIPE, timeout=60).stdout

    before = shell("settings", "get", "global", "hide_error_dialogs").strip()
    try:
        shell("settings", "put", "global", "hide_error_dialogs", "1")
        # The setting does not close a dialog that is open already. The home key does.
        for _ in range(DIALOG_TRIES):
            dialogs = sorted(set(ERROR_DIALOG.findall(shell("dumpsys", "window", "windows"))))
            if not dialogs:
                break
            print("LDQP note: closing a dialog of the system:", ", ".join(dialogs), flush=True)
            shell("input", "keyevent", "KEYCODE_HOME")
            time.sleep(2)
        else:
            raise GateError(f"a dialog of the system stays open: {', '.join(dialogs)}. This is a problem of the machine")
        yield
    finally:
        shell("settings", *(["delete", "global", "hide_error_dialogs"] if before == "null"
                            else ["put", "global", "hide_error_dialogs", before]))


def android(args):
    out = args.out / "android"
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    studio = ROOT / "LimeStudio"
    build = studio / "app/build"
    gradle = [studio / "gradlew", "-p", studio, "--no-daemon", "--stacktrace", *(args.gradle or [])]
    problems = []

    def suite(name, results, command):
        if args.only and name != args.only:
            return
        # An old report must never count.
        shutil.rmtree(results, ignore_errors=True)
        problem = run_and_check(name, [results], command)
        if results.exists():
            shutil.copytree(results, out / name)
        problems.append(problem)

    unit = [] if args.full else [f"--tests={java_class('android-unit', name).replace('/', '.')}" for name in selection("android-unit")]
    suite("android-unit", build / "test-results/testDebugUnitTest",
          gradle + [":app:testDebugUnitTest", "--rerun", *unit])
    if args.only == "android-unit":
        return problems
    adb = shutil.which("adb") or Path(os.environ.get("ANDROID_HOME", "")) / "platform-tools/adb"
    try:
        with no_error_dialogs(adb):
            # Separate processes, because the host suite replaces the running keyboard service.
            for name in ("android-search", "android-host"):
                classes = ",".join(java_class("android", test).replace("/", "#") for test in selection(name))
                suite(name, build / "outputs/androidTest-results/connected",
                      gradle + [":app:connectedDebugAndroidTest",
                                f"-Pandroid.testInstrumentationRunnerArguments.class={classes}"])
            # Pictures of the keyboard are evidence only, so their absence is no failure.
            subprocess.run([adb, "pull", "/data/local/tmp/ldqp-captures", out], check=False)
    except (GateError, OSError, subprocess.SubprocessError) as error:
        problems.append(f"android emulator: {error}")
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    for name, action in (("ios", ios), ("android", android)):
        command = commands.add_parser(name)
        command.set_defaults(action=action)
        command.add_argument("--out", type=Path, default=ROOT / "build/ldqp-gate")
        command.add_argument("--only", choices=[suite for suite in SUITES if suite.startswith(name)],
                             help="run one suite while working on it; this is not the complete gate")
        command.add_argument("--full", action="store_true", help="run the complete unit suite, not only the gate")
    commands.choices["ios"].add_argument("--device", help="existing simulator; the default creates and deletes one")
    commands.choices["ios"].add_argument("--derived", type=Path)
    commands.choices["ios"].add_argument("--xcode", action="append", help="extra xcodebuild argument")
    commands.choices["android"].add_argument("--gradle", action="append", help="extra Gradle argument")
    checker = commands.add_parser("check")
    checker.add_argument("suite", choices=SUITES)
    checker.add_argument("reports", nargs="+")
    checker.set_defaults(action=lambda args: check(args.suite, args.reports))
    args = parser.parse_args()
    # Turn a stop request into an exception, so that the cleanup runs.
    for number in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(number, lambda received, _: sys.exit(128 + received))
    if getattr(args, "out", None):
        args.out = args.out.resolve()
    try:
        problems = list(filter(None, args.action(args) or []))
    except (GateError, OSError, subprocess.CalledProcessError) as error:
        problems = [str(error)]
    for problem in problems:
        print(f"GATE FAILED: {problem}", file=sys.stderr)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    for text in notes:
        print(f"GATE NOTE: {text}")
    if notes and summary:
        with open(summary, "a", encoding="utf-8") as file:
            file.writelines(f"- LDQP gate: {text}\n" for text in notes)
    if not problems:
        print(f"{args.only} passed, other suites not run" if getattr(args, "only", None) else "GATE PASSED")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
