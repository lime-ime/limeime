#!/bin/bash
# The resources of LIME.app for the Mac: the menu icon, lime.db and the license page.
# Used by build_macos.sh and by the Xcode project.
#   macos_resources.sh RESOURCES_FOLDER CACHE_FOLDER
# lime.db is the one of LIME 7 on a phone: LIME7_MODEL, or LimeIME-iOS/Model, which scripts/phone_database.py makes.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
res=$1 cache=$2
package=$root/LimeIME-macOS
base=https://raw.githubusercontent.com/jrywu/DIME/ac132bd5afd28456f9f714700b34029200f5767f/installer
model=${LIME7_MODEL:-$root/LimeIME-iOS/Model}
if [[ -z "${LIME7_MODEL:-}" && ! -f "$model/lime.db" ]]; then /usr/bin/python3 "$root/scripts/phone_database.py"; fi
/usr/bin/python3 "$root/scripts/phone_database.py" --check "$model/lime.db"
mkdir -p "$res" "$cache"
work=$(mktemp -d "$cache/resources.XXXXXX")
trap 'rm -rf "$work"' EXIT

fetch() {
    local name=$1 digest=$2 file=$cache/$1
    if [[ ! -f "$file" || "$(shasum -a 256 "$file" | cut -d' ' -f1)" != "$digest" ]]; then
        curl --retry 3 --fail --location --silent --show-error "$base/$name" -o "$work/$name"
        printf '%s  %s\n' "$digest" "$work/$name" | shasum -a 256 -c -
        mv "$work/$name" "$file"
    fi
}
cp "$package/InputMenu16.tiff" "$res/"
cp "$model/lime.db" "$res/lime.db"
# The database has no emoji rows: as the phones, the Mac reads the emoji data of lime-core.
cp "$root/native/lime-core/src/emoji/emoji.bin" "$res/emoji.bin"
fetch Phrase-LICENSE.txt 12ece5cddd6694b8bad75825920880818a7c748e638fedefa2cd4cb2c7633960
fetch Emoji-LICENSE.txt 1f1d97cbf5477f701d53aa08e46e88f7dcaba0070adf0bf7449fb977890eb52e
{
    printf '# 版權說明\n\n## 開發團隊\n\n- Jeremy Wu\n- Julian Chen\n- Art Hung\n\n'
    for notice in "$root/LICENSE.md" "$package/Licenses/GPL-3.0.txt" "$package/Licenses/GRDB-LICENSE.txt" \
        "$package/Licenses/ZIPFoundation-LICENSE.txt" "$root/native/lime-core/LICENSE" "$root/native/lime-core/THIRD_PARTY_NOTICES.md" \
        "$root/native/lime-core/src/merge/related_d9466e7_LICENSE.txt" "$root/Database/TABLES_NOTICE.txt" \
        "$cache/Phrase-LICENSE.txt" "$cache/Emoji-LICENSE.txt"; do
        cat "$notice"
        printf '\n\n'
    done
} > "$res/版權說明.md"
