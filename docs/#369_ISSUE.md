# Issue #369: A picked word without related words is sometimes not learned (Android)

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/369
- State: **confirmed defect; repaired in pull request #370, which is merged; not in a release yet**
- Repair: commit `01e34d39`
- Classification: learning lost. Saved data is not changed or lost.
- Affected release: LIME 6.1.38, by reading its code. Older releases were not checked.
- Platforms: Android. iOS is not affected, by reading the code.
- Related: #368, found by the same tests and with a cause of its own
- Last reconciled: 2026-12-25

## Problem statement

After a pick, LIME raises the score of the word and keeps the word for the pairs of related words. If the word has no related words, both could be missing for this pick. The text itself was right.

No user has reported this. It was found when a test for #368 failed at an earlier step: 好 was in the text, but its score stayed 0.

## Root cause

- `LIMEService.commitTyped` puts the pick into the field `committedCandidate`, starts the search for related words and then reads the field again for the learning.
- The search runs on another thread. If it finds nothing, it sets the field to null.
- If this comes before the learning reads the field, nothing is learned. If it comes a moment later, the word is learned, but the log shows a `NullPointerException` and the reverse lookup of this word is not shown.

On iOS, `KeyboardViewController` gives the pick itself to the learning, not the field.

## How often

A temporary test, which is not in the repository, picked words without related words on the Android 15 emulator with the old code:

| Picks | Not learned |
|---|---|
| 1,000 different words | 8 |
| the same word 1,000 times | 2 |

So about 1 of 200 picks of such words was lost. The test calls `commitTyped` directly, with the real search but without touches. On a phone the number can be different.

## Fix

`commitTyped` keeps the pick in a local variable and uses it for the learning and for the reverse lookup. The search still clears the field.

## Consequences

- Each pick is learned once. The candidates after a pick do not change.
- Picks that were lost before the update cannot be found again.

## Why no regression test found it

The order of the two threads depends on chance. The older tests of this method use a stub, or do not check that the pick is learned.

## Regression tests now

`LIMEServiceTest.pickWithoutRelatedWordsIsLearned` is in the required list of the gate. It makes the learning wait until the search has cleared the field, so it does not depend on chance.

| Code | Result |
|---|---|
| before the repair | red: the reverse lookup never got the word |
| with the repair | green |

The test was run on the Android 15 emulator.

## Still open

- [ ] The checks on GitHub.
- [x] Merge.
- [ ] Release.
