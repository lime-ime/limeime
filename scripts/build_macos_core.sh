#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
out=$root/build/macos
core=$root/native/lime-core
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET=13.0
if [[ ! -f "$core/Cargo.lock" ]]; then
    git submodule update --init native/lime-core
fi
mkdir -p "$out"
python3 -I -c 'import sys; sys.dont_write_bytecode = True; sys.path.insert(0, sys.argv[1]); import build_lime_core as b; b.unshallow()' "$root/scripts"
cd "$core"
libs=()
for arch in aarch64 x86_64; do
    target=$arch-apple-darwin
    cargo build --locked --release --lib --features backup,continuous --target "$target" --target-dir "$out/cargo"
    # LimeCoreC needs the name of the headers in the library (scripts/build_lime_core.py). An old library does not link.
    python3 -I -c 'import sys; sys.dont_write_bytecode = True; sys.path.insert(0, sys.argv[1]); import build_lime_core as b; b.write_mark(sys.argv[2], b.check_headers())' "$root/scripts" "$out"
    xcrun clang -target "${arch/aarch64/arm64}-apple-macos$MACOSX_DEPLOYMENT_TARGET" -c "$out/lime_core_mark.c" -o "$out/lime_core_mark_$arch.o"
    xcrun libtool -static -D -no_warning_for_no_symbols -o "$out/liblime_core_$arch.a" "$out/cargo/$target/release/liblime_core.a" "$out/lime_core_mark_$arch.o"
    libs+=("$out/liblime_core_$arch.a")
done
xcrun lipo -create "${libs[@]}" -output "$out/liblime_core.a"
xcrun lipo -archs "$out/liblime_core.a"
