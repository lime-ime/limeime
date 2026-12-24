# Issue #302: Android: an import of related words deletes the pairs that the user added or learned

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/302
- State: **confirmed defect; repaired in the same pull request as this report, not in a release yet**
- Classification: data loss, found in our own review of restore, backup, import and export
- Affected release: LIME 6.1.38; the fault is there since 6.0.0 at the latest
- Platforms: Android
- Last reconciled: 2026-12-24

## Problem statement

An import of related words, also of the default ones, replaces the whole table. LIME keeps supplied and personal pairs in one table, so everything that the user added, learned or edited is gone.

## Reproduction and evidence

- Fill the table with a supplied, a learned and an added pair, import another file, and look again.
- Automatic tests on the code before the repair: the learned and added pairs were missing after both kinds of import.

## Affected platforms

- Android: yes.
- iOS: the same code was there, but users could not reach it, because the import of related words was locked ([#301](./%23301_ISSUE.md)).

## Root cause

`LimeDB.importDb` deletes all rows of `related` and copies the rows of the file. Nothing looks at the learned score, or if the pair is one of the supplied ones.

## Fix

- Pairs with a learned score and pairs that are not in LIME's own list stay.
- If the new list has another scale, a pair with a number of the user gets a new number for the same place in the order.
- Everything happens in one transaction.

What stays as it was: supplied pairs that the user never touched are replaced, which is the purpose of the import.

Commits: `681e6e38`, `1419c070`.

## Why no regression test found it

- `testDBServerImportBackupRelatedDb` imported an empty table and asserted nothing.
- `testDBServerExportZippedDbRelatedAndImportWithDataConsistency` and `IntegrationTestSearchServerDBServer.test_5_2_ImportFlowRelated` cleared the table themselves before the import. So the loss could not be seen; one of them only asked for more than zero rows.
- There was no test of "匯入預設字庫" with own pairs.
- At 6.1.38 no app test ran on GitHub for pull requests.

## Regression tests now

The tests are in `DataSafetyTest` of the platform, if nothing else is written.

| Test | Platform | Failed on the old code? |
|---|---|---|
| `fault14_importOfRelatedKeepsLearnedAndAddedPairs` | Android | yes, in a run on the code before the repair |
| `fault14_importOfDefaultRelatedKeepsLearnedPairs` | Android | yes, in a run on the code before the repair |
| `defaultRelated_pairWithANumberOfTheUserKeepsItsPlace` | Android | yes, in a run on the code before the repair |
| `editedRelated_wholeTableKeepsAllEditsAndLearnedScores` | Android | yes, in a run on the code before the repair |
| `editedRelated_pairThatTheNewTableDoesNotHaveKeepsItsPlace` | Android | yes, in a run on the code before the repair |

The gate for pull requests runs all tests of `DataSafetyTest`.

## Verification done and still open

- [x] The complete Android test set on this branch: 1,365 passed, 0 failed, 8 not run.

## Known limits

- A supplied pair that the user deleted comes back with an import, because LIME does not store deletions.
