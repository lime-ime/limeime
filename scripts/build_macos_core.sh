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
cd "$core"
libs=()
for arch in aarch64 x86_64; do
    target=$arch-apple-darwin
    cargo build --locked --release --lib --features backup,continuous --target "$target" --target-dir "$out/cargo"
    libs+=("$out/cargo/$target/release/liblime_core.a")
done
xcrun lipo -create "${libs[@]}" -output "$out/liblime_core.a"
xcrun lipo -archs "$out/liblime_core.a"
