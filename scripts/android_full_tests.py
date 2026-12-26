#!/usr/bin/env python3
"""The complete Android test set, divided over several emulators. See docs/LDQP_REGRESSION_GATE.md.

  android_full_tests.py plan --jobs 4                      shows what each job runs
  android_full_tests.py run --jobs 4 --job 1 --apks DIR    runs one part on the connected emulator
  android_full_tests.py collect --jobs 4 --results DIR     compares all results with the source and prints the totals

The tests come from the source files, so a new test or class cannot be forgotten. android_full_tests.txt has only the
known exceptions, the least number of tests and the measured times. No test is repeated.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
from pathlib import Path

from check_tests import FOLDERS, test_names
from ldqp_gate import GateError, junit_results, no_error_dialogs

LIST = Path(__file__).with_suffix(".txt")
RUNNER = "org.limeime.test/androidx.test.runner.AndroidJUnitRunner"
TEST_SECONDS, SPLIT_SECONDS = 0.1, 30  # For a test without a measured time. The second one is for a divided class.
RESULTS = {"0": "Passed", "-1": "Failed", "-2": "Failed", "-3": "Not run", "-4": "Not run"}
MARK = re.compile(r"INSTRUMENTATION_(STATUS|STATUS_CODE|RESULT|CODE|FAILED|ABORTED)\b:? ?(.*)")


class Settings:
    """Lines: least unit|device N, time CLASS[/TEST] SECONDS, split CLASS, together CLASS CLASS..., not-run CLASS/TEST REASON"""

    def __init__(self, path):
        self.least, self.time, self.split, self.together, self.not_run = {}, {}, set(), [], {}
        for number, line in enumerate(path.read_text().splitlines(), 1):
            fields = line.split("#")[0].split()
            if not fields:
                continue
            kind, *rest = fields
            if kind == "least" and len(rest) == 2 and rest[0] in ("unit", "device"):
                self.least[rest[0]] = int(rest[1])
            elif kind == "time" and len(rest) == 2:
                self.time[rest[0]] = float(rest[1])
            elif kind == "split" and len(rest) == 1:
                self.split.add(rest[0])
            elif kind == "together" and len(rest) > 1:
                self.together.append(rest)
            elif kind == "not-run" and len(rest) > 1 and rest[0] not in self.not_run:
                self.not_run[rest[0]] = " ".join(rest[1:])
            else:
                raise GateError(f"{path.name}:{number}: bad line")


def source_tests(root, folder):
    """{Class: (full name, [Class/test])}, in the order of the full names."""
    found = {}
    base = root / FOLDERS[folder]
    for file in base.rglob("*.kt"):
        if "@Test" in file.read_text(encoding="utf-8"):
            raise GateError(f"{file.name}: tests in Kotlin are not read yet, so they would be forgotten")
    for file in sorted(base.rglob("*.java")):
        # The folder can differ from the package.
        package = re.search(r"^\s*package\s+([\w.]+)\s*;", file.read_text(encoding="utf-8"), re.M)
        for test in test_names(file):
            name = test.split("/")[0]
            # The name of a class inside another one has the outer class too.
            full = (f"{package[1]}." if package else "") + file.stem + ("" if name == file.stem else f"${name}")
            if found.setdefault(name, (full, []))[0] != full:
                raise GateError(f"two test classes have the name {name}")
            found[name][1].append(test)
    if not found:
        raise GateError(f"no tests in {base}")
    return dict(sorted(found.items(), key=lambda item: item[1][0]))


def plan(classes, settings, jobs):
    """One list of (class, tests or None) for each job. The longest part goes first, always to the job with the least work."""
    parts = []
    grouped = [name for group in settings.together for name in group]
    for name in [*grouped, *settings.split]:
        if name not in classes or grouped.count(name) + (name in settings.split) != 1:
            raise GateError(f"{name} is not in the source, or it is listed twice")
    for group in settings.together + [[name] for name in classes if name not in grouped]:
        if group[0] in settings.split:
            parts += [(settings.time.get(test, SPLIT_SECONDS), [(group[0], test)]) for test in classes[group[0]][1]]
        else:
            parts.append((sum(settings.time.get(name, TEST_SECONDS * len(classes[name][1])) for name in group),
                          [(name, None) for name in group]))
    work = [[0.0, number, []] for number in range(jobs)]
    for seconds, part in sorted(parts, key=lambda part: (-part[0], part[1][0])):
        least = min(work, key=lambda job: job[:2])
        least[0] += seconds
        least[2] += part
    order = {name: at for at, name in enumerate(classes)}
    if any(not part for _, _, part in work):
        raise GateError(f"there is not enough work for {jobs} jobs")
    result = []
    for seconds, _, part in work:
        tests = {}
        for name, test in sorted(part, key=lambda item: order[item[0]]):
            tests.setdefault(name, []).append(test)
        result.append((seconds, {name: [test for test in classes[name][1] if test in listed] if listed != [None] else None
                                 for name, listed in tests.items()}))
    return result


def runs(part, classes, settings):
    """The runs of one job, each in a process of its own. A divided class replaces the running keyboard service, so it is
    not in the process of the others, and it runs after them."""
    others = [classes[name][0] for name in part if name not in settings.split]
    divided = [[f"{classes[name][0]}#{test.split('/')[1]}" for test in tests]
               for name, tests in part.items() if name in settings.split]
    return [names for names in [others, *divided] if names]


def instrument(adb, names, log):
    """Each line of the log gets the second in which it came. The runner itself reports no times.
    localTables: the workflow puts the tables of the tested commit into the test app, so that no test needs a download."""
    command = [str(adb), "shell", "am", "instrument", "-w", "-r", "-e", "localTables", "true",
               "-e", "class", "'" + ",".join(names) + "'", RUNNER]
    start = time.monotonic()
    with log.open("w", encoding="utf-8") as file, \
            subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace") as process:
        for line in process.stdout:
            file.write(f"{time.monotonic() - start:.2f}\t{line}")
            file.flush()  # The log must be complete if the time of the job runs out.
        status = process.wait()
        file.write(f"{time.monotonic() - start:.2f}\tADB STATUS {status}\n")


def device_results(log):
    """[(test, status, seconds, message)] and what was wrong with the whole run."""
    results, values, key, begun, end, ended = [], {}, None, None, None, None
    for line in log.read_text(encoding="utf-8").splitlines():
        second, _, text = line.partition("\t")
        if text.startswith("ADB STATUS "):
            ended = text.split()[-1]
            continue
        mark = MARK.match(text)
        if not mark:
            if key:
                values[key] += "\n" + text
            continue
        kind, rest = mark.groups()
        if kind in ("STATUS", "RESULT"):
            key, _, value = rest.partition("=")
            values[key] = value
            continue
        if kind == "STATUS_CODE":
            name = f"{re.split(r'[.$]', values.get('class', ''))[-1]}/{values.get('test', '')}"
            if rest == "1":
                begun = (name, float(second))
            else:
                seconds = float(second) - begun[1] if begun and begun[0] == name else 0.0
                results.append((name, RESULTS.get(rest, f"Unknown {rest}"), seconds, values.get("stack", "")))
                begun = None
        else:
            end = f"{kind} {rest} {values.get('shortMsg', '')} {values.get('longMsg', '')}".strip()
        values, key = {}, None
    problems = []
    if begun:
        problems.append(f"{log.name}: {begun[0]} began and did not end")
    if end != "CODE -1" or ended != "0":
        problems.append(f"{log.name}: the run did not end normally ({end or 'no end'}, adb {ended or 'stopped'})")
    return results, problems


def judge(kind, wanted, found, settings, least):
    """The counts, and what is wrong. `found` has (test, status, seconds, message)."""
    by_test, problems = {}, []
    for name, status, _, message in found:
        by_test.setdefault(name, []).append((status, message))
    counts = {"in the source": len(wanted), "passed": 0, "failed": 0, "not run, known": 0, "not run, not known": 0}
    for name in [*wanted, *(name for name in by_test if name not in wanted)]:
        results = by_test.get(name, [("Not run", "no result")])
        status, message = results[0]
        if len(results) > 1:
            status, message = "Failed", "it ran more than one time: " + ", ".join(status for status, _ in results)
        if status == "Passed" and name in settings.not_run:
            counts["passed"] += 1
            problems.append(f"{name} passed. Remove it from the tests that are known not to run")
        elif status == "Passed":
            counts["passed"] += 1
        elif status == "Not run" and name in settings.not_run and name in by_test:
            counts["not run, known"] += 1
        else:
            counts["not run, not known" if status == "Not run" else "failed"] += 1
            problems.append(f"{name}: {status}. " + "\n      ".join(message.strip().splitlines()[:6]))
    if least is not None and len(wanted) < least:
        problems.append(f"{kind}: the source has {len(wanted)} tests, the list says at least {least}")
    return counts, problems


def run_command(args, classes, settings):
    seconds, part = plan(classes, settings, args.jobs)[args.job - 1]
    wanted = [test for name, tests in part.items() for test in tests or classes[name][1]]
    print(f"job {args.job} of {args.jobs}: {len(wanted)} tests, about {seconds:.0f} s", flush=True)
    args.out.mkdir(parents=True, exist_ok=True)
    adb = shutil.which("adb") or Path(os.environ.get("ANDROID_HOME", "")) / "platform-tools/adb"
    found, problems = [], []
    with no_error_dialogs(adb):
        for apk in ("app.apk", "test.apk"):
            subprocess.run([adb, "install", "-r", "-t", "-g", args.apks / apk], check=True, timeout=300)
        subprocess.run([adb, "logcat", "-G", "16M"], check=False, timeout=60)
        for number, names in enumerate(runs(part, classes, settings), 1):
            log = args.out / f"device-{args.job}-{number}.log"
            print(f"run {number}: {' '.join(names)}", flush=True)
            instrument(adb, names, log)
            results, wrong = device_results(log)
            found += results
            problems += wrong
            for name, status, took, _ in results:
                print(f"{status:8} {took:6.1f} s  {name}", flush=True)
            with (args.out / f"logcat-{args.job}-{number}.txt").open("wb") as file:
                subprocess.run([adb, "logcat", "-d"], stdout=file, check=False, timeout=120)
            subprocess.run([adb, "logcat", "-c"], check=False, timeout=60)
    counts, wrong = judge("device", wanted, found, settings, None)
    print(counts)
    return problems + wrong


def collect(args, classes, settings):
    problems, rows, times = [], [], {}
    unit = [test for _, tests in source_tests(args.root, "android-unit").values() for test in tests]
    device = [test for _, tests in classes.values() for test in tests]
    for name in settings.not_run:
        if name not in unit + device:
            problems.append(f"{name} is not in the source. Remove it from the tests that are known not to run")
    try:
        found = [(name, {"Skipped": "Not run"}.get(status, status), 0.0, "") for name, status in junit_results(args.results / "unit")]
    except (GateError, OSError, ET.ParseError) as error:
        found = []
        problems.append(f"unit tests: {error}")
    counts, wrong = judge("unit", unit, found, settings, settings.least.get("unit"))
    rows.append(("Unit tests, no emulator", counts, None))
    problems += wrong
    found = []
    parts = plan(classes, settings, args.jobs)
    for number, (_, part) in enumerate(parts, 1):
        results = []
        for run in range(1, len(runs(part, classes, settings)) + 1):
            log = args.results / f"device-{number}" / f"device-{number}-{run}.log"
            if not log.is_file():
                problems.append(f"job {number}: there is no {log.name}")
                continue
            more, wrong = device_results(log)
            results += more
            problems += wrong
        wanted = [test for name, tests in part.items() for test in tests or classes[name][1]]
        rows.append((f"Emulator {number}", judge("", wanted, results, settings, None)[0], sum(result[2] for result in results)))
        found += results
    counts, wrong = judge("device", device, found, settings, settings.least.get("device"))
    rows.append(("**All emulators**", counts, sum(result[2] for result in found)))
    problems += wrong
    heads = list(counts)
    lines = [f"| Tests | {' | '.join(heads)} | seconds in tests |", "|---" * (len(heads) + 2) + "|"]
    lines += [f"| {name} | {' | '.join(str(counts[head]) for head in heads)} | {'' if took is None else round(took)} |"
              for name, counts, took in rows]
    lines += ["", *(f"- Not run, known: `{name}`: {reason}" for name, reason in settings.not_run.items())]
    text = "\n".join([*lines, "", *(f"- **Problem:** {problem}" for problem in problems)])
    print(text, flush=True)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as file:
            file.write(text + "\n")
    for name, _, took, _ in found:
        key = name if name.split("/")[0] in settings.split else name.split("/")[0]
        times[key] = times.get(key, 0) + took
    print("\nMeasured times for android_full_tests.txt:")
    for name, took in sorted(times.items(), key=lambda item: -item[1]):
        if took >= 1:
            print(f"time {name} {took:.0f}")
    return problems


def show(args, classes, settings):
    for number, (seconds, part) in enumerate(plan(classes, settings, args.jobs), 1):
        print(f"job {number}, about {seconds:.0f} s")
        for names in runs(part, classes, settings):
            print("  " + " ".join(names))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    for name, action in (("plan", show), ("run", run_command), ("collect", collect)):
        command = commands.add_parser(name)
        command.set_defaults(action=action)
        command.add_argument("--root", type=Path, default=LIST.parent.parent, help="the source that is tested")
        command.add_argument("--jobs", type=int, required=True)
    commands.choices["run"].add_argument("--job", type=int, required=True)
    commands.choices["run"].add_argument("--apks", type=Path, required=True)
    commands.choices["run"].add_argument("--out", type=Path, required=True)
    commands.choices["collect"].add_argument("--results", type=Path, required=True)
    args = parser.parse_args()
    try:
        if not 1 <= getattr(args, "job", 1) <= args.jobs:
            raise GateError(f"there is no job {args.job} of {args.jobs}")
        # A commit from before this script has no list. Then the one beside the script counts, without its totals.
        own = args.root / "scripts" / LIST.name
        settings = Settings(own if own.is_file() else LIST)
        classes = source_tests(args.root, "android")
        if not own.is_file():
            print("This commit has no list of its own, so the least number of tests is not checked.")
            settings.least = {}
            known = {test for _, tests in classes.values() for test in tests}
            settings.not_run = {name: reason for name, reason in settings.not_run.items() if name in known}
            settings.split &= classes.keys()
            settings.together = [group for group in ([name for name in group if name in classes] for group in settings.together) if group]
        elif set(settings.least) != {"unit", "device"}:
            raise GateError(f"{own.name} needs the least number of tests for unit and device")
        problems = args.action(args, classes, settings) or []
    except (GateError, OSError, subprocess.SubprocessError) as error:
        problems = [str(error)]
    for problem in problems:
        print(f"FAILED: {problem}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
