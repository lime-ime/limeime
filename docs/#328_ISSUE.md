# Issue #328: iOS: the keyboard deletes its database if it cannot be read for a moment

Issue: https://github.com/lime-ime/limeime/issues/328

iOS, found in the code of LIME 6.1.38, since 6.1.38. Repaired with pull request #320, not in a release yet.

## Problem

When the keyboard starts, it checks its database. Each error, also "busy", counts as damage. Then the keyboard deletes the database and makes it again from the one of the app. Words that only the keyboard had are lost.

- A run with only this repair taken back showed it: a database that was only busy was replaced by a new one, and a word that only the keyboard had was gone. Nobody reported this from a phone.
- Automatic test on the code before the repair: if the last step of the replacement fails, the keyboard has no database at all.

## Root cause

`TableSyncEngine.ensureHotDatabaseUsable` calls `quickCheckOK`, which gives `false` for every error. `installRebuiltHot` removes the old file before it moves the new one.

## Fix

- Only real damage leads to a new database. A busy one stays.
- A damaged file is kept once beside the new one, and the change is one rename.

Not changed: the way in which the keyboard makes its database from the one of the app.

## Why no test found it

- `testHotRebuildFromLiveColdKeepsAcceptedLearningAndMetadata` and `testHotRebuildRechecksEpochBeforeInstall` start without a file. No test had a busy or a damaged one.
- The fault needs a second process at the same moment.
- For 6.1.38, GitHub ran no app tests at all.

## Tests

| Test | Platform | On the old code | On GitHub for each pull request |
|---|---|---|---|
| `testBusyKeyboardDatabaseIsNotReplaced` | iOS | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `testDamagedKeyboardDatabaseIsKeptAndReplaced` | iOS | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `testDamagedKeyboardDatabaseStaysIfTheMoveFails` | iOS | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `testFault3KeyboardWithFailedMoveKeepsItsOldData` | iOS | yes, in a run on the code before the repair | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |

## Verification

- [x] Complete test set on the final code: iOS 1,307 passed, 0 failed, 5 skipped.
- [x] Run the first test with only this repair taken back: failed as expected.

## Known limits

- Learned words in a file that is really damaged cannot be read automatically; the file is kept.
