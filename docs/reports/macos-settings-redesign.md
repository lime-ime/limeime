# LIME 7 for macOS: redesign of the settings window

Design only. No source code is changed. The mockup is [macos-settings-mockup.html](macos-settings-mockup.html): one page, no network, light and dark.

Studied: the present Mac sources (with the uncommitted work of #470), the settings of LIME for iPad, the settings of DIME 2 (`SettingsPageLayout`, `SettingsController`, `Config`, README; the layout file is the same on the branch `dime-2.0`), and the macOS parts of Apple's Human Interface Guidelines (Settings, Sidebars, Toggles, Buttons).

## Summary

- **Decided by the owner:** there is no page 一般. The last section of the sidebar is **關於**, with one page, **萊姆輸入法**: version, setup state and steps, and the links 使用手冊, 原始碼 and 版權說明. The installer opens LIME.app on this page while LIME is not set up. There is no standalone settings app for now. The sidebar shows if an input method is on or off, and the real switch is on its page.
- **Proposed, not yet confirmed:** the order of the other entries.
- **The page of an input method (decided by the owner)** is one page without tabs, in the order of the iPad: 輸入法資訊, the options, 字根資料表, 選項, and 移除輸入法 as the last thing. The tables open from their rows, in the same window.
- The sidebar lists the input methods. Each has **one page** with its options, its table and its removal.
- 喜好設定 no longer has a list of input methods. It has only what applies to **all of LIME**.
- One database: input tables, 關聯字庫 and everything LIME learned. The window shows no second store.
- iPad style stays in the grouped cards, grey letter badges, green accent and wording. Sizes, buttons, switches, tables and navigation are those of macOS.
- No present option is removed. Four DIME 2 options and some DIME 2 table functions are missing on the Mac today; the design has a place for each.
- Engine, database format and `lime.db` stay shared with DIME 2. This design switches off, hides or limits no function: none. The functions that DIME 2 has and the Mac does not have yet are listed below.
- **Decided by the owner, agreed with DIME:** 11 of the 12 settings that are stored for each method become common, in LIME and in DIME 2. 輸出字元 stays for each method. An upgrade and a restore change no saved value.

## Problems of the present window

| # | Problem | Cause |
|---|---|---|
| 1 | The options of a method are in two places: 喜好設定 with a picker 輸入法, and the page of the method in the tab 輸入法. | The same `SettingsForm` is shown twice. |
| 2 | The picker 輸入法 in 喜好設定 has two meanings: which options are shown, and which method LIME types with. Looking at the options of 大易 changes the method in use. | It writes the key of the method in use. |
| 3 | Far from the iPad **and** not a Mac window: 17 pt text, rows of 52 pt, switches of 58 × 28 pt, a large title in each page, a back arrow, a round ＋ button over the list. | The iPad views are compiled as they are, with drawn copies of the iPad controls. |
| 4 | Buttons have no common style: filled capsule, tonal capsule, full-width capsule, green text, green row, round icon button, floating button. | One style for each iPad case. |
| 5 | One long list 輸入設定 with up to 20 rows, in no visible order. 字集查詢範圍 is far from 重碼選字方式. | The rows follow the code. |
| 6 | Appearance and sound must be set again for each method. | Copied from DIME, where each method is a separate input method of Windows. On the Mac LIME is one input source. |
| 7 | Tables of 100,000 rows have 上頁 and 下頁. Editing is hidden in a click, deletion in a context menu. | iPhone pattern. |
| 8 | The import of 關聯字庫 is on the download page, its export on its own page. | iPad structure. |
| 9 | 版權說明 opens a second window. | |
| 10 | 還原預設值 works at once, without a question or an undo. | |
| 11 | A text speaks of the phone: 還原後鍵盤將重新載入資料庫。 | Shared text. |

## Window and navigation

- A split view: sidebar (about 220 pt) and content (at most 600 pt wide). Standard size 880 × 660 pt, smallest 760 × 520 pt.
- The title shows the open page. The window opens with the page that was last open. The minimize and zoom buttons are dimmed, as Apple asks for a settings window; the edges can still be dragged, because of the tables.
- Every change applies at once. There is no 儲存 or 套用 for options.
- At most one step inside a page: the tables of an input method. There the title bar has ‹, which goes back to the same place on the page.
- Controls are the native ones (`Form` with `.grouped`), not drawn copies.

The section 關於 is decided, the order above it is proposed:

```
喜好設定                 all of LIME
外觀設定                 all of LIME
輸入法
  ㄅ 注音                that method only
  倉 倉頡
  易 大易
  行 行列 …              all installed methods, in the order of IMCatalog, each with its state
  ＋ 下載 / 匯入輸入法

關聯字庫                 all of LIME
資料庫                   all of LIME
關於
  萊姆輸入法             version, setup, links
```

**On or off in the sidebar (decided by the owner).** Each input method has a small switch shape at the right of its row, in the colours of on and off. It only shows the state; it is not a control. A click anywhere on the row, also on this shape, opens the page of the method. The one real switch is at the top of that page, and the shape follows it at once. The name of a method that is off is dimmed, still easy to read, and the row keeps its place. There is no text such as 關閉.

- VoiceOver reads the row as one item, for example 拼音，已停用, and not a second button or switch. The tooltip is 已啟用 or 已停用.
- The shape is smaller and flatter than a real switch. On the selected green row it has a thin white edge, so that green on green stays visible.
- To watch in use: some users will click the shape and expect it to switch. They then land on the page with the real switch.

The input menu keeps both entries:

- 設定… opens the page of the method in use the first time, and later the page that was last open.
- 輸入法與資料庫… opens 下載 / 匯入輸入法. Two messages of LIME send the user to this entry, so its name stays.

## Setup guide: the page 萊姆輸入法

The guide is a part of the page 萊姆輸入法, under the version. While a step is open, it says what to do. When all three are done, three short lines with a tick remain. The sidebar stays usable all the time.

| State | Step 1 | Step 2 | Step 3 |
|---|---|---|---|
| Not added | **尚未加入萊姆輸入法**: the three actions in System Settings, 前往設定…, and 列表中沒有 LIME 時，請先登出再登入。 | 選用萊姆輸入法 | 尚未安裝任何輸入法 |
| Added, another input source in use | ✓ 萊姆輸入法已加入輸入方式 | **已啟用，但尚未切換萊姆輸入法**: the explanation and 選用萊姆輸入法 | the state, as below |
| Selected, nothing installed | ✓ | ✓ 萊姆輸入法已啟用且為目前輸入法 | **尚未安裝任何輸入法**: 安裝輸入法…, which opens 下載 / 匯入輸入法 |
| Selected, all methods off | ✓ | ✓ | **已安裝 N 個輸入法，但全部停用**: 啟用輸入法…, which opens the page of the first method |
| Set up | ✓ | ✓ | ✓ 已安裝 N 個輸入法 |

- Only the next step (bold) has instructions and a button. Later steps are grey.
- **Live state.** The steps change by themselves when the user adds or selects LIME, while System Settings is in front. LIME listens to the input source notices of macOS and also checks when its window becomes active. There is no button to check again.
- **Step 3** is there because a new `lime.db` has no input table: after two steps the user still could not type.
- **Which page opens.** 萊姆輸入法 while LIME is not added or no input method is installed, otherwise the page that was last open. Another input source in use is normal later on and does not bring this page back.

## How the window opens

| When | What opens it | What it shows |
|---|---|---|
| The installer ends, LIME is not set up | The installer starts LIME.app, which comes to the front | 萊姆輸入法 with the steps |
| The installer ends, LIME is set up (update) | The same start | No window |
| The user closed the window before LIME was set up | Opening `/Library/Input Methods/LIME.app` in Finder | 萊姆輸入法 with the steps |
| LIME is set up | The same | The settings, with the last page |
| LIME is set up | 設定… or 輸入法與資料庫… in the input menu | The settings |

- **Installer.** The released `postinstall` starts LIME with `--background`, so no window opens. It should start LIME.app in the normal way, and LIME decides: not added means the window in front, on the page 萊姆輸入法, added means no window.
- **Last page of the installer.** It says that the window with the steps opens, and where LIME.app is if the user closed it.
- **One implementation, one writer, one store.** LIME.app *is* the input method. The installer and the input menu all reach the same `SettingsWindow` in the same process. That process alone changes `lime.db` and the preferences. Nothing is added beside it.

**Weak point.** LIME is not in Applications. A user who closes the window, or who must log out because LIME is not in the list, does not get it back by itself: macOS does not start LIME before it is added. To test: whether Spotlight finds LIME.app in `/Library/Input Methods`, and whether the window comes in front of the Installer window.

### Fallback: a standalone app

Only if users who close the window cannot find it again. Name: **LIME 設定**, in Applications, so that Launchpad and Spotlight find it.

| | A. Thin app that opens the window of LIME (recommended) | B. The window moves into the app |
|---|---|---|
| What it does | Opens LIME.app and ends. It has no settings, no lime-core and no access to `lime.db` | It is the settings program |
| Settings implementations | One, in LIME | One, in the app |
| Writers of `lime.db` | One | Two, or every change must go through a new connection to LIME |
| Preferences | One store, unchanged | Shared between two programs, and must move |
| Input menu | Unchanged | Must start the app |
| Cost | Small: one more bundle in the installer and in the removal | Large. A change while the user types can end as busy |

With A, the installer opens LIME 設定 instead of LIME.app. If LIME.app is missing, LIME 設定 says so and asks the user to install LIME again. Moving only LIME 設定 to the Trash would leave the input method in place.

## Uninstalling LIME

This removes the whole program. 移除輸入法 removes only one input method from `lime.db`.

- `Remove.command` already does this: it moves LIME to the Trash, clears its input source settings, and keeps `lime.db`. But it is only in `LIME.zip`, so a user of the installer package does not have it.
- Proposal: offer `Remove.command` beside `LIME.pkg` in each release, and describe it in 使用手冊. No button in the window, because LIME would have to delete itself with administrator rights.
- The data stays in `~/Library/Application Support/LIME`. 使用手冊 says how to delete it too.

## Pages

Scope: **L** = all of LIME, **M** = that input method. "Now" is how LIME and DIME 2 store it today; the heading of a page says what it becomes. † = in DIME 2, not on the Mac yet.

### 喜好設定: all of LIME

| Group | Row | Control | Default | Now |
|---|---|---|---|---|
| 輸入法 | 使用中的輸入法<br>也可以從選單列的輸入法選單選擇。 | pop-up, the methods that are on; hidden if none is on | 注音 | L |
| 中英與全半形 | 以 Shift 鍵切換中／英<br>並顯示浮動中英切換視窗。 | switch | on | M |
| | 預設輸入模式 | 中文模式, 英數模式 | 中文模式 | M |
| | 全半形輸入模式 | 以 Shift-Space 熱鍵切換, 半型, 全型 | 半型 | M |
| 候選字 | 候選字包含表情符號<br>列出相關的表情符號。 | switch | off | M |
| 聲音與通知 | 錯誤提示音<br>輸入錯誤字根時發出提示音 | switch | on | M |
| | 錯誤提示音顯示通知<br>提示音發出時同時顯示桌面通知視窗 | switch | on | M |

With 以 Shift 鍵切換中／英 off, Shift does not switch and the floating window 中文/英數 does not show. The rows 中英切換熱鍵 and 在桌面模式顯示浮動中英切換視窗 are gone. 錯誤提示音顯示通知 does not depend on 錯誤提示音 and stays usable.

#### When the methods have different values

Applies to the 11 common settings on 喜好設定 and 外觀設定: 以 Shift 鍵切換中／英, 預設輸入模式, 全半形輸入模式, 候選字包含表情符號, 錯誤提示音, 錯誤提示音顯示通知, 橫向排列候選字, 字型, 字級, 色彩模式, and the six colours as one setting.

**The rule (decided by the owner):** an upgrade overwrites no saved value. Where the methods differ, each keeps its own value until the user changes that setting. Then the new value applies to all methods. The restore of an old backup does the same step.

**How the window shows it (proposed):**

| Setting | While the methods differ | After the user picks a value |
|---|---|---|
| A pop-up | 各自不同 in the pop-up, and the grey line 各輸入法的設定不同。選擇後會套用到所有輸入法。 各自不同 cannot be picked again | The normal pop-up |
| A switch | A pop-up in its place, with 各自不同, 關閉 and 開啟, and the same grey line. A switch cannot show "different", and one click would set a value that the user did not see | The normal switch |
| 字型, 字級 | No font name in the row, and the same grey line. 變更字型… sets both for all methods | Name and size |
| The six colours | The colours of the method in use, and the same grey line. They show only if 色彩模式 is 自訂 for all. One changed colour applies all six shown | No grey line |
| 預覽 | The look of the method in use | The common look |
| 還原預設值 | The question says 並套用到所有輸入法。 | The same |

- Each setting is separate: a change of one leaves the others as they are.
- "Different" means the values in effect. A method without a saved value counts with its default.
- No question or notice at the start after the upgrade. Typing is the same as before.
- If all methods have the same value, the page is as normal. Most users see only this.
- **Storage (proposed):** keep the present value of each method, and write a change to every method, installed or not. Then no conversion is needed, and an older LIME or DIME can read a new backup. A method that is installed later has the common value. The form is to be agreed with DIME.

### 外觀設定: all of LIME

| Row | Control | Default | Shown when | Now |
|---|---|---|---|---|
| 預覽 | the real candidate window and the notice 中文 | | always, at the top | M |
| 橫向排列候選字 | switch | on | always | M |
| 字型設定 — name, size<br>候選字視窗顯示字型 | 變更字型… (macOS font panel) | 系統字型, 15pt | always | M |
| 色彩模式<br>設定候選字視窗色彩主題 | 跟隨系統模式, 淡色模式, 深色模式, 自訂 | 跟隨系統模式 | always | M |
| 候選字文字, 選取文字, 候選字背景, 聯想詞文字, 編號文字, 選取背景 | six colour wells | the 淡色 colours of DIME | 色彩模式 is 自訂 | M |
| 還原預設值<br>將所有外觀設定還原為預設值 | button, asks first | | always | M |

### The page of an input method

One page, in the order of the iPad (`IMDetailView`). Everything here is **M**, as in DIME 2, 輸出字元 included.

| # | Section | Rows | On the iPad |
|---|---|---|---|
| – | Title bar | The name; at the right the symbol 匯出…, then .lime or .limedb | The same place and symbol |
| – | (card) | Badge, name, and the switch that turns the method on or off | Mac only here; the iPad has the switch in its list |
| 1 | 輸入法資訊 | 名稱 ›, 版本 (read-only), a row with 更新 if there is a newer table, 備註 ›, 結束鍵 ›, 筆數 | The same |
| 2 | 電話鍵盤設定 | 自動上屏 | The same, only 行列10 |
| 3 | 字根對應設定 | 數字字根對應, 符號字根對應 | The same, only 自建 without `imkeys` |
| 4 | 選字, 組字, 按鍵 | The options of DIME, below | Mac only. They stand where the iPad has its method options and its keyboard sections |
| 5 | 字根資料表 | 瀏覽 / 編輯資料表 ›; then Mac only and not there yet: 瀏覽 / 編輯自建詞庫 › † (every method), 主碼表 †, 行列擴充碼表 † | The first row is the same |
| 6 | 選項 | 刪除時備份已學習記錄 (on) | The same |
| 7 | – | 移除輸入法…, as wide as the cards, red text | The same. The … is the Mac form |

- A row with › in 輸入法資訊 opens a small sheet, as on the iPad: 編輯名稱, 編輯備註 or 編輯結束鍵, with 取消 and 儲存.
- **結束鍵** is shown for every input method, and the user can add extra end keys on each: see "結束鍵: extra end keys". In the app the row is hidden today for 注音, 倉頡, 大易 and 行列 by the condition `!["phonetic", "array", "cj", "dayi"].contains(im.tableNick)` in `IMDetailView.swift`; that condition goes away.
- 軟鍵盤配置 and 注音鍵盤類型 of the iPad set the software keyboard, which the Mac does not have. 鍵盤對應選擇 of 注音 is in 組字.
- If all methods are off, a line above the card says 已安裝 N 個輸入法，但全部停用.
- A click on any entry of the sidebar leaves an open table.

移除輸入法… asks first, with the texts of the iPad: 此操作將清除「倉頡」的所有對應資料。已學習記錄將先備份，可在重新匯入時還原。確定繼續？ With the switch off: 此操作將清除「倉頡」的所有對應資料，無法還原。確定繼續？ 取消 is the default button.

#### 結束鍵: extra end keys

The plan for storage and typing is `extra-end-keys.md`. This section has only what the window shows.

**Decided by the owner:** the user can add extra end keys on every input method, in the same way for all, in LIME and in DIME 2. They are beside the end keys of the table and replace none. **No key is refused: users can try for themselves.** A key that already types something or picks a candidate can be added. Then it ends the code and loses the old job.

**Three lists in `im` for each table (decided by LIME), shown for every method in the same way:**

| Field | Label in the sheet | The user can change it |
|---|---|---|
| `endkey` | 字根表的結束鍵 | No, read-only |
| `limeendkey` | 結束鍵 | Yes, as today. So `,.` can still be cleared, as the FAQ says |
| `extraendkey` (new) | 額外結束鍵 | Yes. 更新 and a new load of a table keep it |

| Part | What it shows |
|---|---|
| Row 結束鍵 | One row with all keys, the lists joined by ＋: `,.　＋　=`. An empty list is left out, - if all are empty. A long list of the table is cut with …, the other two never |
| Sheet 編輯結束鍵 | 打完字根後按結束鍵，就會送出文字。您可以加入其他按鍵。 |
| – 字根表的結束鍵 | The keys in full, read-only, - if the table has none |
| – 結束鍵 | A text field, with no check, as today. Empty is allowed |
| – 額外結束鍵 | A text field with the keys one after the other, for example `=\`. Empty is allowed. A key written twice is saved once |
| – Warning | One line for each kind of old job below the fields, with the sign ! and normal text, not red. It names the keys and the old job. It changes while the user types and is there again when the sheet opens. **儲存 is always enabled** |

| A key in 額外結束鍵 that is | Warning |
|---|---|
| A root of the method, or used in a code | 「a」原本是字根，加入後組字時按下會送出文字，不再輸入字根。 |
| A selection key | 「1」原本是選字鍵，加入後組字時按下會送出文字，不再選字。 |
| ? or * (wildcards) | 「?」原本是萬用字元，加入後組字時按下會送出文字，不再代表任意字根。 |
| Space | 空白鍵原本用來查字、選字或換頁，加入後組字時按下會送出文字，不再做這些事。 |
| In the field 結束鍵 | 「,」已經是結束鍵。 |
| Not a half-width character | 「，」不是鍵盤上的半形按鍵，不會有作用。 |

Keys with the same old job share a line: 「a」「s」原本是字根…. A key without an old job has no warning. A key in 字根表的結束鍵 has the warning of its old job too: 3 of 注音 would no longer type a tone, and 1 of 行列 would no longer pick a candidate.

- Which old job a key has is one function in lime-core, so all programs give the same warning. Section 4 of the plan has the keys without a job in each table.
- **The old job is lost only while a code is typed.** With no code the key does what it did, so a root can still start a code. That is the rule of the plan, and the texts say 組字時.
- A key that gets another job later stays an end key, because the user chose it.
- **The way back:** the user deletes the key in 額外結束鍵 and saves. The old job is back at once.
- Whether an extra key also types its own character is question 2 of the plan (proposed there: no).
- Enter cannot be typed in the field. It writes the code already, and its job does not change.
- **One row 結束鍵 (decided),** with all lists in its sheet.
- Mac, iPhone, iPad, Android and DIME 2 show the same labels and texts.

**Corrections to `extra-end-keys.md`:** that file is not changed here. Where it differs, this is valid:

| In the plan | Correct |
|---|---|
| Section 7, step 6, and question 3: a second row 額外結束鍵 | One row 結束鍵; 額外結束鍵 is a field in its sheet |
| Question 4: the Mac shows the new row for all methods, and the old row stays hidden for four | The one row is shown for all methods |
| Section 3: the keys of a table and of the user never mix | True for `extraendkey` only. `limeendkey` holds what the table brought or what the user typed, as today |
| Section 4, "Refused keys", section 7 step 1, and question 1: a key with a job is refused | No key is refused. A warning names the old job, and the key loses it while a code is typed. lime-core gives the old job, not a refusal. 注音 is no longer limited to `` ` `` |
| Section 4: a stored key that later has a job is ignored | It stays an end key |
| Section 8: `code_selection_wildcard_space_enter_are_refused` and `stored_key_that_gets_a_job_is_ignored` | Tests that such a key can be saved, ends the code, and has its old job back when it is removed |
| Section 9, point 1: keys with a job cannot be added | Gone |

**Still to settle with the typing code:**

- The extra key must be checked before the roots, the selection keys, the wildcards and the symbol keys of a method, while a code is typed.
- A code with no candidate stays, and the extra key does nothing (section 4 of the plan). If that key is a root, the user must correct the code with ⌫. This is acceptable, but it needs a test.
- On the Mac 注音, 倉頡, 大易 and 行列 do not read `limeendkey` today. The field is now shown there, so a key typed in it must work as on iPhone and Android. **Recommendation:** the Mac reads it for all methods. An empty field changes nothing.
- 更新 keeps `limeendkey` only for some tables today (section 5 of the plan). A user who cleared `,.` could get it back after 更新. **Recommendation:** 更新 keeps the value of the user here too.
- `endkey` is shown for every method, as decided. In LIME only 注音 on the Mac uses it; DIME 2 uses it for its tables. So 行列 shows `1234567890` and 速成 a to z, and these keys end no code in LIME.

#### The options

An indented row depends on the row above it. A row that does not apply is hidden, as in DIME 2, and its value is kept.

| Group | Row | Control | Default | Methods | Shown when |
|---|---|---|---|---|---|
| 電話鍵盤設定 | 自動上屏<br>輸入字根符合設定數則自動送出組字 | 無, 4碼 to 10碼 | 無 | 行列10 | always |
| 字根對應設定 | 數字字根對應<br>允許使用數字為輸入法字根 | switch | off | 自建 | the table has no `imkeys` |
| | 符號字根對應<br>允許使用符號為輸入法字根 | switch | off | 自建 | the table has no `imkeys` |
| 選字 | 二碼模式<br>輸入首碼和末碼就轉換。Enter 會學習送出的文字。 | switch | off | 大易 | always |
| | – 即時選字<br>持續顯示候選字。關閉時按 ↓ 開啟候選字。 | switch | on | 大易 | 二碼模式 on |
| | 重碼選字方式 | 手動選字, 聯想預選, 智慧選字 | 手動選字 | all | not 二碼模式 |
| | – 智慧選字保留長度 | 8 字, 16 字, 32 字, 64 字 | 注音 16 字, others 8 字 | all | 智慧選字 or 二碼模式 |
| | – 打字時同步組字 | switch | 行列40 on, others off | all | not 智慧選字, not 二碼模式, not 行列30 |
| | – 提示聯想字詞<br>列出常接在後面的字詞，並學習您的習慣。 | switch | on | all | not 智慧選字, not 二碼模式 |
| | – 反查輸入字根 | (無), the other installed methods | (無) | all | not 智慧選字, not 二碼模式 |
| | 字集查詢範圍<br>小範圍不列罕用字 | 注音: Big5 繁體中文, Unicode ExtA, Unicode ExtAB | Big5 繁體中文 | 注音 | always |
| | 字集查詢範圍 | 完整字集, Big5 繁體中文 | 完整字集 | 倉頡, 大易, 自建 † | always, also in 二碼模式 |
| | 字集查詢範圍 | 行列30 Big5 (繁體中文), 行列30 Unicode Ext-A, Ext-AB, Ext-A~D, Ext-A~J, 行列40 Big5 | 行列30 Unicode Ext-A | 行列 | always |
| | 輸出字元 | 不轉換, 繁轉簡 | 不轉換 | all | always, also in 二碼模式 |
| | 自建詞優先 † | switch | off | 注音, 倉頡, 大易, 行列, 自建 | not 二碼模式 |
| | 候選字提示音<br>顯示候選字視窗時發出提示音 | switch | off | 大易 | not 二碼模式 |
| 組字 | 鍵盤對應選擇 | 標準鍵盤, 倚天鍵盤 | 標準鍵盤 | 注音 | always |
| | 注音標點符號<br>按 Shift 搭配符號鍵輸入中文標點，按反引號（\`）開啟符號表。 | switch | on | 注音 | always |
| | 組字區最大長度 | number field, 1 to 20 | 倉頡 5, 大易 4, 自建 † 4 | 倉頡, 大易, 自建 † | not 二碼模式 |
| | 僅接受輸入特別碼 | switch | off | 行列 | not 行列40 |
| | 特別碼提示 | switch | on | 行列 | not 行列40 |
| | 打滿四碼自動上字 | switch | off | 行列 | 行列30 Big5 or 行列40 Big5 |
| | 以'鍵查詢自建詞庫 † | switch | off | 行列 | not 行列40; not 行列30 Big5 with 打滿四碼自動上字 |
| | 地址鍵輸入符號 | switch | off | 大易 | not 二碼模式 |
| | 滿碼自動上字 †<br>打滿碼表的最長字碼時自動查字。只有一個候選字時直接上字。 | switch | off | 自建 | always |
| | 錯誤組字時清除字根 | switch | on | all | not 二碼模式 |
| 按鍵 | 以方向鍵換頁 | switch | on | all | not 二碼模式 |
| | 以空白鍵換頁 | switch | 注音 on, others off | all | not 二碼模式 |
| | 空白鍵為第一選字鍵 † | switch | on | 自建 | always |
| | 九宮格數字鍵盤 | 數字鍵盤輸入數字符號, 數字鍵盤輸入字根, 僅用數字鍵盤輸入字根 | the first | all | not 二碼模式 |
| | Shift英數模式數字鍵行為 | CapsLock 關輸出符號, CapsLock 關輸出數字, 永遠輸出符號 | the first | all | not 二碼模式 |
| | Shift英數模式其他符號鍵行為 | CapsLock 關輸出基礎符號, CapsLock 關輸出上排符號, 永遠輸出上排符號 | the first | all | not 二碼模式 |

In 二碼模式 the groups 組字 and 按鍵 are empty and disappear. The 按鍵 group stays per method because its effect depends on which keys are codes of that method.

One small difference from DIME 2 stays as it is on the Mac now: 僅接受輸入特別碼 is hidden for 行列40 (DIME shows it without effect).

自建詞優先 is also for 注音. The settings window and the engine of DIME 2 have it for all five methods; only the README of DIME says that 注音 does not. 以'鍵查詢自建詞庫 is hidden for 行列40, because 行列40 always searches 自建詞庫.

#### 瀏覽 / 編輯資料表

Opens in the window. The title is the name of the method and 字根資料表, with ‹ at the left.

| Row | Control | Shown when |
|---|---|---|
| search, with 字根 / 文字 | search field, segmented control | always |
| columns 字根, 文字 | native table, loads more on scroll. Double-click opens 編輯資料列 | always |
| ＋, −, 編輯…, N 筆 | table footer. − asks first | − and 編輯… need a selected row |

主碼表 † has 載入… (注音, 倉頡, 大易, 行列, 自建). 行列擴充碼表 † opens to seven rows with 載入…: 特別碼碼表, 簡碼碼表, Unicode Ext. B 碼表, Unicode Ext. CD 碼表, Unicode Ext. E-J 碼表, 行列40碼表, 行列詞庫碼表. Both stay on the page of the method, below the table row.

#### 瀏覽 / 編輯自建詞庫 †

**Decided by the owner.** It has its own row in the group 字根資料表, directly under 瀏覽 / 編輯資料表, and opens in the same way with ‹ to go back. **Every input method has it**, each with its own entries: 注音, 倉頡, 大易, 行列, 行列10, 拼音 and all others, also imported ones and 自建. DIME 2 has it for all its five methods; LIME extends it to the methods that DIME does not have. Columns 輸入碼 and 詞彙, with the same search and footer as the other tables, and 匯出… and 匯入…（覆蓋現有內容）. A native table takes the place of the text editor of DIME, so a line cannot have a wrong format, and 儲存 is not needed. An input code that is too long or has a wrong key is refused in the sheet. The entries of all methods live in the one `lime.db`; there is no second file or store.

**Does it work for every method?** The two options stay as in DIME: 自建詞優先 for its five methods, 以'鍵查詢自建詞庫 for 行列. The other methods need neither: their entries come after those of the table, as in DIME with 自建詞優先 off. In two cases 自建詞庫 has no effect in DIME 2:

| Case | Why | Proposal |
|---|---|---|
| 行列30 Big5 with 打滿四碼自動上字 on, and 以'鍵查詢自建詞庫 left on | The option sends the search to the ' key, but this mode switches the ' key off. The option is hidden then, so the user cannot see why | Treat 以'鍵查詢自建詞庫 as off in this mode, and keep its value. Then 自建詞庫 is searched with the normal codes. It needs the same change in DIME |
| 大易 with 二碼模式 on | This mode takes only the first and the last key and does not read 自建詞庫, by design | Keep as in DIME. The row stays, because the entries are used again when 二碼模式 is off |

### 更新: a newer version of a table

**Decided by the owner for LIME 7.0.1, on Android, iPhone and Mac:** LIME reads `manifest.json` on GitHub, which has a version for each table. 更新 downloads the whole table and puts the records of the user back, as removing and adding the method does today. 版本 is the version of our table, and the former version text is 備註.

**版本 and 備註 (decided by the owner)**

| Row | Value | Edit | When it is shown |
|---|---|---|---|
| 版本 | Our `tableversion` in full: 2027.01.02.01. The last two digits count the publications of that day and are always shown; the second one is 2027.01.02.02 | No: no ›, grey value, can be selected and copied | Only if the table has a `tableversion`. An imported table without it and 自建 have no such row, and no — in its place |
| 備註 | The former text of 版本: the text of the publisher, for example array10a-v2023-1.0, or what the user types | Yes, ›, sheet 編輯備註 | Always, — if empty |

The stored field of 備註 stays `version` in the table `im`. Only its label changes, so the database and the files stay the same for DIME 2 and LIME.

The LIME 7 tables of 注音, 倉頡 and 行列 have a build name in this field today, for example `lime-core-cj-5-41ff4f3dcd-ec759057`, not a text of the publisher. The mockup shows these real values in 備註. The package can carry the text of the publisher instead. But the apps recognise an older table by this text today (`IMOlderTable` in `IMCatalog.swift`), so change it only after they use `tableversion`.

**Order in 輸入法資訊:** 名稱, 版本, the row with 更新, 備註, 結束鍵, 筆數. So the newer version is directly below the installed one, in the same form. In the download list 版本 has no row of its own: the grey line says 版本 2027.01.15.01 for the newer table, and an installed table without a newer one says only 已安裝.

**Placement (proposed)**

| Place | What it shows |
|---|---|
| **Page of the method: the one main place.** A row of its own in 輸入法資訊, directly under 版本 (under 名稱 if the table has no `tableversion`) and above 備註 | 有新版字根, a grey line, and 更新 at the right. Without a newer version there is no row |
| Sidebar: only a sign | A small dot after the name, in the accent colour (white on the selected row). No text. The tooltip and VoiceOver add 有新版字根. A method that is off has it too |
| 下載 / 匯入輸入法: a shortcut | The row of the installed method shows 有新版字根 and 更新 in place of 已安裝. It is the same action with the same state |

| State | Text in the row | Control | Dot |
|---|---|---|---|
| Available | 有新版字根 / 版本 2027.01.15.01。您加入的字和學習記錄會保留。 | 更新, starts at once | yes |
| Downloading | 正在下載。完成前，您可以繼續使用目前的字根表。 | progress bar, 取消 | yes |
| Installing | 正在安裝。您加入的字和學習記錄會保留。 | moving bar, no 取消 | yes |
| Done | 已更新 / 您加入的字和學習記錄都已保留。 | ✓. The row goes away when the user leaves the page; the list says 已安裝 | no |
| Failed | 無法更新。目前的字根表沒有改變。 (red) | 重試 | yes |

What these texts need from the program:

- The present table stays until the new one is complete, and a failure leaves it as it was.
- All records of the user come back: added, edited and removed rows, and the learning. If one kind cannot come back, the text must say so before the update.
- LIME compares only `tableversion` with `manifest.json`, never 備註. After 更新, 版本 shows the new value.
- The new table brings its own text for 備註. **Recommendation:** a 備註 that the user typed stays, as the other records of the user do.
- A table that is not in `manifest.json`, for example an imported one or 自建, has no dot and no 更新.
- Without a network there is no offer and no error.
- The note for an old 注音 table stays in the row: 新版沒有連打詞，改由智慧選字組詞.

**Where the control is in the present app code**

| | Page of the input method | Download list |
|---|---|---|
| iPhone and iPad | 輸入法資訊, directly under 版本, above 結束鍵: `TableUpdateView` in `IMDetailView.swift`, at the right of the row | `TableUpdateView` in place of 已安裝: `header` in `IMInstallView.swift` |
| Android | 輸入法資訊, directly under 版本, above 結束鍵: `row_update` with `btn_update` in `fragment_im_detail.xml`, shown by `showUpdate` in `ImDetailFragment.java` | `btn_update` in the head of the card: `item_im_family_card.xml`, `ImInstallFragment.java` |
| Mac | The same Swift views as the iPad | The same |

**版本 and 備註 on the phones:** the same order as on the Mac. The table above shows the present code; these are the changes:

- iPhone and iPad (`IMDetailView.swift`): a new 版本 row without › above `TableUpdateView`. The present 版本 button gets the label 備註 and moves below `TableUpdateView`; its sheet becomes 編輯備註.
- Android (`fragment_im_detail.xml`): a new 版本 row without the pencil above `row_update`. The present `row_version` gets the label 備註 and moves below `row_update`.

更新 itself stays in its place on the phones. New for all: 版本 from `tableversion`, 備註, the source of the version (`manifest.json` in place of the versions built into the app), 取消 during the download, the texts above, and 已更新. The list of input methods on the phones has no sign today; the same dot fits there.

**Look of the button (decided by the owner).** 更新 is the filled button in the accent colour with white text, on the page of the method and in the download list. 重試 takes its place after a failure and has the same look. 取消 is a standard button. The green is `#00833e` in light and dark.

**Change on the phones:** on iPhone, iPad and Android 更新 is a text button without a fill today; in both places it becomes a filled button (`.borderedProminent` on iPhone and iPad, the filled Material button on Android), with the same position and label.

**Labels.** 更新 and 取消 are words that DIME 2 uses too. DIME 2 has no label for a newer table. 有新版字根 is the present label on iPhone and Android and stays. DIME 2 says 碼表 (大易主碼表), and LIME says 字根 or 字根表; the rows that come from DIME keep 碼表.

**What DIME 2 does differently.** Its tables come with the installer in `lime.db`. lime-core brings the new rows into the database of the user in the background, and the learning stays. The settings show no version, mark or button. A table that the user loaded as a file is never replaced. This is another way of delivery for the same tables in the same database format, not a function that is switched off.

### 下載 / 匯入輸入法

- A search field and one list of the 15 families of the iPad.
- An installed family shows 已安裝, or 有新版字根 with 更新 (see 更新). It does not open.
- Another family opens and shows its versions (name, number of characters, size, 安裝), 還原已學習記錄 (switch, on, **M**) and 匯入檔案….
- All families are closed at first. Now all are open, which makes the long list of #453.
- During a download the button becomes a progress bar with 取消. An error shows below the row with 重試.
- The question 取代目前的字根表？ stays.

### 關聯字庫: all of LIME

Columns 詞彙 and 關聯字, search, ＋, −, 編輯…, N 筆. Then 匯出… (.limedb), 匯入… (.limedb, asks first), and 聯想詞彙表 † with 載入…. There is no 清除.

### 資料庫: all of LIME

| Row | Control | Text |
|---|---|---|
| 備份資料庫 | 備份… | 備份包含所有字根、關聯字及喜好設定。 Below the card: 備份檔沒有加密，任何取得檔案的人都能讀取內容。 |
| 還原資料庫 | 還原…, asks first | 可還原 LIME 或 DIME 的備份檔。 The question stays different for replace (LIME) and merge (DIME). If the methods in an old backup have different values of a common setting, each keeps its own, as after an upgrade. |
| 顯示安全備份 | 在 Finder 中顯示 | 還原前會先做安全備份，保留最近 3 份。 |

The result or the error of an action shows on the page and stays until the next action. 還原預設資料庫 is gone.

### 萊姆輸入法

| Row | Control | Shown when |
|---|---|---|
| Logo, version | text | always |
| 設定萊姆輸入法: three steps | state; a button at the next step | always; see Setup guide |
| 使用手冊, 原始碼, 版權說明 | 開啟…, opens the browser | always |

**版權說明 (decided by the owner)** has no page, no entry in the sidebar and no window of its own. As on iPhone and iPad, it is a link to <https://lime-ime.github.io/limeime/pages/license.html>. The window has no license text. The license files stay in the package, so they can also be read without a network.

**Before the link replaces the present window, the web page must be completed.** The Mac file has the full Yahoo! KeyKey notice and the notices of the crates for backup and restore. The web page only names Yahoo! KeyKey and 「Rust 套件（MIT License）」 in one line, and links to the full text in lime-core v0.2.0, which is older than the lime-core that LIME 7 uses. Add both notices to the page first, from the lime-core version in use.

## Rules for buttons and controls

1. **One button style:** the standard macOS push button, regular size, at the right end of its row. No capsules, no full-width buttons except 移除輸入法…, which has the form of the iPad, no floating button, no green text as a button.
2. **Primary (green):** at most one on a page, and only for the next needed step (the steps on 萊姆輸入法) or the default button of a sheet. **更新 is the exception (decided by the owner):** it is green wherever it appears, so the download list can have more than one. Never for a button that deletes data of the user.
3. **Destructive:** a standard button with red text. It always asks first, and 取消 is the default button.
4. **「…」** ends a title if the button opens a panel, a sheet, a question or another app. 更新, 安裝 and 選用萊姆輸入法 act at once and have none.
5. **Symbols without text** only for ＋ and − below a table, for ‹, and for 匯出… in the title bar, with a tooltip and a VoiceOver name.
6. **On/off** is a mini switch at the right. Only the switch of the whole method has the regular size. The shape in the sidebar is a picture of its state.
7. **A choice** is a pop-up button. A segmented control is only for 字根 / 文字.
8. **Text:** label at the left, one grey line below it only if the label is not enough. System text 13 pt, grey line 11 pt.
9. **Dependent rows** are directly below their parent and indented. They are hidden, not dimmed, as in DIME 2. A hidden value is kept. No row moves to another group.
10. **Colour:** the LIME green `#00833E` is the accent colour of the app. If the user has chosen an accent colour in macOS, that one is used. Badges are grey. Red, orange and green elsewhere only show a state, always with a symbol and a text.
11. **Keyboard and VoiceOver:** everything can be reached with Tab. Return presses the default button and Esc cancels. Each control has its label as its name.

## Old row to new place

| Old place | Row | New place | Change |
|---|---|---|---|
| Tab 設定 | 設定萊姆輸入法 (page) | 萊姆輸入法 › 設定萊姆輸入法 | Part of a page |
| | The three states and their buttons | 萊姆輸入法 › 設定萊姆輸入法 | Cards become three numbered steps |
| | 使用手冊, 原始碼 | 萊姆輸入法 | Chips become rows |
| | 版權說明 | 萊姆輸入法 | Opens the web page, not a second window |
| | Version | 萊姆輸入法 | Moved to the top |
| Tab 喜好設定 | 輸入法 (picker) | 喜好設定 › 使用中的輸入法; the sidebar for the options | Split and renamed: it did two things |
| | 此資料庫不含大易碼表。 | – | **Removed.** A missing method is in 下載 / 匯入輸入法 |
| 喜好設定 and method page | 二碼模式, 即時選字, 重碼選字方式, 智慧選字保留長度, 打字時同步組字, 提示聯想字詞, 反查輸入字根, 字集查詢範圍 | Method › 選字 | One place |
| | 鍵盤對應選擇, 注音標點符號, 組字區最大長度, 僅接受輸入特別碼, 特別碼提示, 打滿四碼自動上字, 地址鍵輸入符號, 錯誤組字時清除字根 | Method › 組字 | One place. 組字區最大長度: list becomes a number field, as in DIME |
| | 以方向鍵換頁, 以空白鍵換頁, 九宮格數字鍵盤, the two Shift英數模式 rows | Method › 按鍵 | One place |
| | 候選字提示音 | Method (大易) › 選字 | Moved from 聲音與通知: only 大易 has it |
| | 中英切換熱鍵, 在桌面模式顯示浮動中英切換視窗 | – | **Removed**, as decided (#470) |
| | 以 Shift 鍵切換中／英 | 喜好設定 | Common to all methods |
| | 輸出字元 | Method › 選字 | Stays for each method |
| | 預設輸入模式, 全半形輸入模式, 候選字包含表情符號, 錯誤提示音, 錯誤提示音顯示通知 | 喜好設定 | Common to all methods |
| | 橫向排列候選字, 預覽, 字型設定, 色彩模式, 色彩, 還原預設值 | 外觀設定 | Common to all methods. 預覽 at the top. 還原預設值 asks first |
| Tab 輸入法 | 已安裝的輸入法 | Sidebar | |
| | Switch of a method | Top of its page | The sidebar shows the state, not a control |
| | 關聯字庫 | Sidebar | |
| | ＋ (floating) | Sidebar › 下載 / 匯入輸入法 | |
| 下載 / 匯入輸入法 | Search, families, 安裝, 取消, 重試, 還原已學習記錄 | 下載 / 匯入輸入法 | Closed at first |
| | 匯入 .limedb, 匯入 .cin / .lime | 匯入檔案… | Two buttons become one: LIME already sees the type by the file name extension |
| | 更新 | Method › 輸入法資訊, below 版本 | The list has the same button, as now |
| | 關聯字庫: 匯入 .limedb | 關聯字庫 | Moved to the other functions of 關聯字庫 |
| Method page | 名稱, 版本, 結束鍵, 筆數 | Method › 輸入法資訊 | The text of 版本 is now 備註. 版本 shows our table version. 結束鍵 is there for every method, with 額外結束鍵 |
| | 瀏覽 / 編輯資料表 | Method › 字根資料表 | As now. The options move above it, as on the iPad |
| | 上頁, 下頁, 第 N 頁 | – | **Removed.** The table loads on scroll |
| | 電話鍵盤設定, 字根對應設定 | Method | As now |
| | 匯出 (icon) | Title bar, at the right | As now |
| | 移除輸入法 | Bottom of the page | As now |
| | 刪除時備份已學習記錄 | Method › 選項 | As now |
| 關聯字庫 | 名稱 | – | **Removed.** It is the page title and cannot be changed |
| | 筆數, 瀏覽 / 編輯, export | 關聯字庫 | On one page |
| | 清除 | – | Gone, as decided |
| Edit sheets | 確認新增 | 新增 | Renamed: shorter |
| | 刪除 inside the edit sheet | − below the table | One place for deletion |
| 資料庫 | 備份資料庫, 還原資料庫, 顯示安全備份 | 資料庫 | Large buttons become rows |
| | 還原後鍵盤將重新載入資料庫。 | – | **Removed.** It is about the phone |
| | 還原預設資料庫 | – | Gone, as decided |

## DIME 2 functions that the Mac does not have

They have a place in the design and a mark in the mockup. Each needs work in LIME before its row can be shown. A row that does nothing must not ship.

| DIME 2 | Place in LIME | Note |
|---|---|---|
| 自建詞庫: editor, 匯出, 匯入 | Method › 字根資料表 › 瀏覽 / 編輯自建詞庫 | In DIME it is a text file for each method. Here it should be rows of `lime.db` |
| 自建詞優先, 以'鍵查詢自建詞庫 | Method › options | Useful only with 自建詞庫 |
| 空白鍵為第一選字鍵, 滿碼自動上字; 組字區最大長度 and 字集查詢範圍 for 自建 | 自建 › options | Now a code of 自建 has at most 30 keys on the Mac, and no character set |
| 主碼表 › 載入 for an installed method | Method › 字根資料表 | Now: 移除輸入法, then import |
| 行列擴充碼表 | 行列 › 字根資料表 | `lime.db` has these tables. The 行列 download brings 簡碼, 特別碼 and 詞庫, but not Ext. B, CD, E-J or 行列40 |
| 聯想詞彙表 › 載入 | 關聯字庫 | DIME adds the list to the built-in one. The .limedb import of LIME replaces the built-in one |

DIME 2 rows that are not taken over: 中英切換熱鍵 and 在桌面模式顯示浮動中英切換視窗 (decided in #470).

iPad settings that stay off the Mac: 鍵盤外觀, 鍵盤回饋, 鍵盤佈局 and 鍵盤類型 set the software keyboard. The other 喜好設定 rows of the iPad have no such switch on the Mac today, and this design adds none.

## Open decisions for the owner

**1. Common to all of LIME, or for each method?** **Decided by the owner, agreed with DIME:** 11 of the 12 are common, in LIME and DIME 2. 輸出字元 stays for each method. No saved value is overwritten: see "When the methods have different values".
#470 stores the Shift switch for each method. That storage can stay; only the change must go to all methods.
**Still to confirm:** the display 各自不同 and its grey line, and the storage form with DIME.

**2. Which DIME 2 functions should the Mac get?** **Recommendation:** first 行列擴充碼表, because 字集查詢範圍 already offers ranges that need these tables; then the four 自建 options; then 自建詞庫 with its two options. 主碼表 and 聯想詞彙表 last, because there is another way or a similar import.

**3. How is 自建詞庫 stored?** Decided: every method has it, with its own row and editor, in the one `lime.db`. **Recommendation:** apart from the rows of the 字根資料表, because 自建詞優先 and 以'鍵查詢自建詞庫 need to know which entries are the user's. This needs an agreed form in lime-core for both programs.

**4. 版權說明 as a page or as a window?** Decided: neither. It is a link to the web page.

**5. 設定… in the input menu: which page?** **Recommendation:** the method in use the first time, then the last page.

**6. 行列 or 行列30?** The table is named 行列30, and the input menu says 行列. The page also has 行列40. **Recommendation:** 行列 in both, unless the user changes 名稱; then the changed name in both.

**7. The order of the sidebar above the section 關於?** **Recommendation:** as drawn.

**8. Uninstalling: `Remove.command` beside the installer package?** **Recommendation: yes.**

**9. 行列30 Big5 with 打滿四碼自動上字: treat 以'鍵查詢自建詞庫 as off?** **Recommendation: yes**, in LIME and DIME. Otherwise 自建詞庫 cannot be reached there.

**10. 更新 in its own row under 版本, a dot in the sidebar, and the same button in the download list?** **Recommendation: yes.** iPhone and Android have the button in these two places already.

## New words

These texts are in neither program today and need the approval of the owner:

- Pages and groups: 中英與全半形, 選字, 組字, 按鍵, 備份與還原 (from DIME), 安全備份, 關於
- Rows and buttons: 瀏覽 / 編輯自建詞庫, 返回, 使用中的輸入法, 從檔案匯入, 匯入檔案…, 在 Finder 中顯示, 匯出關聯字庫, and 已啟用 / 已停用 as the tooltip and VoiceOver text in the sidebar
- Common settings: 各自不同, 各輸入法的設定不同。選擇後會套用到所有輸入法。, 開啟 and 關閉 in that pop-up, and 並套用到所有輸入法。 in the question of 還原預設值
- Setup steps: 完成這三個步驟，就可以開始使用。
- 結束鍵: 字根表的結束鍵, 額外結束鍵, the line in the sheet, and the six warnings
- 備註 and 編輯備註: the former 版本 and 編輯版本
- 更新: the grey lines and 已更新 in the table of its states
- Help: 打開下方的開關，就可以使用這個輸入法。, 也可以從選單列的輸入法選單選擇。, 在輸入法選單中, 已停用，不在輸入法選單中, 可還原 LIME 或 DIME 的備份檔。

## Mockup

- Above the window: appearance (system, light, dark), common settings (same or different in the methods), the state of LIME in each step of the setup, and the design notes. Below it: LIME.app and the input menu, as the ways to the window. These controls are not part of the design.
- The sidebar, the tables with the way back, the sheets, the switches, the dependent rows, the preview, the search and the questions work. Files, downloads and the font panel only show a message.
- Good examples: 大易 with 二碼模式, 倉頡 with 智慧選字, 行列 with each 字集查詢範圍, 外觀設定 with 自訂.
- Rows of tables are samples.
- Checked in Chrome: all page types and all states of the setup in light and dark without a script error and without a network request. The dependencies of 大易, 倉頡 and 行列 give the rows of the table above. It was not checked in Safari or with VoiceOver.
