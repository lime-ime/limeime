# Issue #466: 16 iOS tests fail in the Xcode Cloud test run of 38c5df11

Issue: https://github.com/lime-ime/limeime/issues/466

## Current status

Partly repaired on `lime7`. Three time-outs have no established cause. The full test suite and Xcode Cloud were not run again.

## Problem statement

The Xcode Cloud run for `lime7` commit `38c5df11`, with lime-core `a58623b2`, archived the app. The iOS test action reported 43 failures in 16 tests.

## Reproduction and evidence

The 16 tests were run on an iOS 27.3 simulator in parallel clones: 14 failed and 2 passed.

## Fixed

- Seven phrase-learning tests in `SearchServerTest` expected rows in the input tables. LIME 7 saves a learned phrase in `ngram`. The tests now check the phrases that are sent to lime-core. The checks of the codes and of the table name are removed, because the product no longer writes them.
- Two of these seven also found a real fault, the double count of #467.
- `KeyboardViewControllerTest/testIMDetailViewShowsEditableLimeEndkeyField` expected an old line of source text.

After a learned phrase, its toneless code and its initials code still find it (checked with a temporary test: 你郝 with `sucl` and `sc`).

## Known faults, not changed here

- The 倉頡 order for `amyoo` (#450, #452): `testChineseStaysWhereTheGuessWasRight`, `testEndKeyWritesWhatSpaceWrites`.
- The examples with the real model (#462): `LdModelTest/testTheExamplesWithTheRealModel`.

## Passes locally

- `DataSafetyTest/testImportWorksWhileTheFirstStartAfterAnUpdateCompares`
- `TableUpdateTest/testTheListHasOneTableForEachOfTheThree` (Xcode Cloud reported a locked database)

Why they failed in Xcode Cloud is not established.

## Time-outs: not reproduced, cause not established

- `OrderAsLime6Test/testEachListHasTheOrderOfLime6`
- `LdSearchTest/testAPhraseOnlyInTheModelCountsItsFirstCharacter`
- `SearchServerTest/testLDPickNeverLowersSavedScore`

They timed out while waiting for the learning in the parallel run. All three passed when run one after another without parallel clones, and the first one also passed with extra processor load. An untested idea is that the write of waiting learning in `LdSearch` tries again without a limit while the database looks busy. If learning stalled on a device, the words that wait would be only in memory.

## Root cause

For the repaired tests: they were not changed when LIME 7 moved the learned phrases into `ngram`, or when the settings screen changed the line that reads the end keys.

## What stays the same

No feature or test is switched off, hidden or limited.

## Why no regression test found it

These are regression tests. The failures were reported only by the Xcode Cloud test run, after the changes.

## Regression tests now

The eight repaired tests, and the tests of #467.

## Still open

The time-outs, #450, #452 and #462.
