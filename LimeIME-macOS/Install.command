#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
parent="$HOME/Library/Input Methods"
app="$parent/LIME.app"
mkdir -p "$parent"
codesign --verify --strict --all-architectures LIME.app
if [[ -e "$app" || -L "$app" ]]; then
    echo "已存在 LIME.app。請先切換到其他輸入法並執行 Remove.command。"
    exit 1
fi
ditto LIME.app "$app"
echo "已安裝 LIME。請在「系統設定」→「鍵盤」→「輸入方式」→「編輯」按 ＋，加入 LIME。若未顯示，請登出再登入。"
