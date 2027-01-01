#!/bin/bash
set -euo pipefail
app="$HOME/Library/Input Methods/LIME.app"
if [[ ! -d "$app" ]]; then echo "找不到 LIME.app。"; exit 0; fi
if [[ -L "$app" || "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != org.limeime.inputmethod.LIME ]]; then
    echo "無法確認輸入法，未移除。"
    exit 1
fi
echo "請先切換到其他輸入法，並在「系統設定」的「鍵盤」中移除 LIME。"
trash="$HOME/.Trash/LIME-$(date +%Y%m%d-%H%M%S).app"
mv -n "$app" "$trash"
[[ ! -e "$app" ]]
echo "LIME 已移至垃圾桶。保留 ~/Library/Application Support/LIME/lime.db。"
