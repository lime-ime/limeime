# Permanent `lime.db` schema upgrade: plan

Plan only. No source was changed and no test was run. Marks: **[owner]** decided, **[agreed]** agreed with dime, **[proposed]** not decided, **[exists]** in the code, **[build]** to do.

Sources: `LIME_TABLE_UPDATE.md` (branch `jrywu/docs-table-update`), `LIME_MERGE_SYNC.md` (branch `jrywu/docs-merge-sync`), lime-core's design documents, and the code at `75579af57` (lime-core `c38d0d8`). The DIME repository was not read.

One `lime.db`, one format, one lime-core for DIME 2 and LIME 7.

**[owner]** Going back from LIME 7 to LIME 6 is not supported. LIME 6 backups and old files still restore and import **into** LIME 7. The `code3r` column stays. **[owner]** This upgrade raises the database number; DIME 2.0 is unreleased and changes with LIME.

## 1. One upgrade, one version

**[owner]** The separate learning conversion, its two-copy marker `lime_learning` and `lime_learning_update` become part of this one upgrade.

**[owner]** DIME 2 and LIME 7 on every platform upgrade any database below 106 to 106, and the upgrade is one way: nothing writes a lower number again.

**The mark: `user_version` = 106**, and nothing else. `ngram_schema` stays 3: `ngram` only gets a nullable column.

**`common_schema` is dropped.** Its jobs are covered: "form complete" by looking for the tables, columns and indexes (which `is_complete` does already), "file below 105 has a partial form" by `user_version`. lime-core no longer reads or writes it; the old row stays unused. The cost: a later change that older programs must tolerate has no separate number any more, so it must be additive, and raising `user_version` again locks older programs out.

**Who writes 106:** only the lime-core upgrade, as the last write of its transaction (and the build script, for a supplied file with nothing to convert). Today `common.rs` `finish` writes 105 for a DIME file that only had a model; that path becomes part of the upgrade **[build]**. Apps never write 106.

**The upgrade [build]**, one function (`lime_convert_files`; `lime_learning_update` stays only as another name for it), one transaction:

1. File of LIME tables below 105: this step waits. In the same start the app raises it to 105 first (Android `onUpgrade`, iOS/macOS `upgradeIfNeeded`). The macOS restore converts its staged copy before that step today, so its order must change.
2. Add missing columns and tables.
3. Already 106: stop. (Step 2 also repairs a table that lost its column.)
4. Both `lime_learning` values present and equal (a nightly file at 105, already converted): **do not convert**. Take only the scores that grew, as `update` does today.
5. Else convert the old scores, as `convert` does today.
6. Write 106, **last**, after the `userversion` columns and the learning merge. A DIME file with a model only (1 to 3) gets its missing tables and then 106, in more than one transaction (below).

For a live file, "converted" means `user_version` 106 or more. A 105 package is still tested by the two old values.

**This is a real new 105 to 106 step.** With `VERSION` raised alone, a 105 common file is rejected: `is_common` asks for the exact number and `add_tables` accepts only 1 to 3 (`common.rs`). A DIME file does not convert its table scores (below). `common::upgrade` runs `take_places` after the data step in its own transaction; it must be part of the step before 106 is written.

Until step 6 succeeds the file is a working 105 file: every program part must accept 105 **and** 106.

**What stays.** `lime_scores`, `lime_reset`, `lime_deleted` and `lime_forgotten_scores/*` in `lime_core` are the memory that stops reset or deleted learning from coming back.

### A DIME file at 105

**[agreed]** with dime, approved by LIME. It replaces steps 4 and 5 for such a file:

- write no `ngram` rows from table scores;
- keep `cj::take_places` (DIME 2.0's selections of `cj`);
- store the present scores as the base;
- know a DIME file by an option of the call, or by the platform.

### Found by dime (code reading, not built)

Line numbers are at lime-core `c38d0d8`. All **[build]**.

- `common.rs:493-497` returns early for a ready file. Test `user_version < 106` before that return.
- 105 to 106 must not require the seed.
- `is_complete` must check tables **and columns**. An `ALTER TABLE` step adds `userversion`.
- A DIME file of version 1 to 3 cannot be upgraded in one transaction. `userversion`, `take_places`, the base and 106 go in the last one.
- A 105 backup may use `upgrade_private` if that has the 105 step.
- Marked rows (`userversion` set) must survive:

| Place | Path |
|---|---|
| `dayi.rs:147-182` | Dayi table written again |
| `renew/table.rs:97-101` | Table renewal |
| `renew.rs:391`, `429-437` | Pair renewal |
| `common.rs:615` `remove_supplied` | Supplied tables taken out of a package |
| `table_decision.rs:218-241` | Learned rows copied to `<table>_user` |

### When scores arrive after the upgrade

106 says the file was upgraded. It cannot say that new old-style scores came in later. This still happens inside LIME 7:

- import of a `.limedb`, `.lime` or `.cin` with scores, also one made by LIME 6, and of `related`;
- 還原已學習記錄 putting words back into a new table;
- the iPhone keyboard's first-start picks and table copy (`TableSyncEngine`);
- a record correction whose pick move failed and wrote `score` instead (`LimeDB.swift` `changeMapping`).

So the function keeps an "incoming data" option that runs the comparison although the file is 106, called at those places, where apps clear `lime_first_start` today **[build]**. A restore does not need it: an old backup has no number and is converted.

## 2. What the marker and the grown-score check served

| Case | Today [exists] | With 106 | Loss and smallest fix |
|---|---|---|---|
| Restore of a LIME 6 backup or old package | No values: converted | Below 106, no values: converted | None |
| Package of a test build with `learning.sqlite` | Identity compared across the two files | — | Keep reading the two old values |
| Merge | Target converted first. A converted source does not give its table scores again | "Converted" = 106, or the two old equal values | None |
| Partial replacement: one table imported, downloaded or copied to the keyboard | Apps clear `lime_first_start`, so `update` runs | Stays 106 | **New scores would be lost.** Fix: the incoming-data call at the same places |
| Reset of learning | `forget` keeps base scores and writes the values | Keeps the bases. Reset runs the upgrade first; `forget` writes no mark | None |
| Deleted phrases and pairs | Bases, `ngram` marks, `pair_decision`, `lime_deleted` | Unchanged | None |
| Correction or move of a record, score written into a package | Ask `converted()` (`forget.rs`, `learn.rs`, `converter.rs`) | Ask for 106 | None |
| Nightly file already converted (105) | Two equal values | Step 4 | None. Without step 4, reset or corrected counts could be merged twice |
| The same package merged twice | Larger count wins | Unchanged | None |
| Older program gets an upgraded package | — | Refuses it: 106 is newer | No silent reconversion, so **no old values are written into package copies** |

The manifest field `converter` then carries an empty text, as today for unconverted files.

## Version checks to change

| Where | Today | Change |
|---|---|---|
| `common.rs` `VERSION` 105 | One constant for "LIME tables level" and "newest" | Two: 105 and 106 |
| `common.rs` `is_common`, `common_seed`, `common_number`, `complete_or_other`, `add_tables` (accepts only 1 to 3), `finish` | `== 105` | A common file is 105 or 106. `upgrade` of a 105 file goes to the new step, not to `add_tables`, which would fail. `common_number` goes away |
| `common.rs` `COMMON_SCHEMA`, `is_complete`, `give_form` | Number 3 | Remove; check presence |
| `check.rs` `inspect` | Anything above 3 that is not 105 is "newer" | Accept 105 and 106 |
| `check.rs` `check_version` | Trial DIME manifests with exactly 105. A schema `dime` package with `ngram_schema` above 3 is refused | Accept 105 and 106, and the **old-nightly safety backup** of a 106 file: schema `dime`, `schema_version` 106, `ngram_schema` 106 |
| `dbserver.rs` (`common`, `upgrade_copy`) | `== 105` | Accept both; a 105 package may go to `upgrade_private` only if that has the 105 step |
| `renew.rs` `has_model`, `accepts_model` | `== 105` | Accept both |
| `cj.rs`, `renew/supplied.rs` | `is_common` | Follow `is_common` |
| `lime_files.rs`, `lime_package.rs` | Refuse above `VERSION` | Refuse above 106 |
| `converter.rs` `converted` and its callers | Two values | 106, and the values only for nightly files and old packages |
| `model.rs` open | Upgrades 1 and 2 only | No change |
| `ngram_schema` checks | Refuse above 3 | No change, except that one manifest case |
| `include/lime_files.h` | "`common_schema` 3", "must be 105" | Text |
| Android `LimeDB.DATABASE_VERSION` 105, `LimeSQLiteOpenHelper` | Runs `onUpgrade` and **stamps its own number whenever the file differs** | Keep 105 as the app step level and run only `if version < 105`. As it is, it would set a 106 file back to 105; raising the constant alone would stamp 106 without conversion |
| Android `LimeDatabaseFile.prepareRestore` | Refuses above 105; then stamps 105 | Accept 106; upgrade only below 105; never stamp downwards |
| iOS/macOS `DatabaseFile.currentVersion` 105 (`SyncConnection.swift`, `checkVersion`; `LimeDB.swift` `CURRENT_DB_VERSION`) | Refuse limit and stamp in one | Split: accept up to 106, stamp 105. Check `sync_meta.schema_version` with it |
| `scripts/build_common_seed.py` (`VERSION` 105), `build_quick_index.py` (`!= 105`), `scripts/phone_database.py` (`== 105`) | 105 | 106 for the supplied file |
| `Database/lime.db` and table scripts for LIME 6 | 104 or none | No change |
| DIME repository: `add_input_tables.py:247`, `SmartSelection.h:224` (reported by dime; **not in this repository, not checked**) | 105 | 106 |
| Tests and fixtures with 105 | | Update with each change |

## 3. Schema **[agreed]**

| Change | Detail |
|---|---|
| `userversion INTEGER`, nullable | LIME tables, `array40`, `related`. NULL: unchanged. N: changed at user version N. In `schema.sql`, `desktop.sql` and the upgrade |
| **[owner]** -N | Removed at user version N. Readers keep rows with `userversion` NULL or >= 0. The removal mark is in `userversion`, not in `basescore` |
| `ngram.userversion` | Only says what changed, for the sync. It does not say who made or removed a row |
| `basescore` | **No rewrite.** Existing rows, the `cj` -1 rows and the reader rules stay |
| New supplied tables | Built with no 0 or empty `basescore`, with the fill values of section 13, which keep the order. Dayi keeps 0 until a test |
| Conversion mark in `im` | None. The user version counter (`tableuserversion`) is a counter only; for `ngram` one counter in `metadata` (D2) |
| Table version code | `tableversion`: written only into a published table file |
| Text row `version` **[owner]** | The row stays as it is, also `ver_old_version`; nothing deletes or hides it. It is shown as 備註 (section 13) |

## 4. Still to build around it

- **Calls.** Today Android and iPhone call lime-core only from first start, which is skipped without a new model; `lime_convert_files` is called only by the macOS restore. Apps ask at each start (a read when the file is 106), independent of the model and its build switch. DIME gets it through `lime_model_upgrade`. A DIME file converts no table scores (section 1).
- **Order.** Upgrade before the first search that reads `userversion`.
- **Readers**: every search, list, count and export skips removed rows; lime-core and each app.
- **Writers:** add, edit and remove set `userversion` and raise the counter in one transaction. Today remove deletes the row.
- **Copies:** merge, import, export, table renewal and the iPhone table copy carry `userversion` and the counter. `merge.rs` copies neither today.

## 5. Starting states

| State | What happens |
|---|---|
| New installation | Supplied file, already 106 |
| LIME 6.1.39 (105) | Steps 2, 5, 6; the model comes afterwards as today |
| LIME 6, 104 or older | App raises to 105, then as above |
| LIME 7 nightly (105) | Steps 2, 4, 6 |
| Test build with a live `learning.sqlite` | **Not checked** |
| DIME 2 | Through `lime_model_upgrade` |
| Restored backup, old package, `.limedb` | Upgraded on the private copy; merge or import, then the incoming-data call |
| iPhone | App file and keyboard file each upgrade themselves, also without Full Access |
| File above 106 | Refused |
| Restore of a 105 or older file | Accepted; upgraded on the private copy (apps raise below 105 first) |

## Nightly builds after the upgrade

| Program | With a 106 file or package |
|---|---|
| New LIME 7 or DIME 2 nightly | Normal |
| Older LIME 7 nightly | Restore and merge of 106 packages refused as newer. iPhone and macOS open the live file. **Android older than the helper fix would stamp it 105**, and a later upgrade would convert again: do not go back to an older nightly |
| Older DIME 2 nightly | Typing works on a 106 file (`model.rs` open does not refuse the number; **not run**). Merge and `lime_model_upgrade` refuse it. **Backup fails with a wrong message** (damaged, not "newer": `dbserver.rs` `copy_live`). Its safety backup is still written, as schema `dime` with 106 as both versions, and **restoring an older backup can replace the 106 file**. Say this in the nightly notes; update together with LIME |
| New build with an older nightly's package (105) | Accepted |

## 6. Safety and cost

**Atomic:** one transaction, so a stop or a full disk leaves the old file and the next start repeats it (a DIME file of version 1 to 3: section 1). The old-score read comes before the write lock, as today.

**Safety copy: none new.** The upgrade adds columns and `ngram` rows and rewrites no table row. Merge does not need a new one either: restore and merge keep their present safety backup and private copy.

**Cost:** adding a column does not rewrite rows. The conversion costs what it costs today (lime-core reports 7.8 s for the model into a LIME 6 file on a PC; that is the model step, not this one). Measure the upgrade on a phone.


## 7. Build order

The split is **[proposed]** until dime agrees.

| Step | DIME | LIME |
|---|---|---|
| 1 | Agree columns, 106, marks, Dayi | Agree the same |
| 2 | | Build scripts: fill zero `basescore`, write `tableversion`, `tablefile`, `manifest.json`, the 18 copies. Owner approves the candidate-order list, then publication. Needs no schema change |
| 3 | lime-core: upgrade to 106, `userversion`, version checks, copies, reader filter | Android helper fix, so no app stamps 106 back to 105 |
| 4 | DIME: new core before release, filter, writers | Android, iPhone, Mac: call the upgrade at start, writers, filter, copies |
| 5 | | 更新 puts the user's records back (section 13) |
| 6 | | Apps read the manifest, show 更新, 版本 and 備註, download from `lime7/` |
| 7 | | 更新碼表, the switch and the daily job on all three apps |
| 8 | dime with LIME: the sync as its design says, on the same daily job **[proposed]** | The same; the sync joins the job of step 7 |
| 9 | Tests with DIME files | Tests, Dayi test, phone timing, supplied file with 106, tables and manifest on `master`, release branch switch, release 7.0.1 |

Steps 6 and 7 ship only with step 5.

## 8. lime-core and dime must agree

`user_version` 106 written only by the upgrade; 105 still accepted; `ngram_schema` 3; `common_schema` dropped; NULL / N / -N; `ngram.userversion` for sync only; no `basescore` rewrite; Dayi's 0. DIME 2 ships with this core.

## 9. New tests

| Test | Proves |
|---|---|
| `upgrade_converts_once_and_marks_106` | One version |
| `upgrade_of_converted_nightly_does_not_merge_twice` | Step 4, also after a reset and a correction |
| `upgrade_below_105_waits` | Step 1 |
| `upgrade_stop_or_disk_full_leaves_old_file` | Atomic |
| `only_the_upgrade_writes_106` | Also `finish`, model renewal, Android helper, restore |
| `table_import_takes_scores_at_106` | Partial replacement |
| `reset_and_deleted_stay_after_incoming_data` | Nothing comes back |
| `files_of_105_are_accepted_everywhere` | Restore, merge, inspect, upgrade |
| `upgrade_keeps_ngram_schema_3` | Model checks |
| `upgrade_adds_userversion_and_leaves_basescore` | Agreed schema |
| `removed_rows_absent_from_each_reader` | Filter |
| `safety_backup_of_old_nightly_is_accepted` | 106 / 106 manifest |
| `dime_upgrade_keeps_larger_cj_counts` | `take_places` before 106 |
| `dime_upgrade_writes_no_ngram_from_table_scores` | Scores stay, stored as the base |
| `upgrade_105_without_seed` | No seed needed, no early return |
| `upgrade_adds_missing_column` | `is_complete` checks columns |
| `marked_rows_survive_rewrites` | The five paths of section 1 |
| `app_calls_upgrade_at_start` (each app) | Calls |
| `restore_and_import_lime6_files` | Old files into LIME 7 |

## 10. Decisions for the owner

Decided **[owner]**: D8, the table version is `YYYYMMDDnn` (section 13).

Decided by LIME as a technical point: D2, yes, one user version counter for `ngram` in `metadata`.

Decided **[owner]**: D3, no; the text row `version` stays, now shown as 備註. D7, a row with `basescore` 0 or empty is the user's; anything else is the table's; the `cj` -1 rows stay -1.

## 11. Features off, hidden or limited

Nothing is switched off. Differences:

1. Without the import calls of section 1, scores from imports would be lost. The plan includes them.
2. Tables without a valid version code get no package upgrade **[owner]**.
3. Going back to LIME 6 is not supported **[owner]**.

### Still open

| Open | Who |
|---|---|
| The fill values of section 13 (per table) | LIME proposes, owner approves |
| The `tablefile` row, the show-更新 rules, and whether extra input tables count as rows | LIME proposes |
| Whether "everything in 7.0.1" also means the daily sync of `LIME_MERGE_SYNC.md` | Owner |
| No forced offer code | Owner |
| The agreement and split (sections 7 and 8) | dime |
| A test build with a live `learning.sqlite`; the DIME repository | Not checked |
| Upgrade time on a phone | To measure |

## 12. Upgradable input method tables

**Goal:** the one upgrade of section 1 puts in place all that `LIME_TABLE_UPDATE.md` needs, so no second schema change follows.

### What the schema needs

| Need | Where | New schema? |
|---|---|---|
| Changed rows and removal marks **[owner]** | `userversion` (section 3) | Yes, in this upgrade |
| `tableversion`, `tableuserversion` | Rows of `im` | No |
| Size and checksum of a file | The manifest; not kept in `lime.db` | No |
| Automatic-update switch | A setting | No |
| Whose row it is **[owner]** | `basescore`: 0 or empty = added by the user; anything else = the table's | No |

So the columns and `user_version` 106 are enough.

### Rules

- **Table without a valid code** (whole number 1 to 4294967294; the day code of section 13 fits) **[owner]**: a user table. Never updated. The upgrade invents no code and rewrites no score. This includes every table installed before publication, also by nightly testers. The sync carries such a table as its own file, then its changed rows.
- **Supplied tables** are built and published with a `tableversion` and no 0 or empty `basescore` (fill values in section 13). Dayi keeps 0 until the test; **[owner]** it gets a code and no data updates.
- **[owner]** A row with `basescore` 0 or empty was added by the user; any other value belongs to the table. The `cj` rows at -1 stay -1.
- **A replaced table** (text import, clear, another file): remove its three `im` rows unless the new file brings them, and start with empty `userversion`.

### What every change by hand must write, from 7.0.1

N = `tableuserversion` + 1, written in the same transaction. The first N is 1.

| Action | Rows |
|---|---|
| Add | New row, `basescore` 0, `userversion` N |
| Remove **[owner]** | Row stays, `basescore` unchanged, `userversion` -N. Also for the user's own row |
| Edit | Old row -N; new row with 0 and N |
| Add a removed table row again | The same row gets N |
| Pair in `related` | The same column and marks; one counter in `metadata` |

Imports, downloads, updates, merges by themselves and learning raise no counter.

### Copies that must carry the columns and rows [build]

| Path | Need |
|---|---|
| Backup and restore | `userversion` and the three `im` rows |
| Merge | `merge.rs` does not copy `userversion`. It copies the package's `im` titles; a title the package lacks stays, so merged rows can keep an old code |
| Sync (not built) | Changed rows by `userversion`; the table's codes with its file or note |
| `.limedb` and `.lime`/`.cin` import and export | `.limedb` carries both. Text export leaves out removed rows and cannot carry marks |
| Table renewal and today's 更新 (`old_rows`) | Keep user rows, removal marks and the counter. Today `copy_info` deletes all `im` rows of the table |
| iPhone table copy | `TableSyncEngine` |
| Install from download | Write `tableversion` |

### First release, 7.0.1, and later

| In 7.0.1 | Reason |
|---|---|
| Columns and `user_version` 106 | No second upgrade |
| Writers and reader filter | A change not recorded now cannot be found later; a deleted row is gone |
| All copy paths above | One lossy path destroys the record |
| Replaced-table rule; today's 更新 keeps marks and counter | Otherwise a stale code lets a later update overwrite the user's table |
| Published `Database/lime7/` tables and the supplied file with codes and scores | A table installed without a code stays a user table for ever |
| DIME 2 with the same core and filter | Shared files |
| 更新碼表, the automatic-update switch, the daily run, and the table codes for the sync (section 13) | **[owner]** Everything is in 7.0.1 |


**[owner]** 7.0.1 is the target release. The only thing left out is the delta or diff package: 更新 downloads the whole `.limedb` and merges it (section 13).

### What does not work in the design

| Problem | Repair |
|---|---|
| "A row from another device has an empty `userversion`": an incoming removal would then not be removed | An incoming removal gets -N with the local counter. The sync must treat known data as no change |
| The counter lives in `im`, which renewal and reinstall delete; N would start again below the last upload | Keep the counter when rows of the user stay |
| After restoring an older backup the counter is below the last upload, so new changes would be skipped | A restored file starts with a full sync write (the last-run state is already left out of packages) |
| DIME 2 with today's core refuses 106 | New core before DIME 2 ships |

Added tests: `manual_add_edit_remove_write_userversion` (each app), `every_copy_keeps_userversion_and_codes`, `incoming_removal_is_removed`, `counter_survives_renewal_and_reinstall`, `restore_older_backup_then_syncs_new_changes`, `replaced_table_loses_its_code`, `supplied_build_has_code_and_no_zero_score`.

Limit added: 7.0.1 has no delta table update **[owner]**; no present feature is limited.

## 13. Table version in 7.0.1

- **[owner]** 7.0.1 has a reliable table version. The conversion build assigns `tableversion` itself, never from the `%version` text of a `.cin` or `.lime`. It raises it only when the rows change compared with the last published table, and writes the download index in the same run. The index is `manifest.json` in the tables folder; it stores the version of the tables on GitHub, and apps check upgrades with it.
- **[owner]** The version is a timestamp (the owner asks whether a UTC day code works). Every current `.limedb` in the LIME 7 tables folder gets it. The files must still work in LIME 6.
- **[owner]** A row with `basescore` 0 or empty is added by the user; anything else belongs to the table. The `cj` rows at -1 stay -1. So no supplied row is 0 or empty.

Nothing is changed or published by this plan.

### Files and builds

The folder is `Database/lime7/`, on branch `lime7`: `array.limedb`, `cj.limedb`, `phonetic.limedb` (`versions.tsv` is the build's record, not a table). The other downloads are listed below.

`scripts/build_lime7_db.py` builds the three files, and calls `scripts/add_lime7_input_tables.py` for the extra 行列 and 注音 tables. It takes the text `version` from `versions.tsv`, which is written by hand. No script writes `tableversion` or an index today.

### The code

**[owner]** (D8) The version is a UTC day code `YYYYMMDDnn`, for example 2027010201. `nn` starts at 01 each day, so there can be 99 publishes a day. A plain `YYYYMMDD` cannot tell two publishes of one day apart.

- The new code is the larger of today's `...01` and the last code + 1, so a wrong clock cannot lower it.
- It is compared as a number. It fits Java `int`, Swift `Int`, Rust, SQLite and JSON; the signed 32-bit limit is reached only in year 2147.
- Stored as one `im` row of the table: `title` `tableversion`, `desc` the digits. No new column, no schema number change. The file's `user_version` stays 0.
- `versions.tsv` records the code beside the rows SHA-256 it already has; the build reads that file as three columns today and must change.
- The build compares the rows (code, word, `basescore`, order) with the last published ones: equal, same code; different, new code. The extra input tables and `old_rows` in the file count as rows **[proposed]**.
- The same run writes `Database/lime7/manifest.json` (below), published in the same commit. It replaces the name `update-index.json` for LIME 7.

### What LIME 7 offers today

Android (`LIME.java`, `ImInstallFragment`), iPhone and Mac (`IMCatalog.swift`; `MacTables.swift` uses the same list) offer the same 21 files. Each URL is `https://github.com/lime-ime/limeime/raw/lime7/Database/<file>`. The branch is `lime7` on all three as configured now; the released 7.0.1 must read `master` (below).

| `<file>` | Table | Folder |
|---|---|---|
| `lime7/phonetic.limedb` | `phonetic` | `Database/lime7/` |
| `lime7/cj.limedb` | `cj` | `Database/lime7/` |
| `lime7/array.limedb` | `array` | `Database/lime7/` |
| `hahacj.limedb` | `cj4` | `Database/` |
| `cj5.limedb` | `cj5` | `Database/` |
| `scj.limedb` | `scj` | `Database/` |
| `ecj.zip`, `ecjhk.zip` | `ecj` | `Database/` |
| `dayi.zip`, `dayiuni.zip`, `dayiunip.zip` | `dayi` | `Database/` |
| `tricode.limedb` | `tricode` | `Database/` |
| `ez.limedb` | `ez` | `Database/` |
| `array10.limedb` | `array10` | `Database/` |
| `wb.zip` | `wb` | `Database/` |
| `hs.zip`, `hs1.zip`, `hs2.zip`, `hs3.zip` | `hs` | `Database/` |
| `pinyin.zip`, `pinyingb.zip` | `pinyin` | `Database/` |

18 files are outside `Database/lime7/`. LIME 6.1.39 downloads files of the same names from `master/Database/`. On branch `lime7` they equal `master` today except `tricode.limedb`.

### One manifest for all of them **[proposed]**

All 18 are zip files holding a database with an `im` table, so each can carry the code. Each has rows with `basescore` 0 (from 6,365 to 122,458), which by D7 read as the user's. Filling them in changes the order that LIME 6 shows. So:

- **[owner]** The build writes versioned copies of all 18 shared tables into `Database/lime7/`, with the same names. The files in `Database/` stay byte for byte, so LIME 6 is not touched, also after `lime7` is merged to `master`. The copies add about 15 MB.
- The app lists change to `lime7/<file>`. Installed nightlies keep downloading the unversioned files until updated.
- **[owner]** The released 7.0.1 reads `master`, so the folder and the manifest must be there too (below).
- 大易 gets a code once and no data updates **[owner]**.

`Database/lime7/manifest.json`, one entry for each file:

```json
{
  "format": 1,
  "tables": {
    "ecjhk": { "file": "ecjhk.zip", "table": "ecj", "tableversion": 2027010201, "size": 123456, "sha256": "…" }
  }
}
```

`size` and `sha256` are of the downloaded file. **[owner]** 7.0.1 downloads the whole `.limedb`, so the entry has no offer code, base or diff fields: a code higher than the installed one is enough. A delta may be added later.

### How an app decides to show 更新

**[owner]** 7.0.1 shows 更新 for installed tables by reading `manifest.json`, on Android, iPhone and Mac. The rules below are **[proposed]**.

A table name does not name the file (`ecj`, `dayi`, `hs` and `pinyin` have several), and `source` is not checked to tell them apart. So the build also writes the `im` row `tablefile`, the key of the entry (`ecjhk`). A database imported to another table name gets no offer.

| Installed table | 更新 |
|---|---|
| Valid `tableversion`, `tablefile` found with the same `table`, manifest code higher | Yes |
| Same, code equal or lower | No |
| No `tableversion`, supplied `cj`, `phonetic` or `array` | Only today's rule: `source` of LIME and an older text `version` built into the app |
| No `tableversion`, any other table | No. It is a user table **[owner]**; installing it again gets a code |
| `.cin`, `.lime` or another author's `.limedb` that the user imported | No. The old rows of `im` are removed with the replaced table |
| A versioned LIME file that the user imported by hand | As an install |
| Name not in the manifest, or `table` differs | No |

- The app reads the manifest when the download list or the page of an input method opens. The keyboard never does. The daily run also reads it (below).
- After the download it compares size and SHA-256; on a mismatch or no network the old table stays.
- A merge import can leave the code of the earlier table; a replaced table must lose its code rows (section 12).

### 更新: remove, install, put the user's records back

**[owner]** The table upgrade is today's remove and add, and keeps the user's records. It uses the existing paths; there is no second merge path.

The existing replace of a table already removes the old rows and installs the new ones in one transaction, then puts records back. 更新 uses it. It does not call the separate remove of an input method (`clearTable`): that is a second transaction, and it tells the user's other devices that the input method was removed.

| App | Remove and install today | Records put back today |
|---|---|---|
| Android | `SetupImController.updateTable` → `DBServer.importZippedDb` → `LimeDB.importTable` → `importDb` (overwrite) | `SharedTables.Kept.of`, `putRowsBack`, `putSettingsBack`; `LearnedWords.save`, `putBack`, which are also `LimeDB.backupUserRecords`, `restoreUserRecords` |
| iPhone | `IMStoreView.update` → `install(restoreLearning: true)` → `LimeDB.performTableLifecycleMutation(.replaceFromStaging)` → `replaceTableFromPayload` | `rowsOfUser`, `OfUser.putInfoBack`; `LimeDB.backupUserRecords`, `restoreUserRecords`; the keyboard copy is `TableSyncEngine.applyFencedTable` |
| Mac | `MacTables.install` → the same mutation with `keepsRowsOfUser: true` | `rowsOfUser`, and `TableSyncEngine.addUserRecordsToBackup`, `restoreUserRecords` |

**[owner]** Keep records saves every row that has a `userversion` (N: added or changed; -N: removed), besides the rows with uses above 0, and applies them again after the install. Added and edited rows stay, also with score 0; removed words stay removed. The only loss left is what was done before `userversion` existed (schema 106).

#### What happens today (by code reading, not run)

Keep records is a choice on every input method; 更新 has it on. "Uses" is the larger of the row's score and its picks in `ngram`.

| App | Kept for every table | Also kept for `cj`, `phonetic`, `array` (`old_rows`) |
|---|---|---|
| Android | Every row with uses above 0 (`LearnedWords.save`, `putBack`), added or not | Every other row that neither the new file nor `old_rows` has, also unpicked with score 0 (`Kept`) |
| iPhone | Rows with uses above 0, saved and put back in the keyboard's copy (`applyFencedTable`) and sent on to the app; so only after the keyboard has run | The same rows of the user, in the app's database (`rowsOfUser`) |
| Mac | Rows with uses above 0 (`addUserRecordsToBackup`, `restoreUserRecords`) | `rowsOfUser` |

| Lost today, the same on Android, iPhone and Mac | Tables |
|---|---|
| An added word with score 0 that was never picked | All except `cj`, `phonetic`, `array` |
| An edited row with score 0 that was never picked; the old row comes back | All except `cj`, `phonetic`, `array` |
| A removal of a supplied word; it comes back | All |

With keep records off (a hand install), picked words go too; `cj`, `phonetic` and `array` still keep the other rows of the user, with score 0.

**The add record dialog gives no score.** Android writes score 0 and an empty `basescore` (`ManageImFragment.addRecord`); iPhone and Mac write score 0 and `basescore` 0 (`addMapping`). Such a word has uses above 0 only after it is picked. The one exception is Android's add from shared text (`ImportDialog`), which gives a new word score 1.

#### Changes

| Change | Where |
|---|---|
| Save every row with a `userversion`, as well as rows with uses above 0, with `code`, `word`, score, `basescore`, `userversion` | Android `LearnedWords.save` (also `backupUserRecords`) and `Kept.of`; iPhone and Mac `rowsOfUser`, `backupUserRecords`, `addUserRecordsToBackup` (today code, word, score only) |
| Apply them again: a row with N is updated or inserted with its values; for -N the mark goes on the row the new file brings, or the marked row is inserted. A marked row never returns as a live one | `LearnedWords.putBack`, `Kept.putRowsBack`; `rowsOfUser` with `replaceTableFromPayload`, `restoreUserRecords`, `updateOrInsertMapping`, `StagedMappingRow` |
| A table with `tableversion` also takes `basescore` 0 or empty as the user's (D7), so words added before 106 stay without `old_rows`. A table without it keeps the `old_rows` rule | `Kept.of` (today three tables), `rowsOfUser` (today nothing without `old_rows`) |
| A picked table row that the new file dropped stays a table row: keep its `basescore` | `putBack`, `rowsOfUser`, `restoreUserRecords` |
| Add, edit and remove write `userversion` (section 12) | The record editor of each app |
| The keyboard copy takes `userversion` and keeps waiting learning of input tables | `TableSyncEngine.applyFencedTable` |
| 更新 asks no replace question once records are kept this way | Mac `MacTables.replacementNeedsQuestion` (asks when the file has no `old_rows`) |

**Learned data in `ngram` is not touched.** 更新 always keeps learning (`keepLearned`, `preserveLearning` true), whatever the switch for a hand install says. So `LearnedWords.forget` and `forgetPicks` do not run, except for an earlier removal that still waits to be done. The picks stay under `@#table/code`.

Before 106 a removal left no record and cannot be kept. An edit of a supplied word before 106 is also lost if it was never picked, except in `cj`, `phonetic` and `array`.

### Released 7.0.1 reads `master`

**[owner]** The released 7.0.1 downloads tables and `manifest.json` from `master`, `Database/lime7/`. Nightlies keep reading `lime7`.

| App | Today | Switch **[proposed]** |
|---|---|---|
| Android | `LimeStudio/app/build.gradle`: `TABLE_BRANCH` is `lime7` for every build | `master`; `lime7` when `limeNightly` is set, and in the `lime7Test` build type. Correct the comment that `master` has no `Database/lime7` |
| iPhone | `Version.xcconfig`: `LIME_TABLE_BRANCH = lime7` | `master`; `ci_scripts/nightly_label.sh` sets `LIMETableBranch` to `lime7`. `LIME7Test.xcconfig` stays `lime7` |
| Mac | `LimeIME-macOS/Info.plist`: `LIMETableBranch` is the fixed text `lime7` | `master`; `ci_scripts/ci_pre_xcodebuild.sh` sets `lime7` for a nightly |

**LIME 6 files on `master` do not change.**

- A commit that publishes tables to `master` changes only `Database/lime7/`. Check `git diff --name-status` for that before the push.
- The 18 copies are built from the files on `master`. Its `tricode.limedb` is newer than the one on `lime7`.
- A later merge of `lime7` into `master` changes no existing table file, as the branches stand today: `lime7` only adds files in `Database/` (`lime7/`, `dictionary.db`, `hanconvertv2.db`).
- One build writes the folder and its codes once; the same bytes go to both branches.

### Automatic update

**[owner]** 7.0.1 has one automatic-update switch for each input method, off by default, with the daily check and upgrade of `LIME_TABLE_UPDATE.md`, on Android, iPhone and Mac.

- Without the switch the daily run only checks, and 更新碼表 shows that an update is there; it then runs on a tap.
- With the switch the run does the same 更新 as a tap, with the user's records kept. It asks no question.
- 更新碼表 is on the page of the input method and in the download list, with 有新版字根 when the manifest has a higher code.
- With the sync off and every switch off there is no daily run; the check then happens when one of those pages opens.
- The keyboard never checks and never downloads. A table is not changed while the user composes with it. Without a network there is no offer and no error; a failed update keeps the old table and the next run tries again.
- The switch is shown for a supplied table with `tableversion`; 大易 gets no data updates, so it has none **[proposed]**. The label of the switch is not approved.

| App | Exists today | To build |
|---|---|---|
| Android | The download and import (`SetupImController.downloadAndImportZippedDb`), one data task at a time (`DataTask`), the `INTERNET` permission. No scheduled job and no WorkManager library | The WorkManager library; one daily job, at night and while charging if possible, and a run when the app opens; the switch on `ImDetailFragment`; 更新碼表; the keyboard drops its caches after an update |
| iPhone | The download in the app (`IMStoreView`), `DBServer.markTableReplaced`, `ColdPublisher`, and the keyboard copy (`TableSyncEngine.applyFencedTable`). No background task and no background mode | A background task that only the app asks for, and a run when the app opens; the switch on `IMDetailView`; 更新碼表; files readable on a locked phone. iOS promises no daily run |
| Mac | The download and install (`IMDownloadManager`, `MacTables.install`). No timer and no wake handling | A timer in the input method and a run on wake; the switch on `IMDetailView`; 更新碼表. If LIME does not run, there is no check that day |

#### What the daily run shares with the sync (`LIME_MERGE_SYNC.md`, design only, nothing built)

| Shared | Rule |
|---|---|
| One daily job per device | Tables are updated first, then the sync runs. A failed update never stops the sync. With the sync off but a switch on, the same job still runs |
| The schedulers of its section 10 | Android WorkManager; iPhone app only, with no promise; Mac timer and wake in the input method |
| iPhone exchange between app and keyboard | It must carry a changed table, removed words and `userversion` |
| The switch | A setting of the phone group, so it syncs phone to phone |
| Table versions | The sync carries only a note with the name and version of a supplied table. Each device downloads and updates its own |

That design says the user updates a table on each device with 更新. With the switch on, each device still does it itself, but without a tap.

### Deferrals removed

| Found | Now |
|---|---|
| Section 12: 更新碼表 page, switch, daily run and table codes for the sync were "later" | In 7.0.1 |
| Section 13: "a daily check can come later" | In 7.0.1 |
| A forced offer code (`0xFFFFFFFF`) and an offer code field were left for the diff packages | Not added: with whole tables a higher code is enough, and a table without a code is never updated. **Owner to confirm** |
| Dayi keeps `basescore` 0 until a test | The test is part of 7.0.1 |
| The delta or diff package | Stays out **[owner]** |

### Differences from `docs/LIME_TABLE_UPDATE.md` (branch `jrywu/docs-table-update`)

| Subject | That design | This plan |
|---|---|---|
| Index | `Database/update-index.json` | `Database/lime7/manifest.json`. `manifest.json` is also the name inside diff and backup packages |
| Delta | A diff package beside each full table, offer code, base, and their size and SHA-256 | **[owner]** None in 7.0.1: the whole `.limedb` is downloaded and merged. May be added later. Forced `0xFFFFFFFF` is not possible yet |
| Files | Full tables in `Database/` on `master`, links shared with LIME 6 | Versioned copies of all in `Database/lime7/`; released 7.0.1 reads `master`, nightlies `lime7` |
| `im` rows | `tableversion`, `tablepackage` | `tableversion` and `tablefile`; no `tablepackage` in 7.0.1 |
| Who reads and applies | lime-core (not built) | 7.0.1: the app, with today's download |
| Daily run and switch | Its section 9 | The same, in 7.0.1 (above) |
| `basescore` | Its section 6: above 0 the table's, below 0 removed by the user | D7: 0 or empty the user's, else the table's; removal in `userversion` **[owner]**. That text is out of date |
| Tables without a code | Its section 5 raises their scores once | The upgrade rewrites no score |
| Its section 4 | Also says a table without a valid code is always upgraded | Follows its section 1: never. That line contradicts it |

It agrees on the code form (`2026122601`, range 1 to 4294967294), on user tables, on 大易, and on a code that is not the text row `version`.

### Fill values that keep the order **[proposed]**

Aim: no candidate changes its place. Measured on temporary copies of all 21 files (`lime7/` from this branch, the rest from `master`), with no selections made. Each number is the count of keys whose order changes: a code for exact match, code list and 連打; a code prefix; a word for the code lookup.

| Fill | Result |
|---|---|
| Zeros to -1 | 0 changes in all 21 files for the common orders. **In `cj` it breaks two rules:** negative means "added later", so the code search order changes for 5,637 prefixes and 智慧選字 would leave out rows in 3,871 codes |
| Zeros to -2 | As -1, and `cj` also changes 198 codes against its own -1 rows |
| Zeros to +1 | Changes many tables: a filled single character moves before phrases, and ties with real 1s |
| Add 1 to every score that is 0 or more (-1 stays) | 0 changes in 16 files, `cj` included. Changes in 5 |

Changes of the last two, per file (exact match / prefix / word; files not listed have 0 in each):

| File | Zeros to +1 | All +1 |
|---|---|---|
| `lime7/phonetic` | 0 / 184 / 335 (toneless 187) | 0 |
| `lime7/cj` | 0 / 127 / 9 | 0 |
| `lime7/array` | 2 / 0 / 0 | 2 / 0 / 0 |
| `scj` | 224 / 1,141 / 0 | 0 |
| `ecj`, `ecjhk` | 314, 102 / 24, 24 / 0 | 0 |
| `dayi`, `dayiuni`, `dayiunip` | 24, 30, 30 / 520, 631, 631 / 0 | 0 |
| `tricode` | 4 / 0 / 0 | 4 / 0 / 0 |
| `ez` | 335 / 335 / 0 | 0 |
| `array10` | 33 / 831 / 0 | 0 |
| `wb` | 252 / 257 / 0 | 0 |
| `hs`, `hs1`, `hs2`, `hs3` | 1,288, 75, 75, 0 / 6,713, 2,578, 2,578, 3,598 / 0 | 1,255, 64, 64, 0 / 0 / 0 |
| `pinyin`, `pinyingb` | 143 / 307 / 0 | 0 |
| `cj4`, `cj5` | 0 | 0 |

**Recommendation:**

- **Add 1** in the 16 files where it changes nothing. A word the user added (0 or empty) also keeps its place after the supplied ones.
- **-1** in `array`, `tricode`, `hs`, `hs1`, `hs2`: no supplied row moves. There, a word the user added (0 or empty) moves before the supplied words that had 0, in the same code.
- A mix by code inside those five files was tried; it still changes prefix lists.
- So no reader changes, and `cj` keeps its -1 rows **[owner]**.

What else reads `basescore`:

| Reader | Effect |
|---|---|
| lime-core candidate search (LIME 7) and code lists (DIME) | Covered by the counts |
| lime-core 連打 (`table.rs`) | Covered; a single character above 0 goes before phrases |
| lime-core `cj` added rows (`reader.rs`, `cj.rs`) | Only `cj`; the reason it does not take -1 |
| lime-core merge | An imported row gets at most the lowest score of its code; with -1 it gets -1 |
| App 記住新詞 lookups (`completeUnits`, `charactersLike`) | Covered by the code and word counts |
| 簡繁, emoji, the language model | Do not read the `basescore` of input tables |

Not checked: DIME code outside lime-core, and the order after selections are made.

### Apps

| Where | `tableversion` and other `im` rows |
|---|---|
| Android install and 更新 | Kept. 更新 keeps the user's setting rows and takes the others from the file |
| iPhone and macOS install | Kept |
| lime-core merge and info copy | Kept. A title the package lacks stays from before |
| Clear, or a new `.cin`/`.lime` import | Removed with the table's `im` rows. Text export does not carry them |

#### 版本 and 備註

**[owner]** Android, iPhone and Mac show two rows on the page of an input method. This replaces the earlier 碼表版本 row. The `im` row titles stay as they are, so LIME 6 is unaffected.

| Row shown | Source | Behaviour |
|---|---|---|
| 版本 | `tableversion` | Read-only, in full with the counter always shown: 2027010201 is `2027.01.02.01`. Hidden when there is no `tableversion` |
| 備註 | The text row `version` (what 版本 showed before) | Editable, also `ver_old_version` |

LIME 7 packages of 注音, 倉頡 and 行列 carry a build name in that text today (`lime-core-…`), so 備註 shows it.

The places: Android `ImDetailFragment` and `fragment_im_detail.xml`; iPhone `LimeSettings/Views/IMDetailView.swift`; Mac `Settings/IMDetailView.swift`. A `tableversion` that is not a day code counts as none, and 備註 does not fall back to `source` or `name` as the old row did **[proposed]**.

**[owner]** `IMOlderTable` (`IMCatalog.swift`) must use `tableversion` first: with one, the manifest code decides, and the text is not read. Only without one does today's rule on `source` and the text apply. Android's `SharedTables.isOlder` is the same rule and changes the same way **[proposed]**.

#### A typed 備註 stays

**[owner]** A 備註 that the user typed stays after 更新. An untouched one takes the new publisher text.

How the apps tell them apart, with no new column **[proposed]**: the build writes the publisher text twice, in the `im` rows `version` and `publisherversion`. An edit of 備註 changes only `version`. Before the old rows of `im` go, 更新 compares the two installed rows: equal is untouched, different is typed, and the typed `version` is put back after the install. LIME 6 reads rows by title and ignores the new one.

A table installed without `publisherversion` is one without `tableversion`, so only today's update of `cj`, `phonetic` and `array` reaches it. There, a text that begins with `lime-core-` (an app never stores a typed text with that start, `ownVersion`) or is a known older publisher text counts as untouched; any other is typed.

Today all three apps lose a typed text on 更新: the settings they put back are the layout, end key, name and on/off switch.

| App | Change |
|---|---|
| Android | `SharedTables.Kept.of` and `putSettingsBack` also keep a typed `version` |
| iPhone | `rowsOfUser` and `OfUser.putInfoBack` do the same |
| Mac | The same code as iPhone |

Added test: `typed_remark_stays_untouched_one_follows_publisher` (each app).

### LIME 6.1.39 (by code reading, not run)

| Question | Answer |
|---|---|
| Downloads the same files? | No. Android and iPhone download `master/Database/<name>`; the LIME 7 files are in `lime7/` on branch `lime7`. Only a hand import brings one into LIME 6 |
| Reads and imports | Android copies the known `im` columns of every row; iPhone copies every row of the table. The added row is kept. The import check looks at the file and its table rows, not at this row |
| Shows | 版本 still shows `version` |
| Rejects | Nothing found: no new column, table or number |

### Publish before the schema upgrade?

**Yes.** It needs only the `im` row, and today's apps keep it. Nightlies download from branch `lime7`, so installs after publication are versioned. The text `version` and the apps' built-in list stay as they are, so no update is offered by the code alone. Tables already installed stay without a code until installed again. The `manifest.json` can be published at the same time; today's apps do not read it.

- **Rows and `basescore` first.** Most rows have 0 today and would read as the user's. So the first code is published with the scores filled in as below **[proposed]**.
- A nightly table can be edited before `userversion` exists, with no mark. Before its first update, compare its rows with the published SHA-256 **[proposed]**.

Added tests: `build_raises_code_only_when_rows_change`, `two_publishes_in_one_day`, `install_keeps_tableversion` (each app), `version_row_shows_full_code_or_hides` (each app), `older_table_uses_tableversion_first`, `lime6_imports_versioned_file`.
