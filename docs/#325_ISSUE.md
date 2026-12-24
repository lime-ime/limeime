# Issue #325: Android: the switch "keep learned words when deleting" has no effect

Issue: https://github.com/lime-ime/limeime/issues/325

Android, found in the code of LIME 6.1.38, since 6.1.12, the first version with this screen. Repaired with pull request #320, not in a release yet.

## Problem

The page of an input method has a switch that promises to save the learned words when the table is removed. The switch does nothing, and the words are deleted for good.

- Read in the code of 6.1.38: the value of the switch goes into a variable that nobody uses.
- A run with only this repair taken back showed it: the learned word did not come back after the table was removed and imported again.

## Root cause

`ImDetailFragment` reads `backupLearning` and then calls `clearTable(table)`, which does not know the switch. `SetupImController.clearTable(table, true)` could save the words, but this screen does not call it.

## Fix

- The screen gives the value of the switch to the removal.
- If the learned words cannot be saved, the table is not removed.

Not changed: with the switch off, the learned words are deleted as before.

## Why no test found it

- `IntegrationTestBackupRestore.test_5_5_ExplicitBackupOnClearTable` and three similar tests called `SetupImController.clearTable(table, true)` directly. The screen does not use this method.
- They only asserted that the table is empty afterwards, not that the learned words are saved.
- `test_5_6_8_BackupRestoreUserRecordsPair` tested only the way back during an import.
- For 6.1.38, GitHub ran no app tests at all.

## Tests

| Test | Platform | On the old code | On GitHub for each pull request |
|---|---|---|---|
| `learned_removedTableComesBackWithTheLearnedWords` | Android | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `learned_savedWordsStayUntilTheyAreBack` | Android | not run there | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |

## Verification

- [x] Complete test set on the final code: Android 1,347 passed, 0 failed, 8 not run.
- [x] Run the first test with only this repair taken back: failed as expected.
- [ ] The steps by hand on the screen; the new test calls the controller that the screen uses.

## Known limits

- Words that 6.1.38 already deleted cannot be brought back.
