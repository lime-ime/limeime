# Issue #458: A restored learned score is lost when the input method is removed before the keyboard syncs

Issue: https://github.com/lime-ime/limeime/issues/458

## Current status

The repair is in `master`. It is not in a release yet.

## Problem statement

After a backup is restored, a learned score can exist only in the app's database until the keyboard synchronizes. If the input method is removed before that, with 「刪除時備份已學習記錄」 on, the score is not saved and does not return at the next install.

Expected: the score is kept and reaches the keyboard and the app. Actual: it is lost.

## Reproduction and evidence

One run at `6168ce13` on an iOS 18.1 Simulator, at the database and synchronization layer, with synthetic data. In the first and third case the keyboard had not been started before the removal. Four cases:

| Case | Without the repair |
|---|---|
| Removed before the keyboard synced | restored row lost (test failed) |
| Keyboard synced before the removal | row kept |
| Before the sync, with a second row edited in the editor | edited row kept, restored row lost (the test asserts this) |
| Removal without keeping learned words | nothing saved, as intended |

## Affected platforms

iOS. 6.1.38 and 6.1.39 by reading the source of their tags; neither release was run. Android was not examined.

## Root cause

Removal saved only rows that had an editor record. A score that came from a restore or an import can have none. It was deleted from the app without being saved, and the keyboard did not have it yet.

## Fix

- In the removal transaction, rows with a score above zero and no editor record are also saved, marked as coming from the app (`edit_rev` 0 in the existing table `im_removal_edit`).
- When the keyboard applies the removal, such a row only fills a key that the keyboard's own backup does not have. An edit or a delete made in the editor wins.
- No new table or column. The database format and `lime.db` are unchanged.

## What stays the same

- A removal without keeping learned words saves nothing new.
- Rows with score zero, or with an empty code or word, are not saved this way.
- No feature is switched off, hidden or limited.

## Why no regression test found it

The tests covered rows edited in the editor, removal after a synchronization, and restore on its own. None restored a row and then removed the input method before the keyboard synchronized.

## Regression tests now

All in `LimeTests/DataSafetyTest`:

- `testRestoredUnfencedScoreSurvivesRemovalBeforeKeyboardSync` (the test for this fault)
- `testRestoredScoreSyncedBeforeRemovalIsRetained`
- `testRestoredUnfencedAndEditorFencedScoresAreRetained`
- `testRestoredScoreIsNotRetainedWhenKeepLearningIsDisabled`
- `testAppFallbackDoesNotReplaceKeyboardLearningAcrossRemovals`
- `testLatestAppScoreReplacesFallbackAfterDeclinedRestore`
- `testIncrementalRemovalWithShippedDatabaseRetainsFallback`
- `testFullCopyPreservesExistingKeyboardBackupValue`
- `testFailedRemovalDoesNotSaveFallback`

The nine tests were run on `6168ce13` without the repair (only the tests added, unchanged; iOS 18.1 Simulator). Five failed and four passed, each result and failure message as written down from the code before the run.

- Failed without the repair: `testRestoredUnfencedScoreSurvivesRemovalBeforeKeyboardSync`, `testRestoredUnfencedAndEditorFencedScoresAreRetained`, `testAppFallbackDoesNotReplaceKeyboardLearningAcrossRemovals`, `testLatestAppScoreReplacesFallbackAfterDeclinedRestore`, `testIncrementalRemovalWithShippedDatabaseRetainsFallback`.
- Passed without the repair, as controls: `testRestoredScoreSyncedBeforeRemovalIsRetained`, `testRestoredScoreIsNotRetainedWhenKeepLearningIsDisabled`, `testFullCopyPreservesExistingKeyboardBackupValue`, `testFailedRemovalDoesNotSaveFallback`.

With this repair alone on `6168ce13`, all nine passed.

## Verification done and still open

Confirmed, on an iOS 18.1 Simulator with Xcode 27.3, on the tree with this repair and the repair for words lost at database replacement:

- 16 focused tests (nine for this repair): 16 passed.
- Seven test suites: 717 tests, 712 passed, 0 failed, 5 skipped.

Confirmed with this repair alone on `6168ce13`, same Simulator and Xcode:

- It builds, and the nine tests pass.
- `DataSafetyTest`, `DBServerTest`, `TableSyncEngineTest`, `SyncMetaStoreTest`, `ColdPublisherTest`: 326 tests, 326 passed, 0 failed, 0 skipped.

Still needs a test:

- A real iPhone and a signed build.
- Upgrade from 6.1.39, including an old keyboard process that stays alive through the upgrade.
- iOS 26 and 27.

## Known limits

- A score that was already lost is not restored. Restoring the old backup again can bring it back.
- If learned words are not restored at an install, a key with no present score keeps its older saved score.
- A backup of the app database that the keyboard never adopted is not read when the keyboard takes over changes table by table. This was already so before the repair. Whether a real device can reach that state is not established.
- The saved rows stay until the keyboard confirms them. Size and time for a large table were not measured.
- Older iOS versions do not read the saved rows from a backup. Whether Android does was not checked.
