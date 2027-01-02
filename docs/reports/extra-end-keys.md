# Extra end keys (額外結束鍵), 7.0.1: feature plan

Plan only. No source was changed and no test was run. Marks: **[owner]** decided, **[agreed]** accepted by DIME, **[proposed]** not decided, **[exists]** in the code, **[build]** to do.

## 1. Decisions

- **[owner]** In 7.0.1. All input methods are equal: extra end keys work the same way on every one.
- **[owner]** They add to the built-in rules of a method and replace none.
- **[agreed]** An added key acts only while a code is typed, and never reorders candidates.
- **[owner]** No key is refused as an extra end key. An added key takes over from its old job. A warning says so and does not block.
- **[owner]** `limeendkey` stays editable as today. The Mac reads it for all methods. 更新 keeps the user's value.
- **[agreed]** Extra keys need their own list: DIME's end key list holds 15 keys, and 行列40 uses 14.

## 2. Today [exists]

Two `im` rows: `endkey` (from `%endkey`) and `limeendkey` (from `%limeendkey` / `@limeendkey@`, or typed by the user in 結束鍵).

| Program | Reads | What the key does |
|---|---|---|
| lime-core | Passes `name`, `selkey`, `endkey`, `imkeys`, `imkeynames` to desktop programs | No `limeendkey`. 連打 (phones) needs no end key |
| Android | `limeendkey`, every table | A code key (in `imkeys`) joins the code and ends it. Another key commits the code, then is typed. With no code, it is composed and committed at once |
| iPhone | Same | Same |
| Mac | `limeendkey` only outside 注音, 行列, 倉頡, 大易. `endkey` only for 注音 (default `3467`) | `limeendkey`: as Android. 注音 `endkey`: the tone converts |
| DIME 2 | `endkey` only, from the table | Only while a code is typed. A code key joins and converts; another converts and is not typed |

DIME 2 was read at branch `jrywu/dime-2.0`, `759b457` (`KeyProcesser.cpp` `isEndComposingKey`). Not run.

結束鍵 (`limeendkey`) is shown for every table on Android and iPhone. The Mac hides it for 注音, 行列, 倉頡 and 大易.

Shipped values: `endkey`: 注音 `3467'[]\=<>?:"{}|~!@#$%^&*()_+`, 行列 `1234567890`, 速成 `a`–`z`, `dayiuni` `'`; DIME's 行列40 `'[]-="{}_?:!()`. `limeendkey`: `,.` in `array10.limedb`, `scj.limedb` and `hahacj.limedb`. Android and iPhone do nothing with `endkey` when typing.

## 3. Storage

**[proposed]** A new `im` row for each table: `title = 'extraendkey'`, the keys in `desc`. One row for all methods and all programs, in the shared `lime.db`. No schema change. `endkey` and `limeendkey` stay as they are. Space is stored as a space and Enter as a newline, so the value is never trimmed (`updateIMMetadataField` trims today). If a key is in both `limeendkey` and `extraendkey`, `extraendkey` wins **[proposed]**.

## 4. Behaviour

For a key in `extraendkey`, the same on every method and platform:

| State | Result |
|---|---|
| No code typed, or English mode | The key does what it does without this feature |
| Code typed | **[owner]** The key does not do its old job. The code ends, and the candidate that Space would take is committed **[proposed]** |
| Code with no candidate | The code stays; the key is ignored **[proposed]** |
| The key itself | Not typed, as in DIME **[proposed]**, see question 1 |

Candidates and their order are those of the code without the key.

### Precedence **[owner]**, places **[proposed]**

While a code is typed, the `extraendkey` test comes before every other use of the key. With no code, the key keeps its old job, so it can still start a code, pick a related word or switch a page.

| Old job | Takes over means | 
|---|---|
| Root (code key), 注音 tone | The key does not join the code. The code ends as it stands; for 注音, without that tone |
| Selection key | It selects nothing by place. It commits what Space would take |
| Wildcard `*`, `?` | It cannot be typed into a code |
| Space | No first tone, no page turn: the code ends and is committed |
| Enter | No raw code and no new line: the code ends and is committed |

| Program | Where the test goes **[build]** |
|---|---|
| Android | At the top of the character handling in `onKey`, before `handleEndkeyCommit`, the Space and Enter branch and `handleSelkey` (in `handleCharacter`). Hardware keys: also in `onKeyDown` and `onKeyUp`, where Enter picks a candidate without `onKey`; Space and characters reach `onKey` through `translateKeyDown`. Shift, Ctrl or Alt with Space still switch 中英 |
| iPhone | Before the `switch` of `onKey`, which now takes Space and Enter before `handleLimeEndkeyCommit`. The keyboard extension gets no hardware keys |
| Mac | In `Document`, when a code is typed, before the candidate-list block (selection keys, Space, Return), the Space and Return cases, and `character()` (symbol keys, 行列 symbol digits, wildcard) |
| DIME 2 | Near the top of `IsVirtualKeyNeed` (`KeyProcesser.cpp`), before the Space and Return cases, the candidate keys, the selection keys (`IsKeystrokeRange`), the wildcard and `IsVirtualKeyKeystrokeComposition`. Today `isEndComposingKey` is reached after all of them |

Soft keys that are not characters (Backspace, Shift, page switches) and Esc or arrows are not in the list **[proposed]**, see question 3.

### Warning **[owner]**

When the list is saved, each key that has a job is named with that job, for example 「Space 原為一聲；設為結束鍵後，打碼時不再有原功能。」 The user can save anyway. Jobs: code key (in `imkeys` or in a code), selection key (`selkey`, digits; Mac `'[]-\"{}_|` for 大易 and 二碼; Android hardware `` ` `` as selection prefix), wildcard, Space, Enter.

### Keys with no job (no warning)

Worked out from `imkeys`, `selkey` and the codes of the shipped files. For codes of one character only, the key counts as free (it types a punctuation mark), except where `imkeys` lists it.

| Method (file) | Free punctuation and digits |
|---|---|
| 注音 (`phonetic`, `phoneticbig5`) | `` ` `` only |
| 倉頡 (`cj`, `cj5`, `cjbig5`, `cjhk`), 快倉 `ecj` | ``!"#$%&'()+,-./:;<=>@[\]^_`{\|}~`` |
| 速成 (`scj`) | The same, and `0` |
| `hahacj` | The same, and `1` |
| 行列 (`array`) | ``!"#$%&'()+-:<=>@[\]^_`{\|}~``; 行列30 also loses `'` where it is a code key |
| 行列40 | ``#$%&+<>@\^`\|~`` |
| 行列10 (`array10`) | ``!"#$%&'()+,-./:;<=>@[\]^_`{\|}~`` and letters |
| 大易 (`dayi.zip`) | ``!"#$%&'()+-:<=>@[\]^_`{\|}~``; on a Mac ``!#$%&()+:<=>@^`\|~`` |
| 大易 (`dayiuni.zip`) | None |
| `ez` | `#%@` |
| `wb` | ``!"#$%&'()+-:;<=>@[\]^_`{\|}~`` |
| `hs` | ``!"#$%&()+:<>@^_`{\|}~`` |
| `pinyin` | ``!"#$%&'()+,-./:;<=>@[\]^_`{\|}~`` |
| `tricode` | ``!"#$%&()+-:<=>@[\]^_`{\|}~`` |
| 自建 and imported tables | Computed from the table by the same rule |

Letters are code keys except in 行列10. Whether each free key can be typed on each soft keyboard, without ending the code first, was not checked.

## 5. Update, backup, restore

| Case | Today for `limeendkey` [exists] | `extraendkey` [build] |
|---|---|---|
| 更新 or reload of a table | `limeendkey` is kept only for a supplied table whose file has `old_rows` (Android `SharedTables.Kept`, iPhone and Mac `rowsOfUser`) | **[owner]** `limeendkey`, and `extraendkey`, are kept for **every** table: read before the `im` rows are deleted, written after |
| Removing a table | Its `im` rows go | Goes too; 更新 in `db-upgrade-plan.md` (remove and add) must carry it |
| Backup and restore | In `lime.db` | The same; a restore gives the keys of the backup |
| LIME 6 backup restored | Its `limeendkey` works | No list |
| `.lime` / `.cin` export | Written | Not written **[proposed]** |
| `.limedb` export and import | `im` rows | Carried **[proposed]**, to test |
| Sync with another device | Settings are not merged | Not merged |

## 6. LIME 6 effect

None on LIME 6 itself: it never reads `extraendkey`, and `limeendkey` keeps its meaning. A LIME 7 `.limedb` imported into LIME 6 would carry an unknown row; LIME 6 on iPhone could read it as the table's name row (`getAllImConfigs` lists the titles it knows); not tested. Going back to LIME 6 is not supported **[owner]**.

## 7. Build steps

1. lime-core: add `extraendkey` to the `im` values it passes on (`reader.rs`, headers), and one function that names a key's old job, so all programs warn alike.
2. Android: read and cache the row; handle it as in section 4, on soft and hardware keyboards.
3. iPhone: the same; put the value into `im.json` for the keyboard. Add `extraendkey` to the known titles in `getAllImConfigs` (`LimeDB.swift`), or the row counts as an input method's own row.
4. Mac: read `extraendkey` and **[owner]** `limeendkey` for all methods in `Keyboard` (remove the `followsLime` condition), handle them in `Document`, also in 智慧選字 and 二碼. Show the 結束鍵 row for all methods.
5. DIME 2: its own list beside `_pEndkey`, without the 15-key limit.
6. Settings on Android, iPhone, Mac and DIME: a 額外結束鍵 row for every table **[proposed]**, with the warning. The 結束鍵 row stays editable as today.
7. Update paths: keep both rows (section 5).

## 8. Tests

| Test | Proves |
|---|---|
| `extra_end_key_commits_what_space_commits` (each method) | One behaviour, no reordering |
| `extra_end_key_idle_types_as_before` | Only while a code is typed |
| `extra_end_key_not_in_english` | English mode |
| `extra_key_takes_over_root_tone_selection_wildcard` | Precedence, each method and mode |
| `extra_space_and_enter_take_over` | Soft and hardware keys |
| `extra_key_keeps_old_job_with_no_code` | Idle keys |
| `warning_names_the_job_and_allows_save` | Warning |
| `space_and_newline_survive_save_update_restore` | Not trimmed |
| `mac_reads_limeendkey_for_all_methods` | Four methods added |
| `builtin_end_keys_unchanged` | 注音 tones, 行列40, `,.` of the shipped tables |
| `extra_list_longer_than_15` | DIME |
| `update_reload_keep_both_end_key_rows` (supplied, imported, 自建) | Section 5 |
| `restore_and_limedb_import_carry_extra_keys` | Section 5 |
| `iphone_keyboard_gets_the_row` | `im.json` |

## 9. Features off, hidden or limited

No key is refused. By the user's choice, after a warning:

1. While a code is typed, an added key loses its old job (root, tone, selection, wildcard, Space or Enter). A code that needs that key cannot be typed until the key is removed from the list.
2. Extra keys do nothing while no code is typed.

One change of present behaviour: on a Mac, a stored `limeendkey` of 注音, 行列, 倉頡 or 大易 starts to act **[owner]**.

## 10. Questions for the owner

| # | Question | Recommendation |
|---|---|---|
| 1 | Is the extra key typed after the word? LIME types a `limeendkey` key; DIME does not type an end key | Not typed, on every program. It only ends the code |
| 2 | A second row 額外結束鍵, or the extra keys in the 結束鍵 row? | Second row: the table's keys and the user's stay apart |
| 3 | 「No key is refused」: also Backspace, Esc, Tab and arrow keys? | No: the list holds characters, Space and Enter. These others edit or leave the code |
