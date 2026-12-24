# Issue #311: Android: a backup does not have the input method in use

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/311
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: missing message or small loss, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.1.12, when the settings got their own file in the backup
- Platforms: Android
- Last reconciled: 2026-12-24

## Problem statement

The backup has the database and the settings, but not the setting for the input method in use. After a restore, LIME uses another one until the user chooses again.

## Reproduction and evidence

- The new test failed on the code before the repair in a run: it expected the two input methods of the test, but there was no value.
- The real app before and after the repair, with a backup and a restore.

## Affected platforms

- Android: yes.
- iOS: no. Its list of settings has the input method in use (`active_im`).

## Root cause

`PreferenceBackupAdapter` has a fixed list of settings, and `keyboard_list` is not in it. The older complete copy of the settings has it, but it is ignored if the new one can be read.

## Fix

- `keyboard_list` is part of the backup.
- A backup without it keeps the present input method.

What stays as it was: all other settings.

Commits: `9adef4d0`.

## Why no regression test found it

- `PreferenceBackupAdapterTest` and `IntegrationTestBackupRestore.test_5_6_10` and `test_5_6_11` test only the settings in their own fixed list. The missing one is not in that list either.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `fault9_backupOfSettingsHasTheInputMethodInUse` | Android | yes, in a run on the code before the repair |
| `fault9_backupWithoutInputMethodKeepsThePresentOne` | Android | not run there; only concluded from reading the old code |
| `fault9_oldBackupWithoutInputMethodKeepsThePresentOne` | Android | not run there; only concluded from reading the old code |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] Backup, choice of another input method and restore in the real app.
- [x] The complete Android test set on this branch: 1,365 passed, 0 failed, 8 not run.

## Known limits

- Backups of older versions do not have this setting.
