# Issue #337: iOS: the keyboard takes over no new table if the app has an older database again

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/337
- State: **seen on a simulator after our own tests; repaired with pull request #339 and tested on the simulator. The repair is also in pull request #349, not merged and not in a release yet**
- Classification: wrong or old data in the keyboard, found in a picture test of another repair
- Affected release: LIME 6.1.38 by reading its code; the state itself was seen on the code before the pull request with the repair of #306
- Platforms: iOS
- Last reconciled: 2026-12-24

## Problem statement

The app counts the changes of each table, and the keyboard remembers the last number that it took over. If the app gets an older database, its number is lower. The keyboard then stopped at this table with an error. The user saw no message, a newly imported table did not arrive, and all tables after it in the alphabet did not arrive either.

**The way for a user was only read in the code. It was not run.** The state that we saw came from our own tests.

Related: [#306](./%23306_ISSUE.md), a restore that does not reach the keyboard. Its repair closes the only way for a user that we found, but it does not repair a phone that is in this state already.

## Reproduction and evidence

- Seen on the iOS 18.1 simulator: the keyboard had number 8 of 輕鬆 and the app had 7. 注音 was empty in the keyboard, although the app had it.
- The row numbers prove the way back: each import gets 14,422 new ones. The keyboard had those of the 8th import, and the app those of its 7th.
- Cause there, concluded from the code and the times of the runs: three tests in `LimeDBTest` save the real database of the app and put it back. They copied only `lime.db`, and the last import was still in `lime.db-wal`.
- Way for a user in 6.1.38, only read: make a backup on the iPhone and restore it once. Import a table again a few times and open the keyboard. Restore the same backup again, and LIME ends or the storage is full after the file is replaced and before its new mark is written. Then import a table.
- No way, only read: a table that is removed and downloaded again, a complete restore, and 還原預設資料庫. An Android backup or the default database without its mark is repaired by the app itself.

## Affected platforms

- iOS: yes.
- Android: no. There is only one database.

## Root cause

`TableSyncEngine.applyFencedTable` looks only for changes with a higher number than its own. With a lower number it found none and threw `markedUnfencedRevisionGap`. This error ended the scan, so the other tables, the learned words for the app and, since the repair of #304, the backup had to wait too. Each scan ended the same way.

## Fix

- If the number of the app is lower, the keyboard takes the table of the app and its number.
- Words with a higher learned score than in the app stay, and the app gets them.
- If the table is empty in the app, the learned words are only saved. They come back with an import that keeps the learned words.
- An error in one table no longer stops the others. This is safe, because each table has its own transaction. The scan still reports the error, tries the table again next time, and makes no backup and hands over no learned words until all tables are there.
- The three tests put back the database with its newest data.

What stays as it was: equal and higher numbers, and a restore with a new mark.

Commits: `8b37986c` (tests), `df303f13`.

## Why no regression test found it

- No test gave the app an older database without the mark of a restore.
- `testSameGenerationAndEpochNoOpsEvenWhenRevisionsDiffer` has different numbers, but the scan ends before it looks at them.
- The helper of the three tests did not check that the newest data came back.
- A keyboard test on the same simulator deletes the number of the one table that it needs. So it did not see a wrong number of another table.

## Regression tests now

| Test | Class | Failed on the old code? |
|---|---|---|
| `testKeyboardFollowsAnAppWhoseNumbersWentBack` | `DataSafetyTest` | yes, in a run on the code before the repair |
| `testNewTableArrivesAlthoughTheNumberOfAnotherOneWentBack` (the seen state, made by code) | `DataSafetyTest` | yes, in a run on the code before the repair |
| `testLearnedWordsWaitIfTheAppHasRemovedTheirTable` | `DataSafetyTest` | yes, in a run on the code before the repair |
| `testTableWithAnErrorDoesNotStopTheOthers` | `DataSafetyTest` | yes, in a run on the code before the repair |
| `testLiveDatabaseComesBackWithItsNewestData` | `LimeDBTest` | yes, in a run on the code before the repair |

The gate for pull requests runs all tests of `DataSafetyTest`. The last test is not in the gate.

## Verification done and still open

- [x] Syntax of the three changed files, and the check for tests that cannot fail.
- [x] The new query on a copy of the seen state: it finds only the words that the app does not have, in 0.03 seconds for 14,000 words.
- [x] The five tests: all fail on the code before the repair (788ef451), all pass with it.
- [x] The complete iOS test set: 1,344 passed, 0 failed, 5 skipped. In the state of #349: 1,413 passed, 0 failed, 5 skipped.
- [x] The real app and keyboard on the iOS 18.1 simulator, with the state made by code: the keyboard remembers number 8 of one table, and the app has no number for it. Without the repair, 注音 is imported and the keyboard has 0 of its rows, `su3` gives no word, and the error is the one from above. After an update to the repair, without a new import, all 34,754 rows arrive and `su3` gives 你.
- [ ] The way of a user in the real app 6.1.38.
- [ ] A phone that was restored from iCloud or from a computer. This needs a real phone.

## Known limits

- Two equal numbers with different tables are not noticed. This needs an app that went back and reached the old number before the keyboard was opened. The next import repairs it.
- The same holds for the number of all publications. If it is equal by chance, the keyboard waits for the next change in the app.
- The keyboard cannot know if the user wanted to lose the learned words. So words come back that an import without "keep learning" had removed only in the app.
