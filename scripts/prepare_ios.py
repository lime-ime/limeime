#!/usr/bin/env python3
"""Prepare a new clone for the scheme "LIME 7 Test". It installs no program. It says what is missing, and how to get it.

  python3 scripts/prepare_ios.py
"""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import build_lime_core  # noqa: E402
import phone_database  # noqa: E402


def output(*command):
    try:
        return subprocess.run(command, capture_output=True, text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def main() -> None:
    problems = []
    xcode = output("/usr/bin/xcodebuild", "-version").splitlines()
    if not xcode:
        problems.append("Xcode is missing or not selected. Install it, start it once, then run: sudo xcode-select -s /Applications/Xcode.app")
    else:
        print(f"{xcode[0]} (tested with Xcode 27.2)")
        if "iphoneos" not in output("/usr/bin/xcodebuild", "-showsdks"):
            problems.append("The iOS platform is missing. Run: xcodebuild -downloadPlatform iOS")

    if not (build_lime_core.CORE / "Cargo.toml").is_file():
        subprocess.run(["/usr/bin/git", "-C", str(ROOT), "submodule", "update", "--init", "native/lime-core"], check=True)
    build_lime_core.check_headers()
    print("native/lime-core: the right version")

    try:
        build_lime_core.cargo("ios", build_lime_core.targets("ios"), build_lime_core.clean_environment(build_lime_core.os.environ))
        print(f"Rust {build_lime_core.RUST} with the parts for iOS")
    except build_lime_core.Problem as problem:
        problems.append(str(problem))

    try:
        phone_database.check(phone_database.MODEL / "lime.db")
    except phone_database.Problem:
        phone_database.main([])
    print("LimeIME-iOS/Model: complete")

    if problems:
        sys.exit("\nStill missing:\n- " + "\n- ".join(problems))
    print('\nReady. Open LimeIME-iOS/LimeIME.xcodeproj and choose the scheme "LIME 7 Test".')


if __name__ == "__main__":
    try:
        main()
    except (build_lime_core.Problem, phone_database.Problem) as problem:
        sys.exit(f"error: {problem}")
    except subprocess.CalledProcessError as problem:
        sys.exit(f"error: {Path(str(problem.cmd[0])).name} failed")
