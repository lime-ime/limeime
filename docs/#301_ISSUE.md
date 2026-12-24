# Issue #301: iOS: related words cannot be imported

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/301
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: data loss, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.1.12, the first iOS release
- Platforms: iOS
- Last reconciled: 2026-12-24

## Problem statement

The row "關聯字庫" on the install page is locked as soon as there are related words, and LIME itself fills them at every start. Behind this lock there is a second fault: the import gives the ZIP itself to SQLite, empties the table and shows a success.

## Reproduction and evidence

- Any iPhone with 6.1.38: open the install page; the row says "已安裝" and does not open.
- Automatic tests on the code before the repair called the import itself: the table was empty afterwards, for both sets of column names, for a full disk and for a refused file.

## Affected platforms

- Android: the related import works there; it has other faults ([#302](./%23302_ISSUE.md), [#303](./%23303_ISSUE.md)).
- iOS: yes.

## Root cause

- `IMInstallView` disables the row with `relatedInstalled`, while `seedRelatedIfNeeded` fills the table at every start.
- It then calls `importDbRelated` with the ZIP. `LimeDB.importDb` clears `related`; the ATTACH fails inside `try?`; the view shows "關聯字庫匯入完成".
- Our first repair read the column `base_score`, while the supplied list has `basescore`. This was corrected in the same work and was never released.

## Fix

- The row can always be opened. A message says before the import that the words of LIME are replaced and those of the user stay.
- The ZIP is unpacked and checked first, both sets of column names work, and everything happens in one transaction.
- Learned and added pairs stay, also those that only the keyboard has so far.
- The keyboard receives the new words.

What stays as it was: the supplied related words and the time when LIME fills an empty table.

Commits: `b005b568`, `9c6e5bdf`, `2d484736`.

## Why no regression test found it

- `testDBServerImportBackupRelatedDb`, `testDBServerImportDbRelatedWithUncompressedDatabase` and `testDBServerExportZippedDbRelatedAndImportWithDataConsistency` end with an assertion that is always true.
- They imported into another server object than the one they had filled, so the result was not compared.
- `LimeDBTest.testLimeDBImportDbRelatedDelegatesToImportDb` used a plain database, not the ZIP that a user chooses.
- There was no test of the locked row on the install page.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `testFault13ImportOfRelatedReachesAppAndKeyboard` | iOS | yes, in a run on the code before the repair |
| `testFault13ImportAcceptsTheColumnNamesOfTheBundledDatabase` | iOS | yes, in a run on the code before the repair |
| `testFault5RefusedImportOfRelatedKeepsTheOldPairs` | iOS | yes, in a run on the code before the repair |
| `testFault5ImportOfRelatedOnFullDiskKeepsTheOldPairs` | iOS | yes, in a run on the code before the repair |
| `testFault14ImportOfRelatedKeepsLearnedAndAddedPairs` | iOS | yes, in a run on the code before the repair |
| `testFault14ImportKeepsPairsThatOnlyTheKeyboardHas` | iOS | yes, in a run on the code before the repair |
| `testImportOfRelatedOverTheSuppliedWordsKeepsThoseOfTheUser` | iOS | not run there; only concluded from reading the old code |
| `RelatedImportUITest/testRelatedWordsCanBeImportedAlthoughThereAreSome` | iOS | not run there; only concluded from reading the old code |

The gate for pull requests runs all tests of `DataSafetyTest`. It does not run `RelatedImportUITest`.

## Verification done and still open

- [x] The UI test `testRelatedWordsCanBeImportedAlthoughThereAreSome` passed on the repaired app.
- [x] The complete iOS test set on this branch: 1,339 passed, 0 failed, 5 skipped.
- [ ] The test plan switches the UI tests off. So the test of the locked row runs only by hand.

## Known limits

- A learned pair that the user deleted in the app can come back once if the keyboard had not handed it over yet.
