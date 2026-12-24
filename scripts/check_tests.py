#!/usr/bin/env python3
"""Refuses the usual forms of tests that cannot fail.

  check_tests.py [--base REVISION]     compares the tests with known_weak_tests.txt
  check_tests.py --shorten             removes the lines that are no longer needed

A test is weak if it
  - has no assertion, also not in the helper methods that it calls,
  - has an assertion that is always true, such as assertTrue(true), assertTrue(size() >= 0),
    or assertNotNull(e) in a catch block. Behind an ignored exception it hides a broken test,
  - never runs: @Ignore, or a throw XCTSkip without a condition,
  - has all its assertions in a try block, and a catch block of it checks nothing,
  - can return before its first assertion, as in if (list == null) return;
known_weak_tests.txt has the weak tests from before this check. A new one is refused, and the list
can only become shorter: a line must go with its test, and with --base no line can be added.
The check reads the text only and does not find everything. It misses a comparison with the wrong value or
with too little data, an assertion in a loop over an empty list, and a helper method that skips its assertion.
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
KNOWN = Path(__file__).with_name("known_weak_tests.txt")
FOLDERS = {
    "android-unit": "LimeStudio/app/src/test/java",
    "android": "LimeStudio/app/src/androidTest/java",
    "ios-unit": "LimeIME-iOS/LimeTests",
    "ios-ui": "LimeIME-iOS/LimeUITests",
}
OPEN, CLOSE = "([{", ")]}"
KEYWORDS = {"if", "for", "while", "switch", "catch", "synchronized", "return", "new", "else", "try", "do", "guard"}
NUMBER = r"-?\d+(?:\.\d+)?[LlFfDd]?"
LITERAL = re.compile(rf'(?:true|false|null|nil|{NUMBER}|"[^"]*"|\'[^\']*\')')


def blank(text, swift):
    """Comments become spaces and the characters in strings become x. Every position stays the same."""
    out = list(text)

    def erase(start, end, by=" "):
        for at in range(start, min(end, len(text))):
            if out[at] != "\n":
                out[at] = by

    def string(at):
        """at is the opening quote or #; returns the position behind the string."""
        hashes = re.match(r"#*", text[at:]).group() if swift else ""
        start = at + len(hashes)
        quote = '"""' if text.startswith('"""', start) else text[start]
        begin = place = start + len(quote)
        end, escape = quote + hashes, "\\" + hashes
        while place < len(text) and not text.startswith(end, place):
            if text.startswith(escape, place):
                place += len(escape)
                if swift and text[place:place + 1] == "(":
                    depth = 0
                    while place < len(text):
                        if text[place] == '"':
                            place = string(place)
                            continue
                        depth += {"(": 1, ")": -1}.get(text[place], 0)
                        place += 1
                        if not depth:
                            break
                    continue
            elif text[place] == "\n" and len(quote) == 1:
                break  # Not a string after all. Do not lose the rest of the file.
            place += 1
        erase(begin, place, "x")
        return place + len(end)

    at = 0
    while at < len(text):
        if text.startswith("//", at):
            end = text.find("\n", at)
            end = len(text) if end < 0 else end
            erase(at, end)
            at = end
        elif text.startswith("/*", at):
            start, depth = at, 0
            while at < len(text):
                if text.startswith("/*", at) and (swift or not depth):
                    depth, at = depth + 1, at + 2
                elif text.startswith("*/", at):
                    depth, at = depth - 1, at + 2
                    if not depth:
                        break
                else:
                    at += 1
            erase(start, at)
        elif text[at] == '"' or (not swift and text[at] == "'") or (swift and re.match(r'#+"', text[at:at + 9])):
            at = string(at)
        else:
            at += 1
    return "".join(out)


def closing(code, at):
    """The position of the bracket that closes the one at `at`."""
    depth = 0
    for place in range(at, len(code)):
        if code[place] in OPEN:
            depth += 1
        elif code[place] in CLOSE:
            depth -= 1
            if not depth:
                return place
    return len(code) - 1


def split(code, start, end, separator):
    """The parts of code[start:end] between separators that are outside of brackets, as positions."""
    parts, depth, begin, at = [], 0, start, start
    while at < end:
        if code[at] in OPEN:
            depth += 1
        elif code[at] in CLOSE:
            depth -= 1
        elif not depth and code.startswith(separator, at):
            parts.append((begin, at))
            at += len(separator)
            begin = at
            continue
        at += 1
    return parts + [(begin, end)]


class Source:
    def __init__(self, path):
        self.path, self.swift = path, path.suffix == ".swift"
        self.text = path.read_text(encoding="utf-8")
        self.code = blank(self.text, self.swift)
        self.methods = {}  # name -> [(start, end) of the body]
        self.tests = []    # (class, name, start of the head, body)
        self.supers = set()
        classes = []
        for found in re.finditer(r"\b(?:class|extension|struct|enum|interface)\s+(\w+)([^{;]*)\{", self.code):
            classes.append((found.start(), closing(self.code, found.end() - 1), found[1]))
            self.supers.update(re.findall(r"\b[A-Z]\w+", found[2]))
        self.classes = {name for _, _, name in classes}

        head = r"\bfunc\s+(\w+)\s*(?:<[^>]*>)?\s*\(" if self.swift else r"\b(\w+)\s*\("
        for found in re.finditer(head, self.code):
            name, start = found[1], closing(self.code, found.end() - 1) + 1
            tail = re.match(r"[^{};]*\{" if self.swift else r"\s*(?:throws\s+[\w.,\s]+)?\{", self.code[start:])
            if name in KEYWORDS or not tail or not self.swift and re.search(r"\bnew\s+$", self.code[:found.start()][-20:]):
                continue
            body = (start + tail.end() - 1, closing(self.code, start + tail.end() - 1))
            self.methods.setdefault(name, []).append(body)
            around = [(end - begin, owner) for begin, end, owner in classes if begin < found.start() < end]
            owner = min(around)[1] if around else path.stem
            if self.swift:
                if name.startswith("test") and not self.code[found.end():start - 1].strip():
                    self.tests.append((owner, name, found.start(), body))
            else:
                last = max(self.code.rfind(mark, 0, found.start()) for mark in ";{}")
                notes = self.code[last + 1:found.start()]
                # The braces of an annotation such as {A.class} would hide the ones before it.
                if re.search(r"@Test\b", notes):
                    self.tests.append((owner, name, last + 1, body))

    def calls(self, body):
        """(name, start) of the own methods that the body calls."""
        for found in re.finditer(r"(?:\b(self|this|super)\s*[?!]?\.\s*|(\.)\s*)?\b(\w+)\s*[({]", self.code[body[0]:body[1]]):
            if not found[2]:
                yield found[3], body[0] + found.start()

    def assertions(self, body):
        """(name, arguments as positions, start) of every assertion."""
        names = (r"(?:XCTAssert\w*|XCTFail|XCTUnwrap|waitForExpectations|wait|fulfillment)" if self.swift
                 else r"(?:assert\w*|fail|verify\w*|AssertionError)")
        for found in re.finditer(rf"\b({names})\s*\(", self.code[body[0]:body[1]]):
            name, bracket = found[1], body[0] + found.end() - 1
            end = closing(self.code, bracket)
            if name in ("wait", "fulfillment") and not re.match(r"\(\s*(for|of)\s*:", self.code[bracket:]):
                continue
            yield name, split(self.code, bracket + 1, end, ","), body[0] + found.start()
        if not self.swift:
            for found in re.finditer(r"\bassert\s+[^;(]", self.code[body[0]:body[1]]):
                yield "assert", [], body[0] + found.start()

    def silent(self, body):
        """The try blocks (Swift: do) with a catch block that checks nothing, as positions. After fail() in the
        try block the exception is the expected result."""
        for found in re.finditer(r"\bdo\s*\{" if self.swift else r"\btry\s*[({]", self.code[body[0]:body[1]]):
            start = body[0] + found.end() - 1
            if self.code[start] == "(":  # try with resources
                start = self.code.index("{", closing(self.code, start))
            end = place = closing(self.code, start)
            while catch := re.match(r"\s*catch\b[^{]*\{", self.code[place + 1:]):
                begin = place + catch.end()
                place = closing(self.code, begin)
                block = (begin, place)
                if not (re.search(r"\bthrow\b", self.code[begin:place]) or re.search(r"\b(fail|XCTFail)\s*\(", self.code[start:end])
                        or any(not self.always_true(*check, body) for check in self.assertions(block))):
                    yield start, end
                    break

    def returns(self, body):
        """The positions where the test itself returns. A return in a closure or an inner class is left
        out, and one for an iOS version that does not have the feature."""
        for found in re.finditer(r"\breturn\s*[;}\n]", self.code[body[0]:body[1]]):
            at, depth, own = body[0] + found.start(), 0, True
            for place in range(at - 1, body[0], -1):
                depth += {"}": 1, "{": -1}.get(self.code[place], 0)
                if depth < 0:
                    depth = 0
                    head = re.split(r"[;{}\n]" if self.swift else r"[;{}]", self.code[body[0]:place])[-1].strip()
                    own = own and "#available" not in head and bool(re.match(r"(if|else|guard|for|while|switch|do|try|catch|finally|synchronized)\b", head)
                                       or re.search(r"\belse$", head))
            if own:
                yield at

    def part(self, place):
        """The text without spaces, and a cleaned form of it in which strings have no content."""
        return " ".join(self.text[slice(*place)].split()), "".join(self.code[slice(*place)].split())

    def always_true(self, name, arguments, start, body):
        if name in ("XCTFail", "fail", "assert", "AssertionError", "XCTUnwrap", "waitForExpectations", "wait",
                    "fulfillment", "XCTAssertNoThrow", "XCTAssertThrowsError") or name.startswith("verify"):
            return False
        places = [place for place in arguments if self.part(place)[1]]
        texts = [self.part(place) for place in places]
        if not texts:
            return False
        caught = self.caught(start, body)
        if None in caught:
            return False
        kind = name.removeprefix("XCTAssert").removeprefix("assert")
        if self.swift:
            texts = [(whole, clean) for whole, clean in texts if not re.match(r"(file|line|accuracy):", clean)]
            values = texts[:2]
        else:
            values = texts[-2:]
        one = values[0] if self.swift else values[-1]
        if kind in ("True", ""):
            place = places[0] if self.swift else places[-1]
            return self.true(place)
        if kind == "False":
            return one[1] in ("false", "!true")
        if kind in ("NotNull", "NotNil"):
            return one[1] in caught or bool(LITERAL.fullmatch(one[0])) and one[1] not in ("null", "nil")
        if kind in ("Null", "Nil"):
            return one[1] in ("null", "nil")
        if len(values) < 2:
            return False
        first, second = values
        if kind in ("Equals", "Equal", "Same", "Identical"):
            return first[0] == second[0] and (bool(LITERAL.fullmatch(first[0])) or bool(re.fullmatch(r"\w+", first[0])))
        if kind == "GreaterThanOrEqual":  # Swift
            return re.fullmatch(NUMBER, second[1]) and (
                float(second[1]) < 0 or float(second[1]) == 0 and bool(re.search(r"\.count$", first[1])))
        return False

    def true(self, place):
        whole, clean = self.part(place)
        if clean in ("true", "!false", "Boolean.TRUE"):
            return True
        ors = [self.part(piece)[1] for piece in split(self.code, *place, "||")]
        if len(ors) > 1:
            opposite = {"==": "!=", "!=": "==", ">=": "<", "<": ">=", ">": "<=", "<=": ">"}
            for piece in ors:
                pair = re.fullmatch(r"(.+?)(==|!=|>=|<=|>|<)(.+)", piece)
                if piece == "true" or "!" + piece in ors or pair and pair[1] + opposite[pair[2]] + pair[3] in ors:
                    return True
            return any(self.never_negative(piece) for piece in ors)
        return self.never_negative(clean)

    @staticmethod
    def never_negative(clean):
        return bool(re.fullmatch(r"[^&|<>=]+(\.size\(\)|\.length\(\)|\.length|\.count|\.getCount\(\))>=0", clean)
                    or re.fullmatch(r"[^&|<>=]+>=-\d+", clean))

    def caught(self, start, body):
        """The names of the exceptions of the catch blocks around `start`. If the block before the catch
        ends with fail(), the exception is the expected result, and None is one of the names."""
        names = set()
        pattern = r"\bcatch\b[^{(]*\{" if self.swift else r"\bcatch\s*\(([^)]*)\)\s*\{"
        for found in re.finditer(pattern, self.code[body[0]:body[1]]):
            begin = body[0] + found.end() - 1
            if begin < start < closing(self.code, begin):
                names.add("error" if self.swift else found[1].split()[-1])
                before, depth = body[0] + found.start(), 0
                block = before = self.code.rfind("}", 0, before)
                while before > body[0]:
                    depth += {"}": 1, "{": -1}.get(self.code[before], 0)
                    if not depth:
                        break
                    before -= 1
                if re.search(r"\b(fail|XCTFail)\s*\(", self.code[before:block]):
                    names.add(None)
        return names


def weak_tests(folder):
    """{Class/test: reason} of one test folder, and the number of all tests."""
    sources = [Source(path) for path in sorted(folder.rglob("*")) if path.suffix in (".java", ".swift")]
    owners = {name: source for source in sources for name in source.classes}
    shared = {}  # Swift helpers in an extension of XCTestCase in another file
    for source in sources:
        if source.swift and "XCTestCase" in source.classes:
            shared.update({name: source for name in source.methods})
    memory = {}

    def helper(source, name, visited=()):
        """Whether an own, inherited or shared helper method has a real assertion."""
        key = (source.path, name)
        if key in memory:
            return memory[key]
        if key in visited:
            return False
        places = [(source, body) for body in source.methods.get(name, [])]
        if not places:
            parents = [owners[parent] for parent in source.supers if parent in owners and owners[parent] is not source]
            places = [(parent, body) for parent in parents for body in parent.methods.get(name, [])]
        if not places and name in shared:
            places = [(shared[name], body) for body in shared[name].methods[name]]
        result = any(asserts(where, body, (*visited, key)) for where, body in places)
        if not visited:
            memory[key] = result
        return result

    def checks(source, body, visited=()):
        """The positions of the real assertions and of the calls of helper methods that have one."""
        for found in source.assertions(body):
            if not source.always_true(*found, body):
                yield found[2]
        for name, start in source.calls(body):
            if helper(source, name, visited):
                yield start
        # A static helper of another test class
        for found in re.finditer(r"\b([A-Z]\w+)\s*\.\s*(\w+)\s*\(", source.code[body[0]:body[1]]):
            owner = owners.get(found[1])
            if owner and owner is not source and helper(owner, found[2], visited or ("",)):
                yield body[0] + found.start()

    def asserts(source, body, visited=()):
        return any(True for _ in checks(source, body, visited))

    weak, count = {}, 0
    for source in sources:
        for owner, name, head, body in source.tests:
            count += 1
            notes = source.code[head:body[0]] + source.code[max(0, head - 200):head].rpartition("}")[2]
            inner = source.code[body[0] + 1:body[1]]
            skip = re.search(r"\bthrow\s+XCTSkip\b", inner)
            if "@Ignore" in notes or skip and inner.count("{", 0, skip.start()) == inner.count("}", 0, skip.start()):
                reason = "never runs"
            elif not (asserts(source, body) or re.search(r"\bexpected\s*=", notes)):
                reason = "only always true" if any(source.assertions(body)) else "no assertion"
            elif any(source.always_true(*found, body) for found in source.assertions(body)):
                reason = "also always true"
            else:
                places = list(checks(source, body))
                hidden = list(source.silent(body))
                if places and all(any(start < place < end for start, end in hidden) for place in places):
                    reason = "an exception hides its checks"
                elif places and any(place < min(places) for place in source.returns(body)):
                    reason = "can return before its first check"
                else:
                    continue
            weak[f"{owner}/{name}"] = reason
    return weak, count


def test_names(path):
    """Every test in one source file as Class/test."""
    return [f"{owner}/{name}" for owner, name, _, _ in Source(path).tests]


def parse(text):
    lines = [line.split("#")[0].strip() for line in text.splitlines()]
    return {tuple(line.split(None, 2)[:2]) for line in lines if line}


def before(base):
    """The list of the base revision, or None if it has none."""
    name = KNOWN.relative_to(ROOT).as_posix()
    subprocess.run(["git", "cat-file", "-e", f"{base}^{{commit}}"], cwd=ROOT, check=True)
    if not subprocess.run(["git", "ls-tree", base, "--", name], cwd=ROOT, check=True, stdout=subprocess.PIPE).stdout:
        return None
    return parse(subprocess.run(["git", "show", f"{base}:{name}"], cwd=ROOT, check=True, text=True,
                                stdout=subprocess.PIPE).stdout)


def problems(weak, known, base=None):
    """What is wrong, one line each. `weak` is {(folder, test): reason}."""
    result = [f"{' '.join(key)}: {weak[key]}. The test cannot fail, or a part of it checks nothing."
              for key in sorted(weak.keys() - known)]
    result += [f"{' '.join(key)}: is no weak test any more. Remove its line, for example with --shorten."
               for key in sorted(known - weak.keys())]
    if base is not None:
        result += [f"{' '.join(key)}: was added to the list. The list can only become shorter; correct the test."
                   for key in sorted(known - base)]
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--base", help="revision whose list must contain every line of the present one")
    parser.add_argument("--shorten", action="store_true")
    args = parser.parse_args()
    weak = {}
    for name, folder in FOLDERS.items():
        found, count = weak_tests(ROOT / folder)
        if not count:
            raise SystemExit(f"no tests in {folder}")
        weak.update({(name, test): reason for test, reason in found.items()})
        print(f"{name}: {len(found)} of {count} tests are weak")
    known = parse(KNOWN.read_text())
    if args.shorten:
        kept = [line for line in KNOWN.read_text().splitlines(True) if not parse(line) or parse(line) <= weak.keys()]
        KNOWN.write_text("".join(kept))
        known = parse("".join(kept))
    found = problems(weak, known, before(args.base) if args.base else None)
    for problem in found:
        print("WEAK TEST:", problem, file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
