#!/usr/bin/env python3
"""The check for weak tests. Run: python3 scripts/test_check_tests.py"""
import io
import subprocess
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

import check_tests as check


class CheckTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def weak(self, name, text):
        (self.folder / name).write_text(text)
        return check.weak_tests(self.folder)

    def java(self, body, notes="@Test", more=""):
        found, count = self.weak("ATest.java", f"class ATest {{\n {notes}\n public void one() throws Exception {{ {body} }}\n {more} }}")
        self.assertEqual(count, 1)
        return found.get("ATest/one")

    def swift(self, body, more=""):
        found, count = self.weak("ATest.swift", f"final class ATest: XCTestCase {{\n func testOne() throws {{ {body} }}\n {more} }}")
        self.assertEqual(count, 1)
        return found.get("ATest/testOne")

    def test_java_tests_that_can_fail(self):
        for body in ('assertEquals("a", 3, list.size());', "assertTrue(list.size() >= 1);", 'assertTrue("true", ok);',
                     'fail("no");', "verify(mock).call();", "assertFalse(ok);", "assertNotNull(found);",
                     "assertTrue(a == null || b != null);", "assertTrue(list.size() >= 0 && ok);",
                     'try { go(); fail("no error"); } catch (IOException e) { assertNotNull(e); }',
                     'if (bad) throw new AssertionError("bad");', 'char c = \'"\'; assertEquals(c, read());'):
            with self.subTest(body):
                self.assertIsNone(self.java(body))
        self.assertIsNone(self.java("open(null);", "@Test(expected = IOException.class)"))

    def test_java_tests_that_cannot_fail(self):
        for body in ("assertTrue(true);", 'assertTrue("done, really", true);', "assertFalse(false);", "assertEquals(1, 1);",
                     "assertTrue(list.size() >= 0);", "assertTrue(list == null || list.size() >= 0);",
                     "assertTrue(on || !on);", "assertTrue(a == b || a != b);", "assertTrue(result >= -1);",
                     "try { go(); } catch (Exception e) { assertNotNull(e); }"):
            with self.subTest(body):
                self.assertEqual(self.java(body), "only always true")
        for body in ("go();", "// assertEquals(1, go());", 'log("assertEquals(1, go())");'):
            with self.subTest(body):
                self.assertEqual(self.java(body), "no assertion")
        self.assertEqual(self.java("assertEquals(1, go());", "@Ignore @Test"), "never runs")
        self.assertEqual(self.java("assertEquals(1, go());", '@Test @Ignore("later")'), "never runs")

    def test_an_ignored_exception_must_not_end_with_a_true_assertion(self):
        body = 'try { assertEquals(1, go()); } catch (Exception e) { assertTrue("may fail here", true); }'
        self.assertEqual(self.java(body), "also always true")

    def test_a_swift_catch_block_must_not_end_with_a_true_assertion(self):
        self.assertEqual(self.swift("do { XCTAssertEqual(1, try go()) } catch { XCTAssertNotNil(error) }"), "also always true")

    def test_an_exception_must_not_hide_the_checks(self):
        for body in ("try { assertEquals(1, go()); } catch (Exception e) { log(e); }",
                     "try { assertEquals(1, go()); } catch (IOException e) { throw e; } catch (Exception e) { }",
                     "try (Db db = open()) { assertEquals(1, go()); } catch (Exception e) { } finally { close(); }"):
            with self.subTest(body):
                self.assertEqual(self.java(body), "an exception hides its checks")
        for body in ("try { assertEquals(1, go()); } catch (Exception e) { fail(); }",
                     "try { assertEquals(1, go()); } catch (Exception e) { throw new RuntimeException(e); }",
                     "try { assertEquals(1, go()); } finally { close(); }",
                     "try { go(); fail(); } catch (IOException e) { }",
                     "try { assertEquals(1, go()); } catch (Exception e) { error = e; } assertNull(error);"):
            with self.subTest(body):
                self.assertIsNone(self.java(body))
        self.assertEqual(self.java("try { check(); } catch (Exception e) { }", more="void check() { fail(); }"),
                         "an exception hides its checks")

    def test_a_swift_exception_must_not_hide_the_checks(self):
        self.assertEqual(self.swift("do { XCTAssertEqual(1, try go()) } catch { print(error) }"), "an exception hides its checks")
        self.assertIsNone(self.swift('do { XCTAssertEqual(1, try go()) } catch { XCTFail("no") }'))

    def test_a_test_must_not_return_before_its_first_check(self):
        for body in ("if (list == null) return; assertEquals(1, go());", "if (a) { if (b) { log(); return; } } assertEquals(1, go());"):
            with self.subTest(body):
                self.assertEqual(self.java(body), "can return before its first check")
        for body in ("assertNotNull(list); if (list.isEmpty()) return; assertEquals(1, go());",
                     "if (list == null) { fail(); return; } assertEquals(1, go());",
                     "run(() -> { if (a) { return; } b(); }); assertEquals(1, go());",
                     "run(new Runnable() { public void run() { return; } }); assertEquals(1, go());"):
            with self.subTest(body):
                self.assertIsNone(self.java(body))

    def test_a_swift_test_must_not_return_before_its_first_check(self):
        for body in ("guard let a = b else { return }\n XCTAssertEqual(a, 1)", "if a {\n return\n }\n XCTAssertEqual(a, 1)"):
            with self.subTest(body):
                self.assertEqual(self.swift(body), "can return before its first check")
        for body in ("run {\n return\n }\n XCTAssertEqual(a, 1)", "guard ok else { throw XCTSkip() }\n XCTAssertEqual(a, 1)",
                     "guard #available(iOS 26, *) else { return }\n XCTAssertEqual(a, 1)"):
            with self.subTest(body):
                self.assertIsNone(self.swift(body))

    def test_helpers_count_only_with_a_real_assertion(self):
        self.assertIsNone(self.java("check(1);", more="void check(int a) { assertEquals(1, a); }"))
        self.assertIsNone(self.java("first();", more="void first() { second(); } void second() { fail(); }"))
        self.assertEqual(self.java("check(1);", more="void check(int a) { assertTrue(true); }"), "no assertion")
        self.assertEqual(self.java("server.check(1);", more="void check(int a) { assertEquals(1, a); }"), "no assertion")
        self.assertEqual(self.java("a();", more="void a() { b(); } void b() { a(); }"), "no assertion")
        (self.folder / "Base.java").write_text("class Base { static void same(int a) { assertEquals(1, a); } }")
        self.assertIsNone(self.java("Base.same(2);"))

    def test_swift_tests(self):
        for body in ("XCTAssertEqual(a, 1)", "XCTAssertGreaterThanOrEqual(list.count, 1)", "_ = try XCTUnwrap(found)",
                     "XCTAssertThrowsError(try go())", 'XCTAssertEqual("\\(text("a"))", "b")',
                     "wait(for: [done], timeout: 1)", 'XCTAssertTrue(ok, "true")', "guard ok else { throw XCTSkip() }; XCTAssertTrue(a)"):
            with self.subTest(body):
                self.assertIsNone(self.swift(body))
        for body in ("XCTAssertTrue(true)", 'XCTAssertTrue(true, "ok")', "XCTAssertTrue(found != nil || true)",
                     "XCTAssertGreaterThanOrEqual(list.count, 0)", "XCTAssertGreaterThanOrEqual(result, -1)"):
            with self.subTest(body):
                self.assertEqual(self.swift(body), "only always true")
        for body in ("go()", "/* a /* b */ XCTAssertTrue(a) */", 'print("""\n XCTAssertTrue(a) \n""")', 'print(#"XCTFail()"#)'):
            with self.subTest(body):
                self.assertEqual(self.swift(body), "no assertion")
        self.assertEqual(self.swift('throw XCTSkip("later")'), "never runs")
        self.assertIsNone(self.swift("check()", "private func check(_ a: Int = 1) { XCTAssertEqual(a, 2) }"))

    def test_the_list_can_only_become_shorter(self):
        one, two = ("android", "A/one"), ("android", "A/two")
        self.assertEqual(check.problems({one: "x"}, {one}, {one, two}), [])
        self.assertEqual(check.problems({one: "x"}, {one}), [])
        for weak, known, base, word in (({one: "x", two: "x"}, {one}, None, "cannot fail"),
                                        ({one: "x"}, {one, two}, None, "Remove its line"),
                                        ({one: "x", two: "x"}, {one, two}, {one}, "was added")):
            with self.subTest(word):
                found = check.problems(weak, known, base)
                self.assertEqual(len(found), 1)
                self.assertIn(word, found[0])

    def test_the_command_compares_with_the_base_and_shortens(self):
        def git(*words):
            subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", *words], cwd=self.folder, check=True,
                           stdout=subprocess.DEVNULL)

        def run(*words):
            with mock.patch.multiple(check, ROOT=self.folder, KNOWN=known, FOLDERS={"android": "tests"}), \
                    mock.patch("sys.argv", ["check_tests.py", *words]), redirect_stdout(io.StringIO()), \
                    redirect_stderr(io.StringIO()):
                return check.main()

        def tests(*names):
            (self.folder / "tests/A.java").write_text(
                "class A { @Test public void good() { fail(); } "
                + " ".join(f"@Test public void {name}() {{ }}" for name in names) + " }")

        (self.folder / "tests").mkdir()
        known = self.folder / "known.txt"
        git("init", "-q")
        git("commit", "-q", "--allow-empty", "-m", "before the check")
        tests("one", "two")
        known.write_text("# note\nandroid A/one  note\nandroid A/two\n")
        self.assertEqual(run("--base", "HEAD"), 0)  # The list is new.
        git("add", ".")
        git("commit", "-q", "-m", "list")
        tests("one", "two", "three")
        self.assertEqual(run("--base", "HEAD"), 1)
        known.write_text(known.read_text() + "android A/three\n")
        self.assertEqual(run(), 0)
        self.assertEqual(run("--base", "HEAD"), 1)
        tests("one")
        self.assertEqual(run("--base", "HEAD"), 1)
        self.assertEqual(run("--base", "HEAD", "--shorten"), 0)
        self.assertEqual(known.read_text(), "# note\nandroid A/one  note\n")


if __name__ == "__main__":
    unittest.main()
