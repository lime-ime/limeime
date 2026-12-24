# Issue #307: iOS: "keep learning" loses the learned words in an import over an installed table

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/307
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: data loss, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.1.30 for the handling with two databases
- Platforms: iOS
- Last reconciled: 2026-12-24

## Problem statement

The keyboard has learned words that the app does not have yet. An import over an installed table with "keep learning" replaced the table of the keyboard without saving them. Also, a second removal of the table replaced the saved words by an empty copy.

## Reproduction and evidence

- Automatic test on the code before the repair: two learned words of the keyboard were missing after the import; only the new word was there.
- The loss at a second removal was found by reading. Its test was not run on the old code.

## Affected platforms

- iOS: yes.
- Android: another fault with the same switch.

## Root cause

The keyboard saved learned words only for a removal, not for an import (`TableSyncEngine`, lifecycle intents). `backupUserRecords` replaced an earlier saved copy without looking if its words were back in the table.

## Fix

- An import with "keep learning" first saves the learned words of the keyboard and puts them back afterwards.
- A saved copy goes away only after its words are back. Two copies are joined, and the higher score wins.

What stays as it was: without "keep learning", an import still replaces everything.

Commits: `08f9bea1`, `cabe90e4`.

## Why no regression test found it

- `TableSyncEngineTest.testLifecycleImportWithRestoreRestoresHotUserTableAfterCopy` made the saved copy by hand, so it did not notice that the app never makes one.
- `testLifecycleDeleteThenReimportRoundTripPreservesLearnedScores` and `testCloudIMInstallBackupAndRestoreLearningThroughSettingsImport` always removed the table first.
- No test imported over an installed table or removed it twice.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `testFault14bImportOverInstalledTableKeepsWordsThatOnlyTheKeyboardHas` | iOS | yes, in a run on the code before the repair |
| `testLearnedWordsStaySavedUntilTheyAreBack` | iOS | not run there; only concluded from reading the old code |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.
- [ ] The steps by hand with the real keyboard.

## Known limits

- A word that the user deleted in the app can come back once if the keyboard still had it.
