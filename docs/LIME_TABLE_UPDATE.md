# Table versions and updates

Design only. Nothing here is built. **[owner]** = said by the owner. **[proposed]** = not decided. **[exists]** = in the code of `lime7`.

## 1. Decided

- **[owner]** One engine (lime-core) and one `lime.db` format on all platforms.
- **[owner]** Each device downloads its input tables from GitHub. **The daily sync does not carry them.** A table that the user imported is the exception (`LIME_MERGE_SYNC.md`, section 2). The shared design of backup, restore and sync is `docs/DESIGN_MERGE_SYNC.md` in lime-core; the LIME parts are `LIME_MERGE_SYNC.md` (branch `jrywu/docs-merge-sync`).
- **[proposed]** A restore and a new device download the listed tables at their latest version and then apply the user's rows. So published tables stay on GitHub.
- **[owner]** Each input table gets incremental updates, not only 三碼 and 行列.
- **[owner]** The base is the full table on `master`, with one upgrade package that is a diff against it.
- **[owner]** The model is the firmware update of Zigbee. A package has two version codes:
  - **Offer code:** decides if a table gets the package. `0xFFFFFFFF` means all versions.
  - **Table version:** what the table reports after the update. It can differ from the offer code. It is always a real number, never `0xFFFFFFFF`. A diff package has it in its `manifest.json`; a full table package has it in its database (**Before the LIME 7 release**). LIME writes it into `lime.db` in the same transaction as the rows.
- **[owner]** A table without a valid version code is legacy and is always upgraded. If its data did not change, this first upgrade can be only the schema or the version code.
- **[owner]** 大易 never changes, so it gets no data updates.
- **[owner]** The user's own words, edits, deletions and learning stay.

## Scope: one input method

**[owner]** The design is about each input method (IM) database inside `lime.db`. The same place and the same download as today's install are used: one file for each input method, on GitHub.

**My reading of the owner's words**, to be confirmed:

- Each input method has its own version code, stored in `lime.db` with its table. There is no copy of it elsewhere on the device.
- One package upgrades one input method.
- An upgrade never replaces or upgrades `lime.db` as a whole. It leaves the other input methods, the language model and the learning alone.
- A schema change in a first upgrade is limited to what that input method needs. The version codes need none: they are rows of `im`. **One addition is for all tables at once:** the column `userversion` and the new base scores (section 6). It comes with a normal database upgrade (section 6), not with a package.

## Base version and user version

**[owner]** (January 1, 2027) Each table has a user version on top of its base version. When the user adds a record, the user version goes up by one.

| Code | Row of `im` | Goes up when |
|---|---|---|
| Base version | `tableversion` | The table is installed or upgraded |
| User version | `tableuserversion` | The user adds a record by hand. **[proposed]** An edit and a removal by hand count too |

- User version 0: the user changed nothing, so an upgrade can replace the rows of the table without a question.
- User version above 0: an upgrade changes the base and then puts the user's changes on top again. 倉頡 goes from base 5, user 3 to base 6, user 3.
- The code says that the user changed something, not what. The rows say what, with `basescore` and `userversion` (section 6).
- A table without the row `tableuserversion` comes from before this design. It is converted once (section 5).
- The user version counts on one device. Two devices can have the same number with different changes, so the sync never compares it between devices.
- An import, a download, an upgrade, a merge and the learning of LIME do not change it.

## 2. Version codes **[proposed]**

- A valid code is a whole number from 1 to 4294967294, for example `2026122601` (date and a number of that day). It only grows. Anything else is legacy.
- LIME stores two rows of the table `im` for each table: `tableversion` and `tablepackage` (the SHA-256 of the last applied package). No schema change. The rows travel with the table.
- The text 版本 on the page of an input method stays a text. The user can edit it, so it is not the version code.

| The table | Gets the package |
|---|---|
| Has no valid code | Yes |
| The offer code is `0xFFFFFFFF` | Yes, unless this package is the last applied one |
| Its version is lower than the offer code | Yes |
| Else | No |

**[proposed]** A forced package is never applied if its table version is lower than the installed code.

The remembered checksum stops a forced package from coming back. If the offer code is not forced, the table version must be at least the offer code, or the same package would be offered again.

A table is updated only if its `source` is one of the supplied tables. A table that the user made is never touched.

### Version texts today

None of these is a valid code, so **each installed table is legacy at first**. No `.zip` package has a version text, and no table package has a `manifest.json`.

| Package in `Database/` (`origin/master`) | `version` in `im` |
|---|---|
| `array.limedb` | `ar30reg-v2026-1.11` |
| `array10.limedb` | `array10a-v2023-1.0` |
| `cj.limedb` | `lime-core-cj-small-6-41ff4f3dcd-model-36a4ebf5-lime` |
| `cj5.limedb` | `lime-core-cj5-small-6-c9b64e7795-model-36a4ebf5-lime` |
| `cjbig5.limedb` | `lime-core-cj-big5-7-41ff4f3dcd-model-36a4ebf5-lime` |
| `cjhk.limedb` | `lime-core-cj-hkscs-8-41ff4f3dcd-model-36a4ebf5-lime` |
| `hahacj.limedb` | `20260723_082459` |
| `phonetic.limedb` | `lime-core-phonetic-3-40785d152c-full-model-36a4ebf5-lime` |
| `scj.limedb` | `scj2000-v6.6.2-20090505` |
| `tricode.limedb` | `v.20261226.1` |
| `ez.limedb`, all `.zip` packages | none |

| `Database/lime7/` (branch `lime7`) | `version` in `im` |
|---|---|
| `array.limedb` | `lime-core-array-15b9a5edd166434d` |
| `cj.limedb` | `lime-core-cj-5-41ff4f3dcd-ec759057` |
| `phonetic.limedb` | `lime-core-phonetic-35b041c2a1da9ff2` |

## 3. The diff package and its manifest

**[proposed]** A diff package is a `.limedb` ZIP file with `manifest.json` and `diff.db`. It extends the manifest of the backup package of lime-core (`package.rs`, format 2) **[exists]**: a new `kind`, and new fields for each table. The present `version` of a table is a text, so the codes get their own names.

```json
{
  "format": 2,
  "kind": "table-update",
  "product": "LIME",
  "created": "2026-12-28T00:00:00Z",
  "database": { "path": "diff.db", "schema": "table-diff", "version": 1 },
  "tables": {
    "array": {
      "offer": 2026122801,
      "table_version": 2026122801,
      "version": "ar30reg-v2026-1.12",
      "base": { "table_version": 2026120101, "rows": 32851, "rows_sha256": "…" },
      "rows": 32870,
      "rows_sha256": "…",
      "codes_changed": 31
    }
  },
  "files": [
    { "path": "diff.db", "role": "database", "size": 4096, "sha256": "…" },
    { "path": "LICENSE.txt", "role": "license", "size": 1200, "sha256": "…" }
  ]
}
```

**[proposed]** `rows_sha256` is the SHA-256 of the lines of code, word and `basescore` of the official rows, code by code, with the rows of each code **in the order that the user sees** (the supplied order, without the user's picks). A diff package has the license files that its table needs, as files only. **A full table package never has them, or a `manifest.json`:** see **Before the LIME 7 release**. **[proposed]** `tables` has one entry, because a package upgrades one input method. An older LIME refuses this `kind`.

## 4. Diff or full table **[proposed]**

The diff is only the short way. The full table and the diff are two ways of the same upgrade action, with the same two codes. The user sees no difference.

| The installed table | Takes |
|---|---|
| Has a valid code, not lower than `base.table_version` | The diff |
| Is legacy, and its rows are those of the base (section 5) | The diff |
| Any other table of LIME | The full table |
| Is a user table with the name of a LIME table, and the user taps 更新 | The full table with `old_rows` |

The owner's rule stays: a table without a valid code is always upgraded. A full table has its table version in its database and in the index; its offer code is in the index.

- There is one diff for each table, always from the full table on `master`.
- **The unit of the diff is one code.** For each code that any release since that full table changed, the package has the complete ordered list of its official rows. An empty list removes the code's official rows. So no rule for `_id` is needed, the diff works from each version since the base, and a second application changes nothing.
- The user's rows in such a code keep their place.
- **After each update the official rows are compared with `rows_sha256` in the same transaction.** If they differ, the update is rolled back, and lime-core answers that the full table is needed (section 10).
- The check leaves out the rows that the user added. A row of the table that the user removed counts with its former score (section 6).
- An update keeps the user's scores and the model.
- When a diff is too big, over half the size of the full table, a new full table goes to `master`.

## 5. Tables from before LIME 7

**[owner]** (January 1, 2027) A table without a version can have changes of the user, and one changed word changes the checksum. So the checksum can only say if a table is an untouched one of LIME. **A table that does not match is a user table.** LIME does not guess which version it was.

LIME 7 converts each table once:

| The table | Becomes |
|---|---|
| Its rows are those of a known release | A LIME table. It gets the version code and is upgraded as any other |
| Its rows are not those of any known release | A user table. Nothing in it changes. It syncs as a file of its own (`LIME_MERGE_SYNC.md`, section 2) |

- This check uses only code and word, sorted, and no score, because picks change scores **[proposed]**. It is not `rows_sha256`, which also has the order.
- **[owner]** On Android, rows with an empty `basescore` are left out of the check. They are the user's: no present package of LIME has such a row in its main table (counted on January 1, 2027, in all packages of `master` and `lime7`). So a LIME table with only added words or learned phrases is still found. Its added rows become user records (section 6).
- On the iPhone an added word has `basescore` 0, as many rows of LIME, so this is not possible there.
- **[owner]** All rows that are in the table at the conversion, except the user records above, get a `basescore` above 0, in the same order as before. So in a user table too, a word that is added later can be told apart.
- **Many tables will become user tables**, because LIME 6 also saves learned phrases in the input table. They get no corrections by themselves.
- **[owner]** So a user table with the name of a LIME table, for example 倉頡, still offers 更新. Nothing changes before the user taps it. Then the user gets the LIME table, by the rules below.
- **[proposed]** The conversion is no decision of the user. A table that became a user table in this way never replaces the table of another device in the sync.
- **[to build]** Each app or package needs the checksums of the known releases.

### 更新 on a user table with the name of a LIME table

| The row is | It is | Action |
|---|---|---|
| In the new table | Official | Set to the new state |
| Only in an older release | An old official row | Removed |
| In neither | The user's | Kept as a user record |

This is what LIME 7 does today for 倉頡, 注音 and 行列: the file has a table `old_rows`, made by `scripts/list_old_rows.py` from the git history **[exists]** (branch `lime7-table-downloads` and `lime7`). The script lists only these three tables. Each other table needs the same list.

Different versions of each file in the git history of `master` and `lime7` (some can differ only in packing):

| Table | `.zip` | `.limedb` | Table | `.zip` | `.limedb` |
|---|---|---|---|---|---|
| array (and `lime7/` 1) | 4 | 5 | hs, hs1, hs2, hs3 | 6, 2, 2, 2 | 0 |
| array10 | 4 | 3 | phonetic (and `lime7/` 1) | 3 | 1 |
| cj (and `lime7/` 1) | 5 | 1 | phoneticbig5, complete, completebig5 | 1, 3, 1 | 0 |
| cj5 | 3 | 1 | pinyin, pinyingb | 3, 3 | 0 |
| cjbig5, cjhk | 1, 5 | 1, 1 | scj | 3 | 1 |
| dayi, dayiuni, dayiunip | 3, 3, 3 | 0 | tricode | 0 | 7 |
| ecj, ecjhk | 6, 5 | 0 | wb | 3 | 0 |
| ez | 3 | 3 | hahacj | 0 | 4 |

**What cannot be known:**

- An official row that the user deleted looks like a row that the user never had, so it comes back with 更新.
- A row that the user added and that an old release also had is taken as official.
- Releases that were never committed to git are unknown, so their rows look like the user's.

## 6. The rows of the user

**Today [exists]:** a table row has `code`, `word`, `score` and `basescore`, and nothing marks a row of the user. A word that the user adds gets an empty `basescore` on Android and 0 on the iPhone. An edit keeps the old one, and a delete leaves no record. Many rows of LIME have 0 too, and 1,143 rows of `Database/lime7/cj.limedb` have -1. `related` has `pair_decision` for removals; input tables have nothing.

**[owner]** (January 1, 2027) Two columns, each for one question:

| Column | Question | Values |
|---|---|---|
| `basescore` | Whose row is it? | Above 0: from the table. 0 or empty: added by the user. Below 0: removed by the user |
| `userversion` (new) | When did it change on this device? | The user version of the table at that change. Empty: not changed here |

- **[owner]** All tables of LIME 7 are written again, so that each row of LIME has a `basescore` above 0.
- A removed row stays as a mark and is never shown. **[proposed]** It gets its former score as a negative number, so an undo and the check of `rows_sha256` still have its place. A removed word of the user gets -1.
- An edit is a removal and an addition: the row of the table becomes negative, and a new row gets 0. Both get the new user version.
- A row that comes from another device has an empty `userversion` here, so it is not sent back.
- The next sync sends only the rows with a `userversion` above that of the last upload. So a user table of many thousand rows is uploaded once, and then only its changes.
- User records that the conversion finds (section 5) get `userversion` 1, so the first sync sends them.
- If the user imports a newer file of an own table, that file is the new base.
- **[owner]** The language model (`ngram`) gets the same column `userversion`, for the same question. Who made a row is known there already: a learned row has a `userscore` above 0, and `customorder` says that the user added, removed or replaced it. lime-core defines how the column is added, because an older program refuses a file with a higher `ngram` version **[open for lime-core]**.

**The order of the candidates must not change [to build]:**

- lime-core shows a single character with a `basescore` above 0 before the phrases of its code, and one with 0 after them (`table.rs:24`). Smart input uses no word below 2 (`ImportScores`). If only each 0 became 1, this order would change.
- **[proposed]** All scores of a table go up by the same number, and each rule that compares with a fixed number goes up with them. For 倉頡, 注音 and 行列 of LIME 7 such a step keeps the order by `basescore` within each code (computed on the files). The rule for single characters is not tested yet.
- An import of a `.cin`, `.lime` or `.limedb` writes no 0 and no empty value any more. Today it can.
- LIME 6 sorts by the same rule and downloads 18 of the same files. **[proposed]** So the files of LIME 6 keep their scores, and the new ones are in `Database/lime7/`.

**Rules:**

- The marks are on the rows, so they go with the table into a backup and a `.limedb`.
- Each search, each list, each count and each export as text leaves out the rows below 0. One missed place would bring a removed word back, so each of them has a test.
- An upgrade changes only rows of the table. It adds no row if the user has one with the same code and word, also a removed one.
- The column comes with the normal database upgrade. LIME 6 reads the columns by name and ignores a new one **[exists]**. If a user goes back to LIME 6, removed words are shown again there.
- lime-core owns the schema, and dime must agree. The row and the new user version of the table are written in one transaction.
- Only **a single action on one row** makes a user record. An import, a download, an update or a merge makes none.
- On one device the later user version wins. Between devices the rules of the daily sync decide (`LIME_MERGE_SYNC.md`, section 4). No clock is used.
- **[owner]** These rows sync in the same way as the learned rows of the language model: bridge, merge, `outbound.db` and `main.db`. A backup has them in the table. For edits from before the record exists, deleted rows cannot be found.
- An update never changes a row against these marks.
- A removed or installed input method has its own record, `table_decision`. It stays separate. **Code:** it is in lime-core `9c17584` (`table_decision.rs`, `lime_table_decide`); the daily sync file carries it (lime-core `876940c`), and LIME does not call it yet. A removal there keeps the learned words and the `@#table/code` places.
- **[open]** A new rule that is not in any code: an explicit removal of an input method ends the row records that are older than its time in `table_decision`, so a new installation starts clean, except if the user restores the saved learning with 還原已學習記錄.

**[owner]** The new column comes with a normal database upgrade. LIME has that upgrade today, and no other one is designed: `PRAGMA user_version` 105 with `onUpgrade` on Android (`LimeDB.java:158`, `706`), `upgradeIfNeeded` on the iPhone (`LimeDB.swift:283-365`), and the common schema upgrade of lime-core (`common.rs` `upgrade`) **[exists]**.

- An older backup is upgraded on the private copy with it, then merged. The merge does not do this today (`LIME_MERGE_SYNC.md`).
- An app cannot upgrade a newer version. lime-core refuses it (`check.rs:16-30`) **[exists]**. The file stays unchanged, typing and learning go on, and the page says that LIME needs an update.

## 7. 大易

大易 gets the version code once, with a package that changes no row, also if the table is not that of the base. It takes no full table. After that there is no package for it.

## 8. Storage on GitHub

**[owner]** The upgrade uses the same place and download as the present install: the full table of each input method in `Database/` on `master`, with its diff package beside it. No other service.

**Today [exists]:**

| | Address | Code |
|---|---|---|
| Android | `https://github.com/lime-ime/limeime/raw/` + `TABLE_BRANCH` + `/Database/<file>` | `DATABASE_CLOUD_URL_BASED` in `LIME.java`; `SetupImController.downloadAndImportZippedDb`; `LIMEUtilities.downloadRemoteFile` |
| iPhone | `https://github.com/lime-ime/limeime/raw/` + `tableBranch` + `/Database/<file>` | `downloadURL` in `IMCatalog.swift`; `IMStoreView.download` |

The branch is `master`, and `lime7` for the LIME 7 test build (`build.gradle`, `LIME_TABLE_BRANCH`). The LIME 7 files of 倉頡, 注音 and 行列 are in `Database/lime7/`.

**[proposed]** Beside each full table, under the same branch and base address:

- `<name>.update.limedb`: the diff package, for example `Database/tricode.update.limedb` or `Database/lime7/array.update.limedb`. Each full-table file has its own, also each 倉頡 variant.
- `<name>.update.previous.limedb`: the diff before it.
- `Database/update-index.json`: for each full-table file its offer code, table version, base, and the size and SHA-256 of the full table and the diff. A full table that has `old_rows` must still load in LIME 6; this is checked before publication. lime-core decides from it without a download of the packages (proposed, section 10). If it differs from the manifest of a diff package, the manifest counts.
- The full tables keep their places and names, so **the links of LIME 6 do not change**.

The version codes are in the manifest of a diff package, in the database of a full table (table version), and in the index. The code of an installed table is only in `lime.db`.

**Checks before publication [proposed]:** the full table plus the diff equals the new table, rows and order; a second application changes nothing; each earlier release can be upgraded; the codes follow section 2; **a diff package whose manifest differs from the index, or a full table whose `tableversion` differs from it, is refused**. A full table package has exactly one file. The check also lists **each existing candidate that changes its place**. The owner approves this list before publication.

**Way back [proposed]:** to go back, publish the rows of the previous diff again with a higher code.

## 9. The user

**Today [exists]:** for 倉頡, 注音 and 行列, LIME 7 shows 有新版字根 and 更新, and downloads the whole table. The versions are built into the app. The code: `SetupImController.updateTable` and `SharedTables.java` (Android), `IMStoreView.update` and `IMOlderTable` in `IMCatalog.swift` (iPhone). Learned words and the user's settings stay.

**[owner]** The user can turn on automatic upgrade for each input method. LIME then checks and updates when it does the daily sync.

- One switch for each input method, **off by default**. Its label is not approved.
- Without the switch, the daily run only checks, and 更新碼表 shows that an upgrade is there. The update then runs on a tap.
- 更新碼表 is on the page of the input method and in the download list, with 有新版字根 when the index offers a package.
- **The keyboard never checks and never downloads.**

**[proposed]**

- With the sync off and each switch off there is no daily run. LIME then checks when the user opens the page of an input method or the download list.
- **The daily run upgrades the tables first and then syncs.** The sync file has no table rows.
- If the sync is off but a switch is on, the same daily run still does the table check.
- **A failed upgrade never stops the sync.** The old table stays, and the next run tries again.
- **[proposed]** The switch is a setting of the phone group. Settings sync phone to phone (**[owner]**).
- An upgrade runs in one transaction. The app fetches with the present download code; lime-core applies (proposed, section 10). The present learning and settings steps stay.
- **A table is not changed while the user composes with it.** The change waits until the composition ends.
- **iPhone:** the app downloads and upgrades its database, never the keyboard. Then it marks the table as replaced (`DBServer.markTableReplaced`) and publishes (`ColdPublisher`). The keyboard copies the table when it opens (`TableSyncEngine.applyFencedTable`) **[exists]**. That copy keeps waiting row learning of `related` only, so it must keep it for input tables too **[to build]**. iOS does not promise a daily run.
- **Android:** the daily job of the sync does the run. The keyboard reads the new table after its caches are cleared.
- Without a network there is no offer and no error.

## 10. Sync and DIME **[proposed]**

The sync file carries no official row. **[proposed]** It lists each input method with its version code. Each device upgrades its own tables.

**[owner]** (told by dime, 2026-12-28) **DIME 2.0** gets the download of input tables from GitHub, and its release waits for it. DIME never downloads the Windows 大易 table and does not take the 大易 tables of LIME.

**DIME** uses the same format. LIME and DIME have different versions of 行列, 倉頡 and 注音 today. DIME compared DIME 2 with LIME 7: 行列 and 注音 have equal rows in the same order; 倉頡 of DIME has two more rows (`viyuz` U+221D6, `yzylm` U+23952); some `basescore` values differ a little. DIME makes the common version from one build of the language model, and LIME publishes these three with the first valid version code. DIME needs that an older installer never replaces a newer table.

**[proposed]** (agreed between LIME and dime) How a table is applied, the same for both:

- The app only fetches bytes.
- lime-core reads the list (`Database/update-index.json`), compares the codes, checks size and checksum, applies the full file or the diff in one transaction, keeps the rows of the user, and writes the code.
- lime-core returns one of: nothing to do, full file needed, diff needed, done, or the reason of a refusal.
- **None of this exists in lime-core today.** The present download and apply code is in each app.

**[proposed]** The rules for the diff, the codes, the checksums and the user's rows are in lime-core, for both. Each product has its own download and pages.

## 11. Tests **[proposed]**

First 三碼 and 行列.

| Test | Expected |
|---|---|
| Upgrade from each release in the git history | The official rows equal the new full table, in order |
| Valid code at or above the base; legacy equal to the base | The diff is used |
| Valid code below the base; other legacy table | The full table is used, with the same codes and no visible difference |
| The result of a diff differs from `rows_sha256` | Rolled back, then the full table |
| Two tables with the same rows in another order in one code | Different `rows_sha256` |
| A changed code that has a row of the user | The new official list; the user's row keeps its place |
| An existing candidate changes its place | It is in the list for the owner before publication |
| Apply the diff twice | No change the second time |
| A row added in one release and removed in the next | Gone after the upgrade, by the diff and by the full table |
| Table without a version, equal to a release | A LIME table with the code; only the official changes |
| The same with one word added, edited or removed on the iPhone | A user table; no word changes; 更新 is offered |
| The same with added words on Android | A LIME table; the added words are user records |
| A conversion | The same candidates in the same order, for each table |
| A user table converted on one of two synced devices | The table of the other device stays |
| A word added after the conversion, in a LIME table and in a user table | `basescore` 0 and the next user version |
| A removed word | In no search, list, count or export; not back after an upgrade |
| Own word, edited row, deleted row, learned word, then update | All stay |
| Forced package, twice | Applied once |
| Forced package with a table version below the installed code | Not applied |
| A diff package without the license files that its table needs | Refused before publication |
| A full table package with a second file | Refused before publication |
| Import, download, update or merge | No record is made |
| Add, edit or remove one row | A record with place and time; the later one wins, a removal at equal times |
| An older backup | Upgraded on the private copy, then merged |
| A backup from a newer database | Refused, the file unchanged, typing and learning go on |
| Remove an input method, install it again | **[open]** (section 6): no old row records; with 還原已學習記錄 the saved learning returns |
| Older DIME installer over a newer table | The newer table stays |
| Offer code lower, equal and higher than the table version | Only the higher one is applied |
| Manifest differs from the index, or table version is `0xFFFFFFFF` | Refused before publication |
| Stop during the update; no network | The old table stays |
| 大易, also a table that is not that of the base | Gets the code once, no row changes, no full table |
| Upgrade one input method | The other tables, the language model and the learning are unchanged |
| Table of the user with the same name | Not touched |
| LIME 6 download | Works as today |
| Switch off, upgrade offered, daily run | No table changes; 更新碼表 shows the upgrade |
| Switch on for one input method | Only that one is upgraded |
| Sync on and switch on | Upgrade first, then sync; the sync file has no table rows |
| Sync off, switch on | The table is still upgraded |
| Sync off, all switches off, the page opens | lime-core compares the codes; the page shows the upgrade |
| Download or upgrade fails in the daily run | The old table stays; the sync completes |
| Daily run while the user composes | The table changes after the composition ends |
| iPhone, Full Access on and off, after the app upgraded | The keyboard has the new table at its next open; waiting learning stays |
| Settings sync to a second phone | It has the same switch for that input method |

## Before the LIME 7 release

**[owner]** "We may need to update all im packages on master before the lime7 release. The new format has to be compatible with lime6."

### The new editions

- **[proposed]** Each table package on `master` (36 `.zip` and `.limedb` files) gets a new edition with the first valid version code. **File names and addresses do not change.** LIME 6 installs each one as today.
- **A full table package has exactly one file, the database.** LIME 6 on Android refuses a ZIP with a second file (`DBServer.java:468-480`). So it never has a `manifest.json`, a license file or anything else.
- The code is one row of the table `im`: `code` is that of the other rows of the file, `title` is `tableversion`, `desc` is the number. It is also in `Database/update-index.json`.
- **Licenses stay as today:** each package names its sources and licenses in the `im` row `source`, and `Database/TABLES_NOTICE.txt` is beside the packages. No package has a license file.
- `lime.zip` is not the table of one input method (it has the old related words and dictionary, and no `im` rows). **Proposed:** it gets no code and stays as it is.

### What a LIME 6 import does

Read in `v6.1.39`, the last release. None of this was run.

| In a package | Android | iPhone |
|---|---|---|
| A second file in the ZIP | **Refused** (`DBServer.java:468-480`) | One `.db` or `.limedb` file counts, others are ignored; a preference file makes it a backup and it is refused (`DBServer.swift:1956-1964`) |
| Extra `im` rows | Copied; `code` becomes the table name (`LimeDB.java:3957-3984`) | Copied if `code` is the table name or `custom`, **else dropped** (`LimeDB.swift`, `readStagedTablePayload`, about 1140-1165; written at 1011-1026) |
| Extra table `old_rows` | Ignored: only the word table and `im` are read (`LimeDB.java:3835-3845`) | Ignored (`readStagedTablePayload`) |
| Extra columns | Ignored: the columns are listed one by one (`LimeDB.java:3973-3981`, `4005-4048`) | Ignored (`readStagedTablePayload`) |
| A table `custom` | **Used instead of the table with the method's name** (`LimeDB.java:3839-3840`; `LimeDatabaseFile.java:60-62`) | **The same** (`LimeDB.swift`, about 1128-1133; `SetupImController.swift`, `validateImportDatabaseSource`) |
| Journal and page format | The file must pass `PRAGMA quick_check` (`LimeDatabaseFile.java:297-309`) | The same check, on a read-only connection |
| Size | No limit found in the import | A download must be over 100,000 bytes (`IMStoreView.swift:133`); no ratio limit on a table import |

So a new edition **adds only `im` rows** (and `old_rows` where needed). It keeps the table names (`custom` or the method), the columns, the page size (1024 or 4096 today) and the rollback journal. A file in WAL mode was not checked and must not be published.

### A table from LIME 6 when LIME 7 opens it

- Both phones copy the `im` rows, so a user who installs a new edition with LIME 6 has a valid code in LIME 7.
- A clear or a new text import in LIME 6 removes the `im` rows (`LimeDB.java:1179`), so the table is legacy again.
- **An edit in LIME 6 keeps the code, but the rows differ and there is no record.** So LIME 7 must not trust a code alone. **[proposed]** Before the first update of a table, LIME 7 makes the check of section 5 with the release of that code. If they differ, it removes `tableversion`, and the table is a user table. 更新 stays there.

### Who loads each file

Names in the code of each version.

| Files | Loaded by |
|---|---|
| `array.limedb`, `cj.limedb`, `cjbig5.limedb`, `cjhk.limedb`, `phonetic.limedb`, `phoneticbig5.zip`, `phoneticcomplete.zip`, `phoneticcompletebig5.zip` (8) | LIME 6.1.39, Android and iPhone. LIME 7 takes its own files in `Database/lime7/` for 行列, 倉頡 and 注音 |
| `array10.limedb`, `cj5.limedb`, `scj.limedb`, `hahacj.limedb`, `tricode.limedb`, `ez.limedb`, `dayi.zip`, `dayiuni.zip`, `dayiunip.zip`, `ecj.zip`, `ecjhk.zip`, `hs.zip`, `hs1.zip`, `hs2.zip`, `hs3.zip`, `pinyin.zip`, `pinyingb.zip`, `wb.zip` (18) | LIME 6.1.39, Android and iPhone, and LIME 7 |
| `cj.zip`, `cj5.zip`, `cjbig5.zip`, `cjhk.zip`, `phonetic.zip` (5) | No present version. Older versions up to 6.1.38 |
| `ez.zip`, `scj.zip`, `lime.zip` (3) | No present version. Older versions up to 6.1.23 (`ez.zip`: the 6.0 versions) |
| `array.zip`, `array10.zip` (2) | No version from 6.0.0 on |

All 36 stay.

### Order of work

1. dime gives the common tables of 行列, 倉頡 and 注音.
2. One script builds all editions, and a check reads each one back: one file, the same word rows, only the new `im` rows, the same names, columns, page size and journal mode. 大易 gets only the code.
3. Each package is tested in the released LIME 6 on Android and iPhone.
4. Then the editions go to `master`, with the index.
5. Then LIME 7.

### Test plan

The released LIME 6 downloads only from `master`, so before the publication each new edition is imported **as a local file**. That the local import takes the same code path as the download is **[not checked]**.

| Test, on Android and iPhone | Expected |
|---|---|
| LIME 6.1.39: import each of the 36 new editions (`lime.zip` only if it changes) | The same success, name, keyboard and number of rows as the present edition |
| Type ten codes of each | The same candidates in the same order |
| Look in `lime.db` | `tableversion` is there, under the table name |
| Install over an installed table with learned words | The learned words stay, as today |
| LIME 6.1.38 with the `.zip` editions it loads | As today |
| Upgrade the app to LIME 7 | The code is valid; no update is offered for the current edition |
| The same after a row was added, edited or removed in LIME 6 | The code is removed, the table is legacy, the added and edited rows stay |
| Export in LIME 6, import on another device | As today |
| After the publication: download each file that LIME 6 offers | Success |

## Open points for the owner

1. Is it acceptable that an official row that the user deleted in the past can come back at the first upgrade?
2. Do the new editions of 行列, 倉頡 and 注音 on `master` keep their present rows and get only the code (proposed), or take the common rows of dime, which changes what LIME 6 users type?
3. Answered on January 1, 2027: for the sync, an imported table is a `.limedb` file of its own in the cloud folder (`LIME_MERGE_SYNC.md`, section 2).

**Off or limited:** a table that the user made is never updated. 大易 gets no data update. iOS promises no daily run.
