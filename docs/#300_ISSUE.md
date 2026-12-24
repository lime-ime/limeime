# Issue #300: Android: an edit is lost when the phone is turned

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/300
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: wrong or lost data, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.1.12, the first version with these sheets
- Platforms: Android
- Last reconciled: 2026-12-24

## Problem statement

After a turn of the phone the sheet for adding or editing is still open and shows the text, but "儲存" does nothing. The user believes that the entry is saved.

## Reproduction and evidence

- Real 6.1.38 app: the turned sheet closed and nothing was saved.
- The new test fails with the old sheets in a run.

## Affected platforms

- Android: yes.
- iOS: this fault does not exist there.

## Root cause

`ManageRelatedEditSheet`, `ManageImEditSheet` and the two add sheets get their page through `setFragment`. Android makes the sheet again after a turn and nobody calls `setFragment` then.

## Fix

- The sheets find their page and their entry again after a turn.

What stays as it was: the look of the sheets.

Commits: `53023836`.

## Why no regression test found it

- `ManageRelatedEditDialogTest` and `ManageImEditDialogTest` looked only if classes, methods and layouts exist.
- No test turned the phone with an open sheet.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `openSheet_savesTheEntryAfterATurnOfThePhone` | Android | yes, in a run with only this repair taken back |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The real app before and after.
- [x] The complete Android test set on this branch: 1,365 passed, 0 failed, 8 not run.

## Known limits

- None known.
