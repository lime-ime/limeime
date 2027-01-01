# LIME 7 for macOS: the iPad settings app on the Mac (#443)

## Shape

One window, `LIME 設定`, with the four tabs of the iPad: 設定, 輸入法, 喜好設定, 資料庫.

- 設定 is the guided setup. It opens when LIME is opened and is not yet an input source, and when no table is installed (then on 輸入法, to download).
- The input menu keeps 設定… (opens 喜好設定) and 輸入法與資料庫… (opens 輸入法).
- All pages use the one engine (lime-core), the one database format and the one `lime.db`. A change of rows is made on a clone that takes the place of `lime.db` (`changeDatabase`). Lists are read from a clone. No table is preloaded.
- Options, defaults and typing behaviour are those of DIME 2, per input method (see LIME_MACOS.md). This work changes no option and no candidate order.

## Reuse

The iPad views are not shared. They are bound to UIKit, to the iPad controllers and to the keyboard handshake (full access, relay). The Mac shares the data layer and the catalog (`IMCatalog`, `LimeDB`) and uses the iPad wording. No iOS source changes.

## Map

| iPad | Mac |
|---|---|
| Setup: keyboard enabled | Done: LIME added as an input source (Text Input Sources). |
| Setup: open iOS Settings | Done: opens 系統設定 → 鍵盤; the steps name 文字輸入方式 → 編輯. |
| Setup: LIME is the current keyboard | Done: status and 切換到 LIME. |
| Setup: install an input method | Done: status and a button to 輸入法. |
| Setup: full access banner | Phone-only. macOS has no such switch for an input method. |
| Setup: version, 版權說明, 使用手冊, 原始碼 | Done. License and credit text is on 版權說明 only. |
| Setup: rating card | Phone-only (App Store). |
| 輸入法: list, 啟用, 下載, 更新, 移除, learned-record switches | Done (MethodsPage). |
| 輸入法: import a file into a table (.cin, .lime, .txt, .limedb, .zip) | Done (匯入檔案…). |
| 輸入法: 名稱, 版本 | Done (字根資料表 page). The menu keeps the method names of the Mac. |
| 輸入法: 結束鍵 | Missing. The Mac typing code does not read `limeendkey`. |
| 輸入法: 瀏覽 / 編輯資料表 (search, add, edit, delete) | Done. |
| 輸入法: 匯出 .lime, .limedb | Done. |
| 關聯字庫: browse, add, edit, delete, clear, import, export | Done. |
| 輸入法: 鍵盤佈局 (software keyboard) | Phone-only. |
| 輸入法: 注音鍵盤類型 | 標準 and 倚天 are 鍵盤對應選擇. 倚天 26 鍵 and 許氏 are missing. |
| 輸入法: 字根對應設定 (自建), 行列10 自動上屏 | Missing with 自建 and 行列10. |
| 輸入法: 自建 and the other catalog tables | Missing. The Mac types 注音, 行列, 倉頡 and 大易 only. |
| 喜好設定: 智慧組詞, 簡繁, 聯想字詞, Emoji, 字根反查 | Done as the DIME 2 rows (智慧選字, 輸出字元, 提示聯想字詞, 候選字包含表情符號, 反查輸入字根). 簡轉繁 is not in DIME 2. |
| 喜好設定: 自動中文標點模式, 建議字顯示數量, Emoji 位置 | Missing. DIME 2 has no such setting. |
| 喜好設定: 記憶中英模式 | DIME 2 has 預設輸入模式 instead. |
| 喜好設定: 自建關聯字, 自動學習新詞 | Always on. |
| 喜好設定: 啟動選取排序 | Not applicable: desktop candidate order never moves. |
| 資料庫: backup, restore, default database | Done (DatabasePage). |

## Phone-only options (for the owner)

鍵盤樣式, 鍵盤大小, 字型大小 (the Mac has 字型設定), 數字列英文鍵盤, 顯示方向鍵, 分離鍵盤, 直向鍵盤模式, 橫向分離鍵盤, 數字鍵盤位置, 打字震動, 震動強度, 打字音效, 打字音量, 啟用英文字典, 首字自動大寫, 鍵盤佈局, full access, rating card.

## Off, hidden or limited

Compared with the previous Mac build: none. Two windows are now one window with tabs.

Compared with DIME 2 and the iPad (none of these is new with this work):

- Only 注音, 行列, 倉頡 and 大易. No 自建, 行列10 or other catalog tables.
- 結束鍵 cannot be edited. A changed 名稱 is stored but the input menu keeps the Mac method names.
- No 倚天 26 鍵 or 許氏 注音 layouts. No 簡轉繁.
- Desktop candidate order never moves.

## Not yet checked on a running system

Input source status and selection, the link to 系統設定, opening LIME.app to reach 設定, the file panels and the sheet buttons.
