# LIME 7 for macOS

LIME runs as one input source on macOS 13 or later, on Apple silicon and Intel.

## Build

Use Xcode command-line tools and Rust 1.100.1 with both macOS targets.

```sh
git submodule update --init native/lime-core
rustup toolchain install 1.100.1 --profile minimal --target aarch64-apple-darwin,x86_64-apple-darwin
```

```sh
RUSTUP_TOOLCHAIN=1.100.1 scripts/build_macos.sh
```

The script packages the `lime.db` of LIME 7 on a phone, which `scripts/phone_database.py` makes in `LimeIME-iOS/Model` (or give the folder in `LIME7_MODEL`). It has the language model and no input table. It creates an ad hoc signed `build/macos/LIME.app` and `build/macos/LIME.zip`.

## Use

Install with the package, or unpack the ZIP and run `Install.command` on the test Mac. At the end of a first installation with the package, LIME.app opens its 設定 page as a setup guide, before LIME is an input source. The guide has three numbered steps, each marked when it is done:

1. Add **LIME** in System Settings → Keyboard → Text Input → Edit. 前往設定 opens the Keyboard pane. If LIME is not listed, sign out and sign in again.
2. Select LIME. 選用萊姆輸入法 does it.
3. Download or import a method or table of the iPad in 輸入法. A new installation has no input table.

An update of an added LIME opens no window. Opening LIME.app later opens the same page. With more than one method, select one from the input menu or cycle with Control–Shift–Space. With the macOS Caps Lock input-source setting enabled, macOS switches between LIME and the last Latin input source.

Type a code and press Space or Return to convert it. 注音 tones also convert on entry. Use candidate numbers, arrows, or the mouse to select, and Escape to cancel. In an open 注音 list of more than one page, Space turns to the next page; in a list of one page it picks. 行列 shows candidates while typing and accepts `w` or `hg` followed by a digit for symbols. In 大易, the keys `` ` `` `'` `[` `]` `-` and `\` type 巷號路街鄉鎮, or ：，。？、； with 地址鍵輸入符號.

Open 設定 from the input menu or with Control–Backslash. 輸入法與資料庫… in the same menu opens the tables and the backup (below). Choose 手動選字 (the default), 聯想預選, or 智慧選字. 聯想預選 highlights the first-page candidate that comes first among the next words after the preceding text, and preserves the table order. In 智慧選字, move with the arrow keys, use Down to correct a word, and press Return to commit.

Each input method has its own values for 重碼選字方式, 橫向排列候選字, 輸出字元 and 以 Shift 鍵切換中／英, as in DIME 2. A method without its own value uses the one that all methods shared before, so an update changes nothing.

These options also belong to one input method, with the labels and defaults of DIME 2:

| Option | Default | Effect |
|---|---|---|
| 智慧選字保留長度 | 16 字 for 注音, 8 字 for the others | Shown with 智慧選字. The number of characters that stay open for correction. |
| 提示聯想字詞 | On | Shown without 智慧選字. Offers next words after a pick. When it is off, only 聯想預選 still learns them. |
| 以方向鍵換頁 | On | An arrow key across the candidate list turns the page. |
| 以空白鍵換頁 | On for 注音, off for the others | Space turns the page if there is another one, also in the 智慧選字 correction list. Otherwise it takes the highlighted word. |
| 組字區最大長度 | 5 for 倉頡, 4 for 大易 | For 倉頡 and 大易, 1 to 20 codes. A further key is rejected. A 大易 code that starts with `=` has no limit. 行列 takes 5 codes. |
| 打字時同步組字 | On for 行列40, off for the others | Lists the words of the codes that start with the typed one. The selection keys choose a word, and Space or Return takes the highlighted word; with 以空白鍵換頁, Space turns the page first. In 注音 the digits stay 注音 keys, and the arrows, Space and Return choose. Not shown with 智慧選字, or for 行列30, which always lists the short codes while typing and converts the typed code with Space or Return. |
| 錯誤組字時清除字根 | On | Clears the code after a code without a word, after a key past the length limit, and after an empty place of the 行列 簡碼 list. A 注音 code is never cleared. |
| 注音標點符號 | On | For 注音. Shift with a symbol key types Chinese punctuation, and the backquote key opens the symbol list, both only with Caps Lock off. When it is off, the application gets these keys. |
| 鍵盤對應選擇 | 標準鍵盤 | For 注音. 標準鍵盤 or 倚天鍵盤. |
| 打滿四碼自動上字 | Off | For 行列30 Big5 and 行列40 Big5. The fourth code without a wildcard converts at once, and one Space directly after such a word does nothing. The symbol codes of 行列40, which start with `h` or `8`, are not affected. See 字集查詢範圍 of 行列. |
| 僅接受輸入特別碼 | Off | For 行列30, not shown with 行列40. A word that has a 特別碼 is not sent unless the 特別碼 was typed: LIME beeps, clears the code and shows the 特別碼. This also applies to the next words. With 智慧選字, a converted code starts no sentence while it is on, but a 簡碼 pick from the list while typing, or a symbol code (`w` or `hg` and a digit), starts one; a sentence that is already open takes further words without the check. |
| 特別碼提示 | On | For 行列30, not shown with 行列40. Shows the 特別碼 of a word that was typed with another code. 僅接受輸入特別碼 shows it also when this is off. |
| 反查輸入字根 | (無) | Shown without 智慧選字. (無), or one of the other methods of 注音, 行列, 倉頡 and 大易. After a word is sent, shows its codes in the chosen method, with the key names, separated by `\|`. With (無), a word picked for a wildcard code shows its complete code. |
| 字集查詢範圍 | Big5 繁體中文 for 注音, 完整字集 for 倉頡 and 大易, 行列30 Unicode Ext-A for 行列 | 小範圍不列罕用字. For 注音: Big5 繁體中文, Unicode ExtA or Unicode ExtAB. For 倉頡 and 大易: 完整字集 or Big5 繁體中文. For 行列: 行列30 Big5 (繁體中文), 行列30 Unicode Ext-A, Ext-AB, Ext-A~D, Ext-A~J, or 行列40 Big5. See below. |

A code notice has its own window beside the candidates and stays until the next key.

### 字集查詢範圍

The setting only hides candidates, as in DIME 2. It changes nothing in `lime.db`. It applies to the lists of a typed code, with and without wildcards, to the words that enter a 智慧選字 sentence, and to 二碼模式. It does not filter 聯想字詞, the phrases that 智慧選字 offers, the 注音 punctuation and symbol lists, or English. If all words of a code are hidden, LIME shows 此碼的字不在字集查詢範圍內.

- 注音 Big5 繁體中文 lists the characters of the Big5 codes A440 to F9DC in Windows, the 注音 keys and tones. In 手動選字 and 聯想預選 it also leaves out the readings that DIME 1.3 did not have. 智慧選字 lists all readings.
- 注音 Unicode ExtA adds CJK Extension A, the rest of the CJK Unified Ideographs block and 〇. Unicode ExtAB lists everything.
- 倉頡 and 大易 Big5 繁體中文 keeps the characters of code page 950, symbols, numbers, phrases and the characters of plane 1, and hides the other ideographs and letters, among them kana and Cyrillic letters.
- 反查輸入字根 with 注音 as its source looks up only characters in the scope that the number of the current method's setting has in the 注音 list: from 倉頡 or 大易 with 完整字集, and from 行列, only Big5 characters.

**行列30 Big5 (繁體中文)** uses no extension table and keeps the same characters as the Big5 scope of 倉頡. It applies to a converted code, a wildcard code and the list of a code of three or more keys. The 簡碼 list of one or two keys is not filtered.

With 打滿四碼自動上字, 行列30 Big5 also works as in DIME 2:

- It lists only codes of up to four keys, and the fourth key converts.
- It keeps only the single characters of the original Big5 set (A440 to C67E and C940 to F9D5), the symbol codes that start with `w` or `hg` and end with a digit, and `,` `.` `;` `ou` for ， 。 ： ； 〇. Phrases and the other characters are hidden.
- The `'` key is not a code key.

`scripts/make_macos_charset_tables.py` makes the character tables from the code page 950 of Windows.

In 大易, Space takes the highlighted word, also after the selection was moved.

## 外觀設定

These rows follow the 外觀設定 page of DIME 2. Each input method has its own values. A change applies from the next candidate window.

| Row | Values | Default |
| --- | --- | --- |
| 橫向排列候選字 | on, off | on |
| 預覽 | The candidate window and a notice with the chosen layout, font and colours. It is drawn by the code that draws the real window. A horizontal preview shows fewer candidates when six have no room. | |
| 字型設定 | 變更字型 opens the macOS font panel: any installed family, typeface and size. The candidates, the row numbers, the page counter and the notices use it, and the rows grow or shrink with it. A change of the input method closes this panel and the colour panel. | System font, 15 points. DIME 2 uses 微軟正黑體 12, which is not part of macOS. |
| 色彩模式 | 跟隨系統模式, 淡色模式, 深色模式, 自訂 | 跟隨系統模式 |
| 色彩 | Shown with 自訂: 候選字文字, 選取文字, 候選字背景, 聯想詞文字, 編號文字, 選取背景. | The light colours of DIME 2 |
| 還原預設值 | Sets the rows above back to their defaults for the shown method. Other settings stay. | |

淡色模式 and 深色模式 are the fixed colours of DIME 2. 跟隨系統模式 takes one of the two, as macOS is light or dark. The accent colour of macOS is not used.

| Colour | 淡色 | 深色 |
| --- | --- | --- |
| 候選字文字 | `#000000` | `#DCDCDC` |
| 選取文字 | `#FFFFFF` | `#FFFFFF` |
| 候選字背景 | `#FFFFFF` | `#1E1E1E` |
| 聯想詞文字 | `#008000` | `#90EE90` |
| 編號文字 | `#B4B4B4` | `#808080` |
| 選取背景 | `#63B4FB` | `#0078D7` |

As in DIME 2, a text colour that is too close to its background is inverted, and the border is a darker or lighter shade of the background.

## 提示音、通知和候選字

These settings follow DIME 2. Each input method has its own values, and a change applies from the next key in an application that is already open. A change first commits the open text.

| Option | Default | Effect |
|---|---|---|
| 錯誤提示音 | On | 輸入錯誤字根時發出提示音. The sound for a code without a word, a key past the length limit, an empty place of a list, a word that 僅接受輸入特別碼 rejects, and a key that 二碼模式 cannot use. |
| 錯誤提示音顯示通知 | On | 提示音發出時同時顯示桌面通知視窗. Shows 錯誤組字 for a code without a word, a key past the length limit and an empty place of a list, and 此碼的字不在字集查詢範圍內 for a hidden code. A 注音 error, a rejected word and a key of 二碼模式 give only the sound, except for the hidden code. It does not depend on 錯誤提示音. |
| 候選字提示音 | Off | For 大易 without 二碼模式. 顯示候選字視窗時發出提示音: after a code is converted to more than one candidate. It does not depend on 錯誤提示音. |
| 以 Shift 鍵切換中／英 | On | Either Shift key, pressed and released alone, switches 中文 and 英數 inside LIME. The floating window of 中文 or 英數 belongs to this setting. It shows for 1.5 seconds after a change of the mode, half a second after a text field gets the focus, and 3 seconds after the last key. It looks like the candidate window. A click on it changes the mode. A click outside it, or a right click on it, closes it. It does not come while the codes of 反查輸入字根 or 特別碼 are shown, so it does not remove them. Password fields show nothing. DIME 2 also shows nothing when a read-only field gets the focus; macOS gives an input method no sign for such a field, so LIME cannot leave it out. 全形, 半形 and 繁轉簡 notices do not depend on it. |
| 候選字包含表情符號 | Off | 列出相關的表情符號. At most 8 emoji after the words of a candidate list. See below. |

**Emoji.** The emoji come from the table `emoji_data` of `lime.db` through lime-core. If the personal `lime.db` has no rows there, LIME reads the installed one without writing to it.

- The search uses the 繁體 text of the first candidate; in a 智慧選字 correction list and in 二碼模式, the word at the insertion point.
- The emoji come after all words, so the keys of the words stay. 以空白鍵換頁 turns the page only if the words need more than one page.
- The list of 打字時同步組字 has emoji only if its first word has exactly the typed code.
- There are none for a wildcard code, a symbol list, the 行列30 簡碼 list, 聯想字詞 and password fields. A code with one word sends it directly, without emoji. 字集查詢範圍 does not filter them.
- In a list, a picked emoji is sent like a word: 聯想字詞 learns it after the text before it. It is not converted to 簡體, and no code is shown for it.
- In 智慧選字 and 二碼模式 the emoji replaces the word in the text. One Delete removes it, and no learned word contains it.
- With 二碼模式 and 即時選字, the selection keys give their marks as before. Select an emoji with the numeric keypad, whose digit labels it, or with the mouse. In the list that ↓ opens, the selection keys select emoji too.
- A picked emoji is counted in the table `emoji_user` of the same `lime.db`.

## 大易二碼模式

大易 has two more settings, with the labels, defaults and behaviour of DIME 2. They are the first settings below 輸入法.

| Option | Default | Effect |
|---|---|---|
| 二碼模式 | Off | 輸入首碼和末碼就轉換。Enter 會學習送出的文字。 Type the first and the last key of each code. A one-key character needs Space. |
| 即時選字 | On | Shown with 二碼模式. 持續顯示候選字。關閉時按 ↓ 開啟候選字。 |

With 二碼模式, the settings hide 重碼選字方式, 打字時同步組字, 提示聯想字詞, 反查輸入字根, 組字區最大長度, 九宮格數字鍵盤, both Shift英數模式 rows, 以方向鍵換頁, 以空白鍵換頁, 錯誤組字時清除字根 and 地址鍵輸入符號, and the input menu hides 智慧選字. 智慧選字保留長度 stays, also if 重碼選字方式 was not 智慧選字. A change of a setting first commits the open text.

| Key | With an open code | Without an open code |
|---|---|---|
| Letters, digits, `,` `.` `/` `;` | Second key: converts | Opens a code |
| Space | Completes a one-key character | Adds a blank to the text |
| Return | Sound | Commits the text and learns it |
| Escape | Removes the code | Keeps the text; closes a list that ↓ opened |
| Delete (⌫) | Removes the code | Deletes the character before the insertion point |
| Forward Delete | Sound | Deletes the character after the insertion point |
| ← → Home End | Sound | Moves the insertion point |
| ↑ ↓, Page Up, Page Down | Sound | Previous or next page. After the last page comes the first. |
| Tab | No effect | Sets or removes a phrase boundary before the insertion point |

- Without a text and without a code, the application gets Space, Return, Escape, both Delete keys, the cursor keys, Tab, the keypad and printed characters. A capital letter starts a text.
- The list is below the character after the insertion point, or below the last character. It shows longer phrases first. A selection keeps the insertion point.
- The keys `'` `[` `]` `-` `\` `"` `{` `}` `_` `|` take candidates 1 to 10. So do the digits of the numeric keypad, and the mouse.
- Without a candidate at its place, or with a closed list, the same keys type ， 「 」 。 ： 、 （ ） ？ ； . Their two-key codes are `,m` `rm` `tm` `.m` `=:` `mm` `wm` `em` `jm` `dm`.
- With 即時選字 off, ↓ opens the list. Then the digits also select, a selection or Escape closes it, and other characters do nothing. Page Up and Page Down do not open it.
- With Shift or Caps Lock, ↑ and ↓ leave the list as it is.
- A code without a character gives a sound and is cleared.

A selection is learned at once. Return also teaches the phrases without a selection. A text that ends in another way, or the first part of a long text, teaches no unselected phrase. The learned choices of the two-key codes are separate from those of the full codes, and a phrase that you select is for all modes. All of it is in the same `lime.db`. Password fields and Secure Event Input are excluded.

The two-key codes come from the table `dayi` through lime-core: from its column `code3r` if the table has it, and otherwise from the rows in memory. LIME does not change the table. The `=` symbols of the Windows table are not available; `=:` types ：.

## 按鍵、全半形和輸入模式

These options follow DIME 2. Each input method has its own values.

| Option | Values (the first is the default) | Behavior |
|---|---|---|
| 九宮格數字鍵盤 | 數字鍵盤輸入數字符號, 數字鍵盤輸入字根, 僅用數字鍵盤輸入字根 | See below. Not used by 二碼模式. |
| Shift英數模式數字鍵行為 | CapsLock 關輸出符號, CapsLock 關輸出數字, 永遠輸出符號 | What Shift with a digit key types. Not used by 二碼模式. |
| Shift英數模式其他符號鍵行為 | CapsLock 關輸出基礎符號, CapsLock 關輸出上排符號, 永遠輸出上排符號 | What Shift with a symbol key types. Not used by 二碼模式. |
| 全半形輸入模式 | 半型, 以 Shift-Space 熱鍵切換, 全型 | 全形 widens each letter, digit, symbol and space that the composition does not take, in 中文模式 and 英數模式. |
| 預設輸入模式 | 中文模式, 英數模式 | The mode of an application when LIME first serves it, and after a change of the input method in the input menu, with Control–Shift–Space or in the settings. |

**Shift英數模式** is Shift-typing in 中文模式 while no code and no text is open, not the 英數模式 of the menu. It changes
only the keys that are code keys of the method, and the address keys of 大易. With the defaults, 大易 and 行列 type
`;` for Shift with `;`, and `,` `.` `/` accordingly where the shifted symbol is not a wildcard. To type `:`, turn on
Caps Lock, choose another value, or use 英數模式. 倉頡 has no symbol code keys, so it types `:`. 注音 with 注音標點符號 types
its Chinese punctuation.

**九宮格數字鍵盤.** A keypad digit selects a candidate by its place with every value. In 大易 0 is the first candidate.

- 數字鍵盤輸入數字符號: the keypad types numbers and symbols. While a code is open it takes the key and does nothing.
- 數字鍵盤輸入字根: the keypad keys work as the main keys do, so they can be code keys.
- 僅用數字鍵盤輸入字根: only the keypad types code keys. The main letter and digit keys go to the application, or do
  nothing while a code is open. Selection keys, wildcards, and the 行列30 symbol codes that start with `w` still work.
  A next word needs Shift with the keypad digit. 倉頡 has only letter codes, so it cannot be typed with this value.

**全形 with 以 Shift-Space 熱鍵切換.** Shift-Space ends the composition (a 智慧選字 text is sent, an open code is dropped)
and changes between 半形 and 全形. Each application has its own state.

With the defaults, these behave differently from earlier builds, as in DIME 2:

- A keypad key no longer types a code. It selects in a list, types its number, and does nothing while a code is open (九宮格數字鍵盤).
- Shift with a code key in 大易, 行列 and 注音 can type the unshifted symbol (Shift英數模式其他符號鍵行為).
- Each application has its own 中文 or 英數 mode (預設輸入模式).
- 行列40: the list while typing works as described for 打字時同步組字. Space takes the highlighted word; before, it converted the typed code.
- 行列40 with 智慧選字: there is no list while typing.
- A key past the length limit clears the code in 倉頡, 大易 and 行列.
- An empty place of the 行列 簡碼 list clears the code.
- 行列40 takes five codes instead of four.

Settings also control candidate orientation, 行列30 extension ranges or 行列40 Big5, 繁轉簡, and Shift switching of 中文 and 英數. Control–Shift–Backslash toggles 繁轉簡. Control–Space toggles LIME’s English mode when the macOS input-source shortcut leaves it available. Either Shift key, tapped alone, also toggles it while 以 Shift 鍵切換中／英 is on.

LIME learns in every application. A text counts as committed when LIME sends it, and 聯想預選, the next words (聯想字詞) and learning all use the same `lime.db`. Password fields and macOS Secure Event Input are excluded: LIME takes no key there and keeps nothing. [Learning in every application](LIME_MACOS_LEARNING.md) has the rules.

LIME keeps the database at `~/Library/Application Support/LIME/lime.db`. It creates a missing one from the bundled database and renames a damaged one to `lime.db.damaged-…` before it creates a new one.

To remove the app, switch to another input source, remove LIME from Keyboard settings, and run `Remove.command`. It removes the copy of the account and that of the package (administrator password) and the rows that would stay in Input Sources; restart the Mac after it. It keeps `~/Library/Application Support/LIME/lime.db`, which contains the shared tables, language model, and learning.

## 輸入法頁

The page lists every method and table of the iPad, 自建 included (see LIME_MACOS_SETTINGS_APP.md). The list is that of the iPad (`IMCatalog.swift`, a link in `LimeIME-macOS/Sources/LimeIME`), and the files come from the table branch of `LIMETableBranch` in `Info.plist`. A test, and a debug build with `LIME_TABLE_FOLDER`, takes them from a folder.

| On the page | What it does |
|---|---|
| 啟用 | Writes `disable` of the method in the table `im`, as the iPad does. A method that is off is not in the input menu, and ⌃⇧Space passes it. Its table stays. The last method can be turned off, as on the iPad: then every key is English, with the hint 請回到LIME設定程式安裝並啓用輸入法, until a method is on again |
| 安裝, 下載並取代 | Downloads the file and replaces the one table. It can ask first (below) |
| 更新 | Only for an older supplied table, as on the iPad. It always keeps what the user learned |
| 移除輸入法 | Deletes the rows of the one table and its rows in `im`. The input menu then shows the method as 未安裝碼表, and it cannot be chosen. The last method can be removed, as on the iPad: then every key is English, with the hint 請回到LIME設定程式安裝並啓用輸入法 |
| 還原已學習記錄, 刪除時備份已學習記錄 | As on the iPad, one setting for each table, on at first |

**What a download changes.** It changes the one table. 行列30 also brings 簡碼, 特別碼 and 詞庫 (`array_shortcode`, `array_special`, `array_phrase`), and 注音 brings its symbol list (`phonetic_symbol`). Such a table with rows of the user stays. The other tables (`array_ext_b`, `array_ext_cd`, `array_ext_ej`, `array40`) are not in the files and do not change. A removal takes only the one table, so the removal of 行列30 leaves 行列 in the menu while `array40` has rows.

**The keys stay those of the Mac.** The files are made for the phones. The download takes `imkeys`, `imkeynames`, `selkey` and `endkey` from the supplied `lime.db` of the Mac, for each of these that it has. So 行列 keeps the names of its keys, and 注音 keeps its code keys and end keys. 倉頡 and 大易 have none there, and get those of the file.

**What the user learned** is in `ngram` and stays. With 刪除時備份已學習記錄 or 還原已學習記錄 on, the picked rows of a table also go to `<table>_user`, the table of the iPhone, in the transaction of the removal or of the download, and come back with the rows of the next table (`TableSyncEngine`). With it off, they go.

**The question before a replacement.** A file with a list of the rows of the earlier supplied tables (`old_rows`, as the files of 注音, 行列 and 倉頡 have when they are made so) keeps the rows that the user added. A file without that list cannot tell the user's rows from the supplied ones. Before such a file comes over a table that has rows, the page asks, and 保留目前…表 drops the download. `MacTables.replacementNeedsQuestion` decides.

**What a merge does not bring.** 合併 keeps every row of the Mac. From the DIME file it does not take rows that only its supplied 注音 or 行列 tables have, of its 倉頡 table it adds only rows that were used, and of its 大易 table it takes only the use counts of rows that the Mac has. Those rows stay in the DIME file. lime-core has no list of DIME's supplied rows that could tell an added row from a supplied one.

**An update offer** is only for a table with an older supplied version, and never for a table of the user. The 倉頡 table that LIME for Mac supplies is newer than the one on the table branch, so it gets no offer. A download of that file with 下載並取代 gives the older table.

**A failed download** changes nothing: the file is downloaded and checked first. It must be a database with rows in the table. The write is made on a clone of `lime.db`, which then takes its place (`changeDatabase`, below), so a failure or the end of the process in the middle leaves `lime.db` as it was.

**A removed 大易 stays removed.** At its start the input method adds 大易 to a database that does not have it. It does not do that after the user changed the table.

## Data layer

The Mac and the iPhone have one data layer: one schema, one `lime.db` and one copy of the Swift code. The module `LimeIME` of the Mac package is links in `LimeIME-macOS/Sources/LimeIME` to the files of `LimeIME-iOS/Shared` (Core, Database, Search, Preferences and Models, without the two files that need UIKit). A change there changes both apps. This includes the only parser of `.cin`, `.lime` and `.txt`. The package uses GRDB 6.29.3 and ZIPFoundation 0.9.20, as the iPhone does. The module of the lime-core functions has the name `LimeCoreC` on both. The input method links `LimeIME` for the settings of a backup (below); it still types through its own code.

`DBServer` asks its `DatabaseHost` for what depends on the program around it.

| | iPhone | Mac |
|---|---|---|
| Folder of `lime.db` | app group (app), own folder (keyboard) | `~/Library/Application Support/LIME`, the file that the input method types from |
| Copy for a keyboard | yes | no. Nothing is published |
| Preferences | app group | the preferences of the input method |
| Supplied `lime.db` | in the app | in the app; a test names it with `LIME_DATABASE` |
| Work in the background | stops when iOS says so | runs to its end |

The host of the iPhone is in `DBServer.swift` and does what `DBServer` did before. The host of the Mac is `MacDatabaseHost.swift`. The Mac must not ask for an app group: macOS gives a folder for it without the right to use one, and LIME would then have a second `lime.db`. In a test process the host of the Mac uses a new temporary folder and preferences of its own.

`scripts/build_macos_core.sh` puts the name of the lime-core headers into the library, as `scripts/build_lime_core.py` does for the iPhone. A library of other headers does not link.

`LimeIME-macOS/Tests/LimeDataTests` is links to tests of the iPhone. The import, export and row edit tests of `DBServerTest` and `LimeDBTest` run on the Mac:

```sh
LIME_DATABASE=/path/to/private/lime.db swift test --package-path LimeIME-macOS \
  --filter 'LimeDataTests\.(DBServerTest|LimeDBTest)/test.*(Import|Export|Editor|Record|Backup|Mapping)' \
  --skip testImportTxtFileBumpsRevisionAndPublishes --skip testPublishPendingEditorChanges \
  --skip testDBServerBackupRestoreDatabaseCarriesPreferenceCompatibilityManifest
```

Two skipped tests check the copy for a keyboard, and one the preference names of the iPhone in a backup. The other tests of these files are not for the Mac yet.

## Change lime.db while the input method runs

A restore, 還原預設資料庫, a merge and the three actions of the 輸入法 page (下載, 移除, 啟用) replace `lime.db`. The input method does this without a restart.

`LimeInputController.replaceDatabase(with:)` takes a complete new file. `replaceDatabase(madeFrom:)` takes a step that makes the new file. `changeDatabase` takes a step that writes into a clone of the present file (`clonefile`, so it costs next to no time and space where the file system can; elsewhere it is a byte copy). These steps run while typing goes on, and keys are held only for the swap.

**Words learned while the new file is made** go into `lime.db` at once, as at other times, so they survive the end of the process. A copy of each word that the new file does not have from its source also waits for the new file, and is written into it after the swap. For a new file that is a copy of the present one (a merge, the 輸入法 page), these are the words after the copy: nothing is written into `lime.db` while the copy is made, so each word is in the copy or has a copy of its own, never both. For another file (還原, 還原預設資料庫), these are the words committed after the button; 還原預設資料庫 first commits a sentence that is still open. So no second merge is needed when only LIME's learning wrote. If another program wrote into `lime.db`, a merge brings the present file into the new one while keys are held, and the copies go; lime-core merges two counts with the larger one, not their sum. A change of the 輸入法 page ends as busy then. A safety backup does not have the words learned after it was made.

1. While typing goes on: a copy of the new file is made next to `lime.db` (`lime.db.new`). lime-core finishes a stopped write in it, converts it, updates its language model, and a supplied table that it has no rows for is added from the installation (大易, the 行列 extensions, or a table that a phone backup lacks). A table that the user removed stays removed. A file that fails a step, or that cannot be typed from, is refused here. The caller's file is not changed. The start of the input method is finished first.
2. Every input session commits its open text and closes, also those without the focus. The text of 智慧選字 goes out. The keys of a code that is still open go to the front of the held keys, so that they are typed again with the new file; in a password field nothing is held. A code in the middle of a 智慧選字 sentence comes back at its place: LIME asks the application for the place of the cursor, and types these keys there. An application that gives no place gets them at the end. The learned words of these commits go into `lime.db`, and into the new file after the swap. Next-word requests end, and the emoji rows are forgotten.
3. Keys are held, with the notice 詞庫準備中….
4. lime-core finishes the old file (`lime_learning_settle`) and gives the new one a larger generation (`lime_learning_restored`), so that a session of the old file cannot write into it. The copies for the new file take any generation. The new file is renamed to `lime.db`.
5. The keys are typed in their order, each in the application that received it. Each session opens `lime.db` again at its next key. In an application without the focus, nothing stays composing, no 中英 window appears, and the 中英 state of the application in front does not change.

An input method cannot send an arrow, another key that types nothing, or a Command, Control or Option shortcut to an application later. Such a key that comes after held text waits for the end of the swap, without a limit. Then the held keys are typed and the application or the composition gets the key. No key is dropped. A change of the input method or of 中英 during a swap waits for it in the same way, so that the held code is typed with the new file. During the preparation at the start, the held keys go to the application as they were typed, and then the key.

The wait cannot stop the input method. The waiting key blocks the main thread on a group that the writing queue leaves after its last step (`LimeInputController.change`). That queue asks nothing of the main thread, writes no setting that the main thread observes and never calls `main.sync`; code added to the write block or to `meanwhile` must keep to this. The key itself then runs the steps of the main thread. A shortcut of a menu that the application handles before the input method is not seen by LIME.

On an error `lime.db` stays as it was and the held keys are typed with it. Until the new file has opened, the old one has the second name `lime.db.previous`. The rename is atomic, so after a crash `lime.db` is the complete old file or the complete new one. `lime.db.previous` is removed only after `lime.db` has opened. If the folder cannot be written to the disk after the rename and the old file cannot take its place again, the new file stays in use, `lime.db.previous` and the safety backup stay, and the page says so. If `lime.db` does not open and the previous file does, at a start or at a key, the previous file takes its place, and the unusable one is kept as `lime.db.damaged-…`. The next start removes `lime.db.new`.

### Learned words while the file is busy

The input method opens `lime.db` in WAL mode, which lime-core allows on a desktop, where one SQLite of the system uses one file. A backup package keeps the DELETE mode. A learned word is written at once while no other connection writes. Otherwise it waits in memory, in its order, and a queue of its own writes it after 0.2 seconds, again until it succeeds, and at the next input (`LearningQueue`). The typing thread does not wait for the file. Before a change of `lime.db` the waiting words are written into the present file; if it stays busy for 5 seconds, the change fails, and if another program holds it for more than 1 second once keys are held, the change fails too. A word that lime-core refuses two times while the file is free, as on a full disk, is kept in memory and tried again at the next input and before a change; it is not thrown away. When the input method ends (a quit, a logout, SIGTERM), the waiting words are written first, for at most 2 seconds; a swap that has not happened then does not happen. Words that lime.db does not take in that time are lost, with a line in the log. A process that is killed (SIGKILL), a crash or a loss of power loses the waiting words.

In a password field no key is held, logged or learned: the key goes to the application. Text of an editor that is still held when a password field has the input is never typed into that field. It stays with its input session, and is typed at the next key or activation of that session without a password field. If the application closes the session first, the text is gone.

## Settings in a backup

A backup made on the Mac has `preferences/lime_prefs.json` with `schema` 1 and `sourcePlatform` "macos".

- `preferences` has the names of the phones for the settings with the same meaning, from the chosen input method: `han_convert_option` (1: 繁轉簡), `similiar_enable` (提示聯想字詞), `phonetic_keyboard_type` and `<table>_im_reverselookup`. A phone applies these and no other part.
- `methods` has one object each for `phonetic`, `array`, `cangjie` and `dayi`, with every setting of that method under the name and with the number of the DIME settings file, and an object `generic` for 自建, which has no settings on the Mac. Yes and no are 1 and 0. Colours are `0x00BBGGRR` as in DIME.
- Names that DIME does not have: `ReverseLookup` (the name of a method, or empty), `MacShiftSwitchesEnglish` (以 Shift 鍵切換中／英) and `MacFontName`.

A restore on the Mac reads `methods`. The names of `preferences` apply to a method that has no value of its own there, as from a phone. A missing name or a value that the Mac does not have changes nothing. The chosen input method is not in a backup. A field that the Mac does not know is kept at a restore, also through later restores of files without it, and written into the next backup. DIME does not read this file yet. An iPhone does not fit its 注音 keyboard to a backup from the Mac, as it does for one from an iPhone.

## 資料庫

The input menu has 輸入法與資料庫…. Its window has the tabs 輸入法 and 資料庫. The tab 資料庫 has the actions of the iPad page.

**備份資料庫** writes the package of lime-core (`lime_package_write`) with the settings above to the file that you choose. It has all tables, also the supplied ones, and the learned words, also those that are still in the WAL of `lime.db` or wait for it. If `lime.db` stays busy, so that waiting words cannot be written, no backup is made and the page says so. A backup of the shared data layer (`DBServer.backupDatabase`) takes a `VACUUM INTO` copy on the Mac; the iPhone zips the file as before. It is not encrypted, and the page says so. If the 注音 keyboard is 倚天, the keyboard row in the database of the package is set for a phone.

**還原資料庫** takes one of these files, asks, and then replaces or merges:

| File | What happens |
|---|---|
| A backup of LIME, or of a phone (no `manifest.json`) | Its `lime.db` takes the place of the present one, after the checks and the migration that the iPad uses. |
| A backup of DIME (`product` is not LIME) | lime-core merges it into a copy of the present `lime.db` (`lime_merge_files`). The question says so. |
| A backup of a test version of LIME 7, which has a second file for the learned words | Refused. |

The settings of `lime_prefs.json` are applied when the file takes the place of `lime.db`. They are on the disk (`lime.db.settings`) from before the swap, so that the next start applies them if the process ends in between. If they cannot be applied, the data is restored and the page says that the settings are not. A merge leaves the settings of the Mac alone. The `.ini` settings files of DIME and the old settings files of LIME 6 are not read. The archive limits are those of the iPad: 10,000 entries, 500 MB, a compression ratio of 100.

**還原預設資料庫** puts the `lime.db` of the installation in place. The settings stay.

Before both restores LIME writes a safety backup, a package like the one above, into `backups` beside `lime.db`. The newest 3 stay. 顯示安全備份 opens the folder. 還原資料庫 reads them. A restore that fails leaves `lime.db` and the older safety backups as they were. If `lime.db` does not open after a failed restore, its new safety backup stays too, and the message gives its path.

## Verify

```sh
LIME_DATABASE="$PWD/build/macos/LIME.app/Contents/Resources/lime.db" \
  swift test --package-path LimeIME-macOS
```

Tests use disposable copies and a simulated text client. The `lime7-macos` workflow checks both native architectures on hosted Macs, packages the ZIP, and separately attempts to save `你好`, `要`, and `你好` in TextEdit using 注音, 行列, and 倉頡 with posted keyboard events. The TextEdit run needs a graphical session and permission to post events.
