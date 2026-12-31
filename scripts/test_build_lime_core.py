#!/usr/bin/env python3
"""Tests build_lime_core.py without a compiler. Run: python3 scripts/test_build_lime_core.py"""
import os
import re
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import build_lime_core as build


class BuildTest(unittest.TestCase):
    def text(self, path):
        return (build.ROOT / path).read_text(encoding="utf-8")

    def test_versions_are_those_of_lime(self):
        gradle = self.text("LimeStudio/app/build.gradle")
        self.assertIn(f"minSdkVersion {build.MIN_SDK}\n", gradle)
        project = self.text("LimeIME-iOS/LimeIME.xcodeproj/project.pbxproj")
        self.assertEqual(set(re.findall(r"IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);", project)), {build.IOS})

    def test_environment_has_nothing_of_xcode(self):
        found = build.clean_environment({"HOME": "/h", "PATH": "/p", "SDKROOT": "/iPhoneOS.sdk", "LD": "x", "RUSTFLAGS": "x", "CC": "x"})
        self.assertEqual(found, {"HOME": "/h", "PATH": "/p"})

    def test_targets(self):
        self.assertEqual(build.ios_targets("iphonesimulator", ["arm64", "x86_64"]), ["aarch64-apple-ios-sim", "x86_64-apple-ios"])
        self.assertEqual(build.ios_targets("iphoneos", ["arm64"]), ["aarch64-apple-ios"])
        for system, archs in [("iphoneos", ["x86_64"]), ("macosx", ["arm64"]), ("iphoneos", [])]:
            with self.assertRaises(build.Problem):
                build.ios_targets(system, archs)

    def test_missing_tools_name_the_command(self):
        with mock.patch.object(build, "find_rustup", return_value=None), self.assertRaises(build.Problem) as problem:
            build.cargo("ios", ["aarch64-apple-ios"], {})
        self.assertIn(f"rustup toolchain install {build.RUST}", str(problem.exception))
        with tempfile.TemporaryDirectory() as folder, self.assertRaises(build.Problem) as problem:
            build.find_ndk(folder, {})
        self.assertIn(build.NDK, str(problem.exception))

    def test_ndk_of_the_given_sdk_comes_first(self):
        with tempfile.TemporaryDirectory() as folder:
            for name in ("one", "two"):
                ndk = Path(folder) / name / "ndk" / build.NDK
                ndk.mkdir(parents=True)
                (ndk / "source.properties").touch()
            found = build.find_ndk(os.path.join(folder, "two"), {"ANDROID_HOME": os.path.join(folder, "one")})
            self.assertEqual(found.parent.parent.name, "two")

    def test_checks_of_the_android_library(self):
        build.check_names(["Java_org_limeime_core_LimeCore_run", "JNI_OnLoad"])
        for names in ([], ["Java_a", "sqlite3_open"]):
            with self.assertRaises(build.Problem):
                build.check_names(names)
        good = "  LOAD 0x000000 0x0 0x0 0x1000 0x1000 R 0x4000\n  LOAD 0x001000 0x1000 0x1000 0x10 0x10 R E 0x4000\n"
        build.check_pages(good + "  DYNAMIC 0x0 0x0 0x0 0x0 0x0 RW 0x8\n")
        for headers in ("", good.replace("R E 0x4000", "R E 0x1000")):
            with self.assertRaises(build.Problem):
                build.check_pages(headers)

    def core(self, folder, version="0.5.0", ends="\n"):
        (folder / "include").mkdir(parents=True)
        (folder / "Cargo.toml").write_bytes(f'[package]{ends}name = "lime-core"{ends}version = "{version}"{ends}'.encode())
        for name in build.HEADERS:
            (folder / "include" / name).write_bytes(f"/* {name} */{ends}".encode())
        return folder

    def test_another_lime_core_stops_the_build(self):
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            core = self.core(folder / "core")
            name = build.headers_name(core)
            self.assertRegex(name, r"^lime_core_0_5_0_[0-9a-f]{12}$")
            self.assertEqual(build.headers_name(self.core(folder / "windows", ends="\r\n")), name)
            check = folder / "check.h"
            check.write_text(f"#define LIME_CORE_HEADERS {name}\n")
            self.assertEqual(build.check_headers(core, check), name)
            older = self.core(folder / "older")
            (older / "include/lime_emoji.h").unlink()
            for other in (self.core(folder / "newer", "0.6.0"), older, core):
                if other is core:
                    with (core / "include/lime_ld.h").open("a") as header:
                        header.write("int32_t more;\n")
                with self.assertRaises(build.Problem) as problem:
                    build.check_headers(other, check)
                self.assertIn(build.headers_name(other), str(problem.exception))

    def test_the_mark_covers_the_headers_of_lime(self):
        """A header that LIME includes and HEADERS does not list can change and the build goes on."""
        included = set(re.findall(r'^#include "(lime_\w+\.h)"', self.text("LimeStudio/app/src/main/cpp/lime_core_jni.c"), re.MULTILINE))
        self.assertEqual(included - {"lime_core_check.h"} - set(build.HEADERS), set())

    def test_lime_was_written_for_this_lime_core(self):
        if not (build.CORE / "Cargo.toml").exists():
            self.skipTest("the submodule is not there")
        build.check_headers()

    def test_equal_file_keeps_its_time(self):
        with tempfile.TemporaryDirectory() as folder:
            new, old = Path(folder) / "new", Path(folder) / "a" / "old"
            new.write_bytes(b"1")
            build.replace_if_different(new, old)
            os.utime(old, (1, 1))
            build.replace_if_different(new, old)
            self.assertEqual(old.stat().st_mtime, 1)
            new.write_bytes(b"2")
            build.replace_if_different(new, old)
            self.assertEqual(old.read_bytes(), b"2")
            self.assertEqual(os.listdir(old.parent), ["old"])


    def test_the_app_has_the_licence_of_the_related_words(self):
        """The text names the sources. A new pin can bring a new one."""
        source = build.ROOT / "native/lime-core/src/merge/related_d9466e7_LICENSE.txt"
        if not source.exists():
            self.skipTest("the submodule is not there")
        copy = build.ROOT / "LimeStudio/app/src/main/res/raw/related_words_license.txt"
        self.assertEqual(copy.read_text(encoding="utf-8").splitlines(), source.read_text(encoding="utf-8-sig").splitlines())

    def test_the_apps_show_the_licences_of_lime_core(self):
        """Both apps have the complete text, with OpenCC and the emoji. A new pin can change it."""
        if not (build.CORE / "LICENSE").exists():
            self.skipTest("the submodule is not there")
        parts = [(build.CORE / name).read_text(encoding="utf-8-sig").rstrip() for name in ("LICENSE", "THIRD_PARTY_NOTICES.md")]
        self.assertEqual(self.text("LimeStudio/app/src/main/res/raw/lime_core_license.txt"), "\n\n\n".join(parts) + "\n")
        self.assertIn("## OpenCC", parts[1])
        self.assertIn("R.raw.lime_core_license", self.text("LimeStudio/app/src/main/java/org/limeime/ui/view/SetupFragment.java"))
        self.assertIn('"lime_core_license"', self.text("LimeIME-iOS/LimeSettings/Views/SetupTabView.swift"))
        self.assertEqual(self.text("LimeIME-iOS/LimeIME.xcodeproj/project.pbxproj").count("lime_core_license.txt in Resources */"), 2)


if __name__ == "__main__":
    unittest.main()
