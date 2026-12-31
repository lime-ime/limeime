# Issue #438: LIME 7 Android ships the LIME 6 database beside the shared lime.db

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/438
- State: **confirmed defect; repaired, not merged**
- Affected: LIME 7 on Android, `lime7` at `ce7e39e4`. LIME 6 is not affected.
- Platforms: Android. The iPhone app had one `lime.db` in a build with the model; a build without it took the LIME 6 file, which #429 ended.
- Related: #428, the branch of the downloaded tables. #440, the version name of a nightly.

## Problem statement

The APK had two files named `lime.db`: `assets/lime.db`, the shared database with the language model, and `res/raw/lime.db`, the LIME 6 database without `ngram`. It also had `res/raw/dictionary.db`, a second database with supplied data. 匯入預設字庫 read the LIME 6 file: it put the 93,301 rows of the old table `related` into the database, which LIME 7 does not show, and the next first start removed them again. A plain Gradle build made no LIME 7 at all: without `-Plime7Model` it had no model.

## Root cause

The model database was added for LIME 7 beside the resources of LIME 6. Readers were not moved, the resources stayed in the package, and the build kept LIME 6 as its default.

## Fix

- Every build of `lime7` is LIME 7. The Gradle task `makeLimeDatabase` runs `scripts/phone_database.py` and packages its `lime.db`; the build stops if lime-core or the database cannot be made.
- The app sources have no `lime.db` and no `dictionary.db`. The English words are in `lime.db`; `Database/dictionary.db` is only an input of the script. The LIME 6 `lime.db` is a seed of the Android tests.
- 匯入預設字庫 calls `lime_pair_restore` with the supplied `lime.db`. It brings back the deleted pairs of the model. No row is added; uses, order and the pairs of the user stay.
- The normal builds of both phones download tables from the branch `lime7` (#428).
- The iPhone takes `lime.db` only from the folder of the script (the build step of #429).

`blank.db` and `blankrelated.db` are empty files that LIME fills when it exports one table or the related words. `related_released.bin` is the list of related words that LIME 6 supplied; an update needs it to keep the pairs that the user learned or changed. LIME 7 needs all three. None is a database with supplied data.

## Regression tests now

- A check of the finished APK: one supplied database, `assets/lime.db`, with 603,758 rows of `ngram`, `liblimecore.so` for four ABIs and the license text of the model. It fails on the APK of `ce7e39e4`.
- `NextWordTest.theDefaultRelatedWordsBringDeletedSuppliedPairsBack`.
- `scripts/test_one_lime_db.py`: the app sources, the Gradle file, the iPhone build step and the table branch.

## Test results

Run on 2027-01-01 on one arm64 emulator (Android 15), with the code on `lime7` `ccb3650e`.

| Check | Result |
| --- | --- |
| APK check on the debug APK; on the APK of `ce7e39e4` | passes; fails |
| New Android tests | 13 of 13 passed |
| `theDefaultRelatedWordsBringDeletedSuppliedPairsBack` without `lime_pair_restore` | fails, as it must |
| Unit tests | 75 passed |
| Script tests | 30 passed |
| Upgrade from a LIME 6 debug build of `master` with a learned pair, a learned word and a deleted supplied pair | all three kept |
| `-PlimeNightly` | the label is in the version name and on the setup page |

The complete set did not finish on the final code, because from then on only new tests are run. Two partial runs:

- The classes that the change touches, stopped after 577 of 612 tests: 14 failed. After test corrections 13 of them passed. `LDQPHostTest.learnedPhraseAppearsWithoutRestart` timed out again in the input injection of the emulator, on a Mac with a load above 150.
- The complete set, stopped after 718 tests: 709 passed, 7 skipped, 2 failed. `ArchitectureComplianceTest.nobodyUsesTheSqliteOfAndroid` failed because a test used the SQLite of Android; this is corrected and compiles, and the test did not run again. `IntegrationTestBackupRestore.test_5_6_7_TxtTableBackupRestoreWorkflow` found 0 of 10 words; it had passed in the other run, and the cause is not known.

## Why no regression test found it

The checks of the model looked at `assets/lime.db`. None counted the databases in the finished APK, and no test pressed 匯入預設字庫 in a build with the model. The tests of LIME 7 ran only in a build with a property, so a plain build was never checked.

## Still open

- [ ] Merge.
- [ ] A test on a real phone.
- [ ] Release.
