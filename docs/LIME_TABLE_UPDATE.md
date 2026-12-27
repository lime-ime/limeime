# Table versions and updates

Design only. Nothing here is built. **[owner]** = said by the owner. **[proposed]** = not decided. **[exists]** = in the code of `lime7`.

## 1. Decided

- **[owner]** Each input table gets incremental updates, not only 三碼 and 行列.
- **[owner]** The base is the full table on `master`, with one upgrade package that is a diff against it.
- **[owner]** The model is the firmware update of Zigbee. A package has two version codes:
  - **Offer code:** decides if a table gets the package. `0xFFFFFFFF` means all versions.
  - **Table version:** what the table reports after the update. It can differ from the offer code. It is always a real number, never `0xFFFFFFFF`. It is in `manifest.json` of the package, and LIME writes it into `lime.db` in the same transaction as the rows.
- **[owner]** A table without a valid version code is legacy and is always upgraded. If its data did not change, this first upgrade can be only the schema or the version code.
- **[owner]** 大易 never changes, so it gets no data updates.
- **[owner]** The user's own words, edits, deletions and learning stay.

## Scope: one input method

**[owner]** The design is about each input method (IM) database inside `lime.db`. The same place and the same download as today's install are used: one file for each input method, on GitHub.

**My reading of the owner's words**, to be confirmed:

- Each input method has its own version code, stored in `lime.db` with its table. There is no copy of it elsewhere on the device.
- One package upgrades one input method.
- An upgrade never replaces or upgrades `lime.db` as a whole. It leaves the other input methods, the language model and the learning alone.
- A schema change in a first upgrade is limited to what that input method needs. The version codes need none: they are rows of `im`. **One addition is for all tables at once:** the record of the user's decisions (section 6). It is one new table, which lime-core adds to `lime.db`, not a package.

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

## 3. The package and the manifest

**[proposed]** An upgrade package is a `.limedb` ZIP file with `manifest.json` and `diff.db`. It extends the manifest of the backup package of lime-core (`package.rs`, format 2) **[exists]**: a new `kind`, and new fields for each table. The present `version` of a table is a text, so the codes get their own names.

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
      "added": 25, "changed": 4, "removed": 6
    }
  },
  "files": [ { "path": "diff.db", "role": "database", "size": 4096, "sha256": "…" } ]
}
```

`rows_sha256` is the SHA-256 of the sorted lines of code, word and `basescore` of the official rows. **[proposed]** `tables` has one entry, because a package upgrades one input method. An older LIME refuses this `kind`.

## 4. The diff **[proposed]**

- There is one diff for each table, always from the full table on `master`. It holds the final state of each row that any release since that full table added, changed or removed.
- So it works from each version since that full table, and a second application changes nothing.
- A row that a release added and a later one removed is in the list of removals, although the full table does not have it.
- An update changes the word list and `basescore`. It keeps the user's scores and the model.
- When a diff is too big, a new full table goes to `master`, with one last diff from the old one.
- **Order:** candidates with the same `basescore` follow `_id`. lime-core must place added rows so that the order is that of the full new table.

## 5. Legacy tables **[proposed]**

1. If the checksum of the codes and words is that of a known release, no row is the user's. Only the official changes, the schema and the code are applied.
2. Else each row has one of three kinds:

| The row is | It is | Action |
|---|---|---|
| In the new table | Official | Set to the new state |
| Only in an older release | An old official row | Removed |
| In neither | The user's | Kept |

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

- An official row that the user deleted looks like a row that the user never had, so it can come back.
- A row that the user added and that an old release also had is taken as official.
- Releases that were never committed to git are unknown, so their rows look like the user's.

## 6. The user's rows after the first upgrade

Today `lime.db` does not mark them **[exists]**. A table row has `code`, `word`, `score` and `basescore`. A row that the user adds gets no `basescore`, but an edit keeps the old one, and a delete leaves no record. `related` has `pair_decision` for this; input tables have nothing.

**[proposed]** lime-core adds a record of the user's decisions for input tables, in the way of `pair_decision`: table, code, word, added or removed, and the time. An edit is a removal and an addition. An update never changes a row against this record. lime-core owns the schema, and dime must agree.

## 7. 大易 **[proposed]**

By the legacy rule, 大易 gets the version code once, with a package that changes no row. After that there is no package for it.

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
- `Database/update-index.json`: for each full-table file its offer code, table version, base, and the size and SHA-256 of the full table and the diff. LIME decides from it without a download of the packages. If it differs from the manifest, the manifest counts.
- The full tables keep their places and names, so **the links of LIME 6 do not change**.

The version codes of the packages are in their manifests and in the index. The code of an installed table is only in `lime.db`.

**Checks before publication [proposed]:** the full table plus the diff equals the new table, rows and order; a second application changes nothing; each earlier release can be upgraded; the codes follow section 2; **a package whose manifest differs from the index is refused**.

**Way back [proposed]:** to go back, publish the rows of the previous diff again with a higher code.

## 9. The user

**Today [exists]:** for 倉頡, 注音 and 行列, LIME 7 shows 有新版字根 and 更新, and downloads the whole table. The versions are built into the app. The code: `SetupImController.updateTable` and `SharedTables.java` (Android), `IMStoreView.update` and `IMOlderTable` in `IMCatalog.swift` (iPhone). Learned words and the user's settings stay.

**[owner]** The user can turn on automatic upgrade for each input method. LIME then checks and updates when it does the daily sync.

- One switch for each input method, **off by default**. Its label is not approved.
- Without the switch, the daily run only checks, and 更新碼表 shows that an upgrade is there. The update then runs on a tap.
- 更新碼表 is on the page of the input method and in the download list, with 有新版字根 when the index offers a package.
- **The keyboard never checks and never downloads.**

**[proposed]**

- **The daily run upgrades the tables first and then syncs**, so that the bridge gets the new version.
- If the sync is off but a switch is on, the same daily run still does the table check.
- **A failed upgrade never stops the sync.** The old table stays, and the next run tries again.
- The switch is a synced setting of the phone group. The same switch on the desktop is not decided.
- An upgrade runs in one transaction. It uses the present download, learning and settings steps.
- **A table is not changed while the user composes with it.** The change waits until the composition ends.
- **iPhone:** the app downloads and upgrades its database, never the keyboard. Then it marks the table as replaced (`DBServer.markTableReplaced`) and publishes (`ColdPublisher`). The keyboard copies the table when it opens (`TableSyncEngine.applyFencedTable`) **[exists]**. That copy keeps waiting row learning of `related` only, so it must keep it for input tables too **[to build]**. iOS does not promise a daily run.
- **Android:** the daily job of the sync does the run. The keyboard reads the new table after its caches are cleared.
- Without a network there is no offer and no error.

## 10. Sync and DIME **[proposed]**

With the sync (`docs/LIME_MERGE_SYNC.md`, branch `jrywu/docs-merge-sync`): **the newer official version wins**. The official rows and `tableversion` of the higher code are taken together, and the user's rows and decisions of both sides are kept. Today a LIME target keeps its own `im` rows, so lime-core must change this. The 大易 of Windows stays out of the sync.

The rules for the diff, the codes, the checksums and the user's rows are in lime-core, for LIME and DIME. Each product has its own download and pages.

## 11. Tests **[proposed]**

First 三碼 and 行列.

| Test | Expected |
|---|---|
| Upgrade from each release in the git history | The official rows equal the new full table, in order |
| Apply the diff twice | No change the second time |
| A row added in one release and removed in the next | Gone after the upgrade |
| Legacy table equal to a release | Only the changes and the code |
| Own word, edited row, deleted row, learned word, then update | All stay |
| Forced package, twice | Applied once |
| Offer code lower, equal and higher than the table version | Only the higher one is applied |
| Manifest differs from the index, or table version is `0xFFFFFFFF` | Refused before publication |
| Stop during the update; no network | The old table stays |
| 大易 | Gets the code once, no row changes |
| Upgrade one input method | The other tables, the language model and the learning are unchanged |
| Table of the user with the same name | Not touched |
| Sync of an old and a new version | The new official rows, the user's rows of both |
| LIME 6 download | Works as today |
| Switch off, upgrade offered, daily run | No table changes; 更新碼表 shows the upgrade |
| Switch on for one input method | Only that one is upgraded |
| Sync on and switch on | Upgrade first, then sync; the bridge has the new version |
| Sync off, switch on | The table is still upgraded |
| Download or upgrade fails in the daily run | The old table stays; the sync completes |
| Daily run while the user composes | The table changes after the composition ends |
| iPhone, Full Access on and off, after the app upgraded | The keyboard has the new table at its next open; waiting learning stays |
| Switch synced to a second phone | It has the same switch for that input method |

## Open points for the owner

1. Should 大易 get the version code once, as section 7 proposes?
2. Is it acceptable that an official row that the user deleted in the past can come back at the first upgrade?
3. With the sync off and each switch off there is no daily run, so should LIME check when the user opens the page of an input method?
4. Should the diffs start from the tables in `Database/lime7/` for 倉頡, 注音 and 行列, after `lime7` is on `master`?
5. Is a diff too big when it passes half the size of the full table?
