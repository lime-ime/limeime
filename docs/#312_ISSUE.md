# Issue #312: Android: a word from another app is called saved although it is not

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/312
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: wrong or lost data, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 5.0.x at the latest
- Platforms: Android
- Last reconciled: 2026-12-24

## Problem statement

The dialog for a word or a related pair from another app always says that the entry was added. If the database is busy with an import or a restore, nothing is saved.

**Correction, 2026-12-24:** in 6.1.38 no user could reach this dialog. Since 6.0.0 LIME opened the dialog for a file import when
a text was shared, and that always ended in an error. So the fault was in the code, but the steps of the issue do not
show it. The dialog for a word opens again since the repair of the shared text, and only then this repair is needed.
That repair also found a case that was left: if the word was already in the table with another code and the new row
could not be saved, LIME still said that it was added. Now the word is looked up together with its code.

## Reproduction and evidence

- Read in the code of 6.1.38.
- The new test fails in a run with only this repair taken back.

## Affected platforms

- Android: yes.
- iOS: this dialog does not exist there.

## Root cause

`ImportDialog` calls `ManageImController`, which catches all errors, and then shows `import_word_success` or `import_related_success` in every case.

## Fix

- The controller tells if the entry was saved.
- If not, the dialog stays open with the text of the user and says so.

What stays as it was: the dialog itself.

Commits: `53023836`.

## Why no regression test found it

- `ArchitectureComplianceTest.testImportDialogUsesListenerPattern` reads only the source code.
- `ImportDialogTest` does not add a word while the database is busy.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `add_saysIfNothingWasSaved` | Android | yes, in a run with only this repair taken back |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The complete Android test set on this branch: 1,365 passed, 0 failed, 8 not run.
- [ ] The steps by hand from another app during an import.

## Known limits

- None known.
