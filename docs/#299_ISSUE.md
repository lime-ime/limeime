# Issue #299: An edit or a delete on an open page after a restore changes another entry

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/299
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: data loss, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there on Android since 6.0.0 at the latest, on iOS since its first release 6.1.12
- Platforms: Android and iOS
- Last reconciled: 2026-12-24

## Problem statement

The pages for related words and for the words of a table remember only the row number. If the database is replaced while a page, an edit sheet or a delete question is open, this number can belong to another entry. Saving or deleting then changes that one.

## Reproduction and evidence

- Automatic tests on the code of 6.1.38: another pair was overwritten and another word was deleted, on both platforms.
- Real 6.1.38 apps: the open page overwrote another pair. For these pictures the row numbers were changed by a script while the page was open; it was not a complete restore by hand.

## Affected platforms

- Android: yes.
- iOS: yes.

## Root cause

- Android: `updateRecord`, `deleteRecord`, `updateRelatedPhrase` and `deleteRelatedPhrase` in `ManageImController` use `_id = ?` only.
- iOS: the same in `LimeDB`.
- An edit also wrote the old score of the page back, so a score that grew in the meantime was lost.

## Fix

- An entry is found by its words, not only by its number. If it is gone, nothing changes and the user sees a message.
- The lists load again after a restore, a reset or an import.
- An edit that does not change the score keeps a score that grew.
- A delete removes a pair completely if it is there twice.

What stays as it was: the look of the pages, and edits on a page that is up to date.

Commits: `9bae6fa9`, `53023836`.

## Why no regression test found it

- iOS `testUpdateRelatedAfterAdd`, `testDeleteRelatedAfterAdd`, `testUpdateRecordAfterAdd` and `testDeleteRecordAfterAdd` never replaced the database between loading and saving.
- Android `ManageRelatedDeletionRefreshTest.removeRelatedKeepsSubmittedPageImmutableUntilRefresh` even expected a delete by the row number.
- Android `ManageRelatedEditDialogTest` and `ManageImEditDialogTest` looked only if classes, methods and layouts exist.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `openPage_changesOnlyItsOwnPair` | Android | yes, in a run on the code before the repair |
| `openPage_changesOnlyItsOwnWord` | Android | yes, in a run on the code before the repair |
| `openPage_keepsANewScoreAndDeletesAPairThatIsThereTwice` | Android | yes, in a run with only this repair taken back |
| `testOpenPageChangesOnlyItsOwnPair` | iOS | yes, in a run on the code before the repair |
| `testOpenPageChangesOnlyItsOwnWord` | iOS | yes, in a run with only this repair taken back |
| `testOpenPageKeepsAScoreThatGrew` | iOS | yes, in a run with only this repair taken back |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The real apps before and after.
- [x] The complete Android test set on this branch: 1,365 passed, 0 failed, 8 not run.
- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.

## Known limits

- A candidate that is picked in the keyboard just after the database was replaced still gets its score by the row number. This is very rare.
