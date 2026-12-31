# #443 — 注音 symbol list and 行列 簡碼, 特別碼 and phrases are missing from the LIME 7 downloads

## Problem

`Database/lime7/array.limedb` had only the 行列30 table, and `phonetic.limedb` had only the 注音 table. The `lime.db` of LIME 7 has the tables `array_shortcode`, `array_special`, `array_phrase` and `phonetic_symbol`, but they had no rows.

## Source of the data

`installer/lime.db` of DIME, the pinned file that `scripts/phone_database.py` downloads. That script removes the rows of all input tables. `Database/lime.db` of LIME 6 does not have these tables.

| Table | Rows | In file |
|---|---|---|
| `array_shortcode` (簡碼) | 9,300 | `array.limedb` |
| `array_special` (特別碼) | 394 | `array.limedb` |
| `array_phrase` (詞庫) | 60,368 | `array.limedb` |
| `phonetic_symbol` (注音標點) | 1,141 | `phonetic.limedb` |

## The files

The owner decided on 2027-01-01: the tables go into the present `.limedb` files of `Database/lime7`. There are no new packages and no new download step. The files of LIME 6 and `master` do not change.

`scripts/add_lime7_input_tables.py` adds the tables. `scripts/build_lime7_db.py` runs it after a build. The rows of `array`, `phonetic`, `im` and `old_rows` are the same as before.

The information about the added tables is in a new table `extra_im`, not in `im`. The import of an older LIME 7 moves each row of `im` to the main table of the file, and so it would replace settings of 行列 or 注音. It ignores the other new tables.

| File | Before (bytes) | After (bytes) |
|---|---|---|
| `array.limedb` | 551,434 | 1,396,967 |
| `phonetic.limedb` | 1,869,295 | 1,859,462 |

`phonetic.limedb` is smaller because SQLite packed it again (`VACUUM`).

## The import

A table with rows that LIME did not supply (no `lime-core-` version in `im`, or a version that ends in `-lime`) is from the user. It stays.

- **Android:** `InputTables.copy`, in the transaction of the import.
- **iOS:** `SuppliedInputTables.copy` in `DBServer.swift`, after the import of the main table. It is a second transaction. It writes the database of the app. The keyboard has its own copy and does not get these tables.
- **macOS:** the app is on the branch `jrywu/lime7-macos`, not on `lime7`. `MacTables.install` does not go through `DBServer`. After the merge it needs this line after its `write` block: `try SuppliedInputTables.copy(from: prepared, table: source.table, into: live.path)`.

## Limits

- **Android and iOS do not read these tables in a search.** Only the desktop session of lime-core does. So the download puts the data into `lime.db`, but the phones show no 簡碼, 特別碼, 詞庫 or 注音 symbol list from it. This needs a change of the search.
- A user who has the present table gets no button 更新, because the version of the main table is the same. A new download adds the tables.
- The extension tables of 行列 (`array_ext_b`, `array_ext_cd`, `array_ext_ej`) and `array40` are not part of this issue.

## Tests

- `scripts/test_lime7_input_tables.py`: the rows and information of the two files.
- `TableUpdateTest.testTheDownloadBringsTheOtherInputTables` (iOS, simulator): the import adds the tables, and an `array_special` of the user stays.
- `TableUpdateTest.theDownloadBringsTheOtherInputTables` (Android): the same. It compiles, but it did not run.
