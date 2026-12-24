# Issue #332: Android: editing an entry changes its code to lower case

Issue: https://github.com/lime-ime/limeime/issues/332

Android, found in the code of LIME 6.1.38, since 6.1.12, the first version with this sheet. Repaired with pull request #320, not in a release yet.

## Problem

The edit sheet shows the code of an entry in lower case and writes it back when the user saves, also if only the score was changed.

- A run with only this repair taken back showed it: the entry `ABC` was saved as `abc`.

## Root cause

`ManageImEditSheet` fills the field with `Mapping.getCode()`, which returns the code in lower case for the search.

## Fix

- The sheet shows and saves the code as it is in the table.

Not changed: the search, which uses lower case.

## Why no test found it

- `ManageImEditDialogTest` looks only if the class, its methods and its layout exist.
- There was no test with an upper case code.
- For 6.1.38, GitHub ran no app tests at all.

## Tests

| Test | Platform | On the old code | On GitHub for each pull request |
|---|---|---|---|
| `openSheet_savesTheEntryAfterATurnOfThePhone` | Android | yes, in a run with only this repair taken back | yes, after the merge of #320 |

## Verification

- [x] Complete test set on the final code: Android 1,347 passed, 0 failed, 8 not run.
- [x] Run the test with only this change taken back: failed as expected.

## Known limits

- Codes that were already changed stay in lower case.
