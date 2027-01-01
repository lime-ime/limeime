# LIME 7 for macOS: the iPad settings app on the Mac (#443)

## Shape

One window, `LIME 設定`, with the four tabs of the iPad: 設定, 輸入法, 喜好設定, 資料庫. The Mac shows the SwiftUI views of the iPad app, compiled from the same source files.

- 設定 opens when LIME is opened and is not yet an input source, and when no table is installed (then on 輸入法).
- The input menu keeps 設定… (喜好設定) and 輸入法與資料庫… (輸入法).
- One engine (lime-core), one database format, one `lime.db`. A change of rows is made on a clone that takes the place of `lime.db` (`changeDatabase`). Lists are read from a clone.
- Options, defaults and typing behaviour are those of DIME 2, per input method (see LIME_MACOS.md).

## Reuse

- The Mac links to the files of `LimeIME-iOS/LimeSettings` (as it does for `LimeIME-iOS/Shared`) and builds them in the `LimeIME` library. Phone-only code is behind `#if os(iOS)`; the iPhone and iPad build is not changed.
- The controllers of the iPad write `lime.db` directly. The Mac has its own controllers with the same names, which write through `changeDatabase`.

## Screens

| Screen (iPad) | Reused | Differs on the Mac, and why |
|---|---|---|
| 設定 | Logo, title, status cards, buttons, link chips, installed-method status. | Steps are those of macOS (add the input source, choose LIME): there is no keyboard extension and no full access. No rating card (App Store). License rows and © line are not shown: license, credit and copyright text is on 版權說明 only, which opens in a LIME window. |
| 輸入法 list | Title, sections, badges, switches, 關聯字庫 row, ＋ button. | None. |
| 下載 / 匯入輸入法 | Search, family groups, rows, import buttons. | Every family of the iPad, 自建 included. Files are chosen in an open panel. |
| Method detail | 輸入法資訊, 字根資料表, 行列10 自動上屏, 自建 字根對應, 移除輸入法, export button; 結束鍵 for the tables that DIME does not have. | No 鍵盤佈局 or 注音鍵盤類型 (no software keyboard; DIME's 鍵盤對應選擇 takes that place). No 結束鍵 for 注音, 倉頡, 大易 and 行列, which end a code as DIME does. The DIME options of the method are added. Export asks with a save panel. |
| Records, 關聯字, add and edit | Whole views. | Always editable: no keyboard handshake. Pencil and trash actions come from the context menu and a click. |
| 喜好設定 | Title and page layout. | The rows are the DIME 2 options of the Mac (per method). The iPad rows set the software keyboard. |
| 資料庫 | Title, three actions, notes, warning. | Save and open panels. The backup is not encrypted and a safety backup is kept; both are said on the page. |

## Methods and tables

LIME is one input source on the Mac, so each method and table of the iPad can be installed, switched on and off, removed, and chosen in LIME's input menu. There is no limit of slots. The iPad has no reordering, and neither has the Mac: the order is that of `IMCatalog`.

- 注音, 倉頡, 大易 and 行列 type as DIME 2 does.
- The other tables type as LIME does: the code keys, key names, selection keys and end keys (`limeendkey`) of the table. Without `imkeys`, the digits and symbols of the codes are code keys; 自建 also has its two 字根對應 switches. 行列10 has 自動上屏.
- Their learned keys start with `#<table>/` (自建: `#g/`), as lime-core has them, in the one `lime.db`.
- A table that DIME does not have is in the DIME settings manifest of a backup once the user has set something for it.

## Off, hidden or limited

Compared with the previous Mac build: none.

Compared with DIME 2: the four methods are unchanged. 自建 has no 組字區最大長度 (a code takes 30 keys) and no 字集查詢範圍.

Compared with the iPad:

- Software keyboard settings are not on the Mac: 鍵盤佈局, 注音鍵盤類型, and the 喜好設定 groups 鍵盤外觀 and 鍵盤回饋.
- The 喜好設定 rows of the iPad for the emoji position, the number of suggestions, the English keyboard and 除錯 are not on the Mac. 喜好設定 shows the DIME 2 options.
- No rating card, no full access notice. License and © text only on 版權說明.
- No import of a file that another app opens with LIME. Use the import buttons.
- The added tables have no 字集查詢範圍 and no 組字區最大長度 (5 codes for the 倉頡 family, 30 for the others).
