#!/usr/bin/env python3
"""Builds lime-core for LIME. Gradle, Xcode and GitHub call only this script. It never installs anything.

  build_lime_core.py tools [android|ios]        prints the commands that install the missing tools
  build_lime_core.py android --out DIR [--abi ABI ...] [--sdk DIR]
                                                DIR/<abi>/liblimecore.so
  build_lime_core.py ios --out FILE --platform iphoneos|iphonesimulator --arch ARCH ...
                                                one static library

Tests that need no compiler: python3 scripts/test_build_lime_core.py
"""
import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CORE = ROOT / "native" / "lime-core"
JNI = [ROOT / "LimeStudio" / "app" / "src" / "main" / "cpp" / name for name in ("lime_core_jni.c", "lime_sqlite_jni.c")]
CARGO_TARGET = ROOT / "build" / "lime-core" / "cargo"
CHECK = ROOT / "native" / "lime_core_check.h"
HEADERS = ["lime_emoji.h", "lime_files.h", "lime_ld.h", "lime_learn.h", "lime_next.h", "lime_pairs.h", "lime_phrases.h", "lime_text.h", "lime_version.h"]

RUST = "1.100.1"  # As in the workflow of lime-core.
NDK = "27.3.13750724"  # r27d. The GitHub images for Ubuntu and for Xcode 27 have it.
MIN_SDK = 25  # minSdkVersion of LIME
IOS = "16.0"  # IPHONEOS_DEPLOYMENT_TARGET of LIME

# ABI: (Rust target, compiler of the NDK)
ANDROID = {
    "arm64-v8a": ("aarch64-linux-android", "aarch64-linux-android"),
    "armeabi-v7a": ("armv7-linux-androideabi", "armv7a-linux-androideabi"),
    "x86_64": ("x86_64-linux-android", "x86_64-linux-android"),
    "x86": ("i686-linux-android", "i686-linux-android"),
}
IOS_TARGETS = {
    ("iphoneos", "arm64"): "aarch64-apple-ios",
    ("iphonesimulator", "arm64"): "aarch64-apple-ios-sim",
    ("iphonesimulator", "x86_64"): "x86_64-apple-ios",
}
# Xcode and Gradle set variables such as SDKROOT, which Cargo and the C compiler would use for the wrong system.
KEEP = {"HOME", "PATH", "USER", "LOGNAME", "TMPDIR", "TEMP", "TMP", "LANG", "LC_ALL", "SYSTEMROOT", "USERPROFILE", "APPDATA",
        "LOCALAPPDATA", "PATHEXT", "COMSPEC", "PROGRAMFILES", "PROGRAMFILES(X86)", "RUSTUP_HOME", "CARGO_HOME", "CARGO_NET_OFFLINE",
        "DEVELOPER_DIR", "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy", "SSL_CERT_FILE"}


class Problem(Exception):
    """A message for the developer. No stack trace is necessary."""


def clean_environment(source):
    return {name: value for name, value in source.items() if name in KEEP}


def targets(system):
    return [rust for rust, _ in ANDROID.values()] if system == "android" else list(IOS_TARGETS.values())


def install_commands(system):
    """A person or GitHub runs them."""
    lines = [f"rustup toolchain install {RUST} --profile minimal " + " ".join(f"--target {t}" for t in targets(system))]
    if system == "android":
        lines.append(f'sdkmanager --install "ndk;{NDK}"')
    return lines


def find_rustup(env):
    """Xcode and Android Studio do not have the PATH of the shell."""
    home = Path(env.get("CARGO_HOME") or Path(env.get("HOME") or env.get("USERPROFILE") or "/") / ".cargo")
    places = [home / "bin", Path("/opt/homebrew/opt/rustup/bin"), Path("/usr/local/opt/rustup/bin")]
    return shutil.which("rustup", path=os.pathsep.join([str(place) for place in places] + [env.get("PATH", "")]))


def run(command, env, **options):
    # Gradle and Xcode show the lines in the order in which they arrive.
    sys.stdout.flush()
    return subprocess.run([str(part) for part in command], env=env, check=True, **options)


def output(command, env):
    return run(command, env, stdout=subprocess.PIPE, text=True).stdout


def missing_targets(rustup, wanted, env):
    """Without the pinned version, all are missing."""
    listed = subprocess.run([rustup, "target", "list", "--installed", "--toolchain", RUST], env=env, capture_output=True, text=True)
    return sorted(set(wanted) - set(listed.stdout.split() if listed.returncode == 0 else []))


def cargo(system, wanted, env):
    """The start of a cargo command with the pinned version, after a check of the targets."""
    rustup = find_rustup(env)
    if not rustup:
        raise Problem("rustup is missing. A Rust from another source has no parts for phones. See https://rustup.rs, then run:\n  "
                      + "\n  ".join(install_commands(system)))
    missing = missing_targets(rustup, wanted, env)
    if missing:
        raise Problem(f"Rust {RUST} is not complete ({', '.join(missing)} is missing). Run:\n  {install_commands(system)[0]}")
    # rustup puts its own cargo and rustc first in PATH. Homebrew can have others.
    return [rustup, "run", RUST, "cargo"]


def unshallow(core=CORE, env=None):
    """lime-core takes the third number of its version from the number of its commits. CI and Xcode Cloud clone only the last one."""
    env = clean_environment(os.environ) if env is None else env
    git = ["git", "-C", str(core)]
    # A copy without its own checkout is not touched. There the build of lime-core says what is missing.
    found = subprocess.run([*git, "rev-parse", "--show-prefix", "--is-shallow-repository", "HEAD"], env=env, capture_output=True, text=True)
    lines = found.stdout.split("\n")
    if found.returncode != 0 or lines[:2] != ["", "true"]:
        return
    print("lime-core: the clone is shallow, so its history comes first", flush=True)
    run([*git, "fetch", "--unshallow", "--no-tags", "origin", lines[2]], env)


def headers_name(core):
    """A name for the version and the headers of this lime-core. It is the same on Windows, where git can change the ends of the lines."""
    if not (core / "Cargo.toml").is_file():
        raise Problem("native/lime-core is empty. Run: git submodule update --init native/lime-core")
    version = re.search(r'^version = "([^"]+)"', (core / "Cargo.toml").read_text(encoding="utf-8"), re.MULTILINE).group(1)
    content = hashlib.sha256()
    for name in HEADERS:
        # An older lime-core has fewer headers. It then gets another name, and check_headers tells what to do.
        file = core / "include" / name
        text = file.read_bytes().replace(b"\r\n", b"\n") if file.is_file() else b""
        content.update(f"{name} {len(text)}\n".encode() + text)
    return "lime_core_" + re.sub("[^0-9A-Za-z]", "_", version) + "_" + content.hexdigest()[:12]


def check_headers(core=CORE, check=CHECK):
    """The code of LIME was written for one version of the headers. Another one can have longer structures."""
    name = headers_name(core)
    found = re.findall(r"^#define LIME_CORE_HEADERS (\w+)$", check.read_text(encoding="utf-8"), re.MULTILINE)
    if found != [name]:
        raise Problem(f"native/lime-core is not the version of this LIME. Without a change there: git submodule update native/lime-core. "
                      f"With a new version: compare its headers with the code of LIME, then write into {check.name}:\n"
                      f"  #define LIME_CORE_HEADERS {name}")
    return name


def write_mark(folder, name):
    """The library gets this name, and the code of LIME needs it. So an old library does not link."""
    source = Path(folder) / "lime_core_mark.c"
    source.write_text(f"extern const char {name}[];\nconst char {name}[] = \"{name}\";\n", encoding="utf-8")
    return source


def build_library(start, target, env):
    """Cargo itself finds out if something changed."""
    unshallow(env=env)
    env = dict(env, CARGO_TARGET_DIR=str(CARGO_TARGET))
    run([*start, "rustc", "--manifest-path", CORE / "Cargo.toml", "--locked", "--release", "--features", "backup,continuous",
         "--target", target, "--lib", "--crate-type", "staticlib"], env)
    return CARGO_TARGET / target / "release" / "liblime_core.a"


def replace_if_different(new, old):
    """An equal file keeps its time, so Xcode does not link again."""
    if old.is_file() and old.read_bytes() == new.read_bytes():
        return
    old.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(new, old.with_name(old.name + ".new"))
    os.replace(old.with_name(old.name + ".new"), old)


# Android


def find_ndk(sdk, env):
    folders = [Path(sdk) if sdk else None] + [Path(env[name]) for name in ("ANDROID_HOME", "ANDROID_SDK_ROOT") if env.get(name)]
    for folder in folders:
        if folder and (folder / "ndk" / NDK / "source.properties").is_file():
            return folder / "ndk" / NDK
    raise Problem(f"The Android NDK {NDK} is missing. Run:\n  {install_commands('android')[1]}")


def ndk_tools(ndk):
    host = {"Darwin": "darwin-x86_64", "Linux": "linux-x86_64", "Windows": "windows-x86_64"}[platform.system()]
    return ndk / "toolchains" / "llvm" / "prebuilt" / host / "bin"


def sqlite_headers(start, env):
    """LIME uses the SQLite inside lime-core, so its C code needs the header of exactly that one."""
    found = json.loads(output([*start, "metadata", "--format-version", "1", "--locked", "--manifest-path", CORE / "Cargo.toml",
                               "--features", "backup,continuous", "--filter-platform", ANDROID["arm64-v8a"][0]], env))
    folders = [Path(package["manifest_path"]).parent / "sqlite3" for package in found["packages"] if package["name"] == "libsqlite3-sys"]
    if len(folders) != 1 or not (folders[0] / "sqlite3.h").is_file():
        raise Problem("lime-core has no SQLite of its own for Android, or another build of it. See lime_sqlite_jni.c")
    return folders[0]


def check_names(names):
    """Other names could meet the names of another library in the process, above all those of SQLite."""
    wrong = [name for name in names if not name.startswith("Java_") and name != "JNI_OnLoad"]
    if wrong or not names:
        raise Problem(f"liblimecore.so must export only Java_ names. It exports: {', '.join(wrong[:10]) or 'nothing'}")


def check_pages(headers):
    """Android 15 and later can have pages of 16 KB."""
    sizes = [line.split()[-1] for line in headers.splitlines() if line.split()[:1] == ["LOAD"]]
    if not sizes or any(int(size, 16) < 0x4000 for size in sizes):
        raise Problem(f"liblimecore.so needs pages of 16 KB. It has: {', '.join(sizes) or 'none'}")


def android(options):
    outer = dict(os.environ)
    env = clean_environment(outer)
    tools = ndk_tools(find_ndk(options.sdk, outer))
    end, exe = (".cmd", ".exe") if platform.system() == "Windows" else ("", "")
    abis = options.abi or list(ANDROID)
    mark = check_headers()
    start = cargo("android", [ANDROID[abi][0] for abi in abis], env)
    sqlite = sqlite_headers(start, env)
    out = Path(options.out).resolve()
    for abi in abis:
        target, compiler = ANDROID[abi]
        clang = tools / f"{compiler}{MIN_SDK}-clang{end}"
        name = target.replace("-", "_")
        library = build_library(start, target, dict(env, **{f"CC_{name}": str(clang), f"AR_{name}": str(tools / f"llvm-ar{exe}")}))
        with tempfile.TemporaryDirectory() as folder:
            linked = Path(folder) / "liblimecore.so"
            run([clang, "-shared", "-O2", "-Wall", "-Wextra", "-Werror", "-fPIC", "-fvisibility=hidden", "-I", CORE / "include", "-I", CHECK.parent,
                 "-I", sqlite, *JNI, write_mark(folder, mark), library,
                 "-Wl,--exclude-libs,ALL", "-Wl,-z,max-page-size=16384", "-Wl,--gc-sections", "-Wl,--no-undefined",
                 "-Wl,-soname,liblimecore.so", "-Wl,-s", "-ldl", "-lm", "-llog", "-o", linked], env)
            check_names(output([tools / f"llvm-nm{exe}", "-D", "--defined-only", "--format=just-symbols", linked], env).split())
            check_pages(output([tools / f"llvm-readelf{exe}", "-lW", linked], env))
            replace_if_different(linked, out / abi / "liblimecore.so")
        print(f"lime-core: {abi} {(out / abi / 'liblimecore.so').stat().st_size} bytes")


# iOS


def ios_targets(system, archs):
    unknown = [arch for arch in archs if (system, arch) not in IOS_TARGETS]
    if unknown or not archs:
        raise Problem(f"LIME does not build for {system} {' '.join(unknown)}")
    return [IOS_TARGETS[system, arch] for arch in archs]


def add_mark(library, folder, mark, system, arch, env):
    """A copy of the library with the name of its headers. Equal parts give an equal copy."""
    folder = folder / arch
    folder.mkdir()
    marked = folder / library.name
    target = f"{arch}-apple-ios{IOS}" + ("-simulator" if system == "iphonesimulator" else "")
    tool = ["/usr/bin/xcrun", "--sdk", system]
    run([*tool, "clang", "-target", target, "-c", write_mark(folder, mark), "-o", folder / "lime_core_mark.o"], env)
    run([*tool, "libtool", "-static", "-D", "-no_warning_for_no_symbols", "-o", marked, library, folder / "lime_core_mark.o"], env)
    return marked


def ios(options):
    env = dict(clean_environment(os.environ), IPHONEOS_DEPLOYMENT_TARGET=IOS)
    wanted = ios_targets(options.platform, options.arch)
    mark = check_headers()
    start = cargo("ios", wanted, env)
    # Xcode Cloud does not inherit the post-clone shell's PATH, and a
    # Homebrew rustup install need not put a rustc proxy on the build PATH.
    env["RUSTC"] = output([start[0], "which", "--toolchain", RUST, "rustc"], env).strip()
    out = Path(options.out).resolve()
    with tempfile.TemporaryDirectory() as folder:
        libraries = [add_mark(build_library(start, target, env), Path(folder), mark, options.platform, arch, env)
                     for target, arch in zip(wanted, options.arch)]
        joined = libraries[0]
        if len(libraries) > 1:
            joined = Path(folder) / out.name
            run(["/usr/bin/xcrun", "lipo", "-create", *libraries, "-output", joined], env)
        replace_if_different(joined, out)
    print(f"lime-core: {' '.join(wanted)}")


def tools(options):
    env = dict(os.environ)
    rustup = find_rustup(env)
    if not rustup:
        raise Problem("rustup is missing. See https://rustup.rs")
    for system in [options.system] if options.system else ["android", "ios"]:
        commands = install_commands(system)
        if missing_targets(rustup, targets(system), env):
            print(commands[0])
        if system == "android":
            try:
                find_ndk(None, env)
            except Problem:
                print(commands[1])


def main(arguments=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(required=True)
    command = commands.add_parser("android")
    command.add_argument("--out", required=True)
    command.add_argument("--abi", action="append", choices=ANDROID)
    command.add_argument("--sdk")
    command.set_defaults(work=android)
    command = commands.add_parser("ios")
    command.add_argument("--out", required=True)
    command.add_argument("--platform", required=True)
    command.add_argument("--arch", nargs="+", required=True)
    command.set_defaults(work=ios)
    command = commands.add_parser("tools")
    command.add_argument("system", nargs="?", choices=["android", "ios"])
    command.set_defaults(work=tools)
    options = parser.parse_args(arguments)
    try:
        options.work(options)
    except Problem as problem:
        # Xcode shows a line with "error:" in its list.
        sys.exit(f"error: lime-core: {problem}")
    except subprocess.CalledProcessError as problem:
        sys.exit(f"error: lime-core: {Path(problem.cmd[0]).name} failed with {problem.returncode}")


if __name__ == "__main__":
    main()
