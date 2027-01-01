#!/bin/bash
# Removes LIME: the copies of this account and of the package, and the rows that would stay in Input Sources.
set -euo pipefail
cd "$(dirname "$0")"
echo "請先切換到其他輸入法。移除安裝套件的版本時，需要管理者密碼。"
bash scripts/remove_orphans.sh --apply --package ||
    { echo "LIME 未完全移除，請查看上面的訊息。"; exit 1; }
echo "已移除 LIME。保留 ~/Library/Application Support/LIME。請重新開機。"
