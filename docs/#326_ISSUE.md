# Issue #326: Android: adding a related pair again lowers its learned score

Issue: https://github.com/lime-ime/limeime/issues/326

Android, found in the code of LIME 6.1.38, since 6.0.0 at the latest. Repaired with pull request #320, not in a release yet.

## Problem

If the user adds a related pair that is already there, the learned score is replaced by the score of the add page. Text from another app always comes with the score 1.

- A run with only this repair taken back showed it: the score 9 became 1.

## Root cause

`ManageImController.addRelatedPhrase` updates `score` of an existing pair without comparing the two values.

## Fix

- The higher of the two scores stays.

Not changed: the edit page can still set a lower score, because there the user sees and chooses it.

## Why no test found it

- Two integration tests added the pair 測試／試測 once, never a pair that already had a learned score.
- `LimeDBTest.testLimeDBAddOrUpdateRelatedPhraseRecordScoreBranches` tests learning in the keyboard, not the add page.
- For 6.1.38, GitHub ran no app tests at all.

## Tests

| Test | Platform | On the old code | On GitHub for each pull request |
|---|---|---|---|
| `addedRelatedPair_neverLowersTheLearnedScore` | Android | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |

## Verification

- [x] Complete test set on the final code: Android 1,347 passed, 0 failed, 8 not run.
- [x] Run the test with only this repair taken back: failed as expected.
